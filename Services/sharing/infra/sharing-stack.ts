import * as path from 'node:path';
import { fileURLToPath } from 'node:url';
import { CfnOutput, CfnParameter, Duration, RemovalPolicy, Stack, Tags, type StackProps } from 'aws-cdk-lib';
import { HttpApi, HttpStage } from 'aws-cdk-lib/aws-apigatewayv2';
import { HttpLambdaIntegration } from 'aws-cdk-lib/aws-apigatewayv2-integrations';
import { CfnBudget } from 'aws-cdk-lib/aws-budgets';
import { Alarm, ComparisonOperator, TreatMissingData, type IMetric } from 'aws-cdk-lib/aws-cloudwatch';
import { SnsAction } from 'aws-cdk-lib/aws-cloudwatch-actions';
import { AttributeType, BillingMode, ProjectionType, Table } from 'aws-cdk-lib/aws-dynamodb';
import { PolicyStatement } from 'aws-cdk-lib/aws-iam';
import { Architecture, Runtime } from 'aws-cdk-lib/aws-lambda';
import { NodejsFunction, OutputFormat } from 'aws-cdk-lib/aws-lambda-nodejs';
import { LogGroup, RetentionDays } from 'aws-cdk-lib/aws-logs';
import { Topic } from 'aws-cdk-lib/aws-sns';
import { EmailSubscription } from 'aws-cdk-lib/aws-sns-subscriptions';
import type { Construct } from 'constructs';
import { INDEXES, KEY, TTL_ATTRIBUTE } from '../src/schema';

// `cdk` runs this file as CommonJS through tsx, and Vitest runs it as an ES module.
const HERE = typeof __dirname === 'string' ? __dirname : path.dirname(fileURLToPath(import.meta.url));

export interface SharingStackProps extends StackProps {
  readonly stage: 'dev' | 'prod';
}

/**
 * The DynamoDB actions `src/store.ts` uses on the table, and no others.
 * `TransactWriteItems` has no IAM action of its own: each item in a
 * transaction needs the action for its kind (`Put`, `Update`,
 * `ConditionCheck`). `test/stack.test.ts` derives this list from the store's
 * source, so the two can't drift apart.
 */
export const TABLE_ACTIONS = [
  'dynamodb:GetItem',
  'dynamodb:PutItem',
  'dynamodb:UpdateItem',
  'dynamodb:DeleteItem',
  'dynamodb:ConditionCheckItem',
  'dynamodb:BatchWriteItem',
  'dynamodb:Query',
] as const;

/** The purges find items through `byOwner` and `byViewer` with `Query`, and do nothing else with the indexes. */
export const INDEX_ACTIONS = ['dynamodb:Query'] as const;

/**
 * AWS Budgets are account-wide, and both stacks deploy to one account, so only
 * one stack holds the budget, and it alerts once. `SharingDev` is the one,
 * because it is deployed first and stays up (docs/end-of-cycle-checks.md).
 */
const BUDGET_STAGE: SharingStackProps['stage'] = 'dev';
const MONTHLY_BUDGET_USD = 10;

/**
 * The Sharing Service: one DynamoDB table, one Lambda and an HTTP API whose
 * `$default` route and stage both point at it, with alarms, logs kept for 7
 * days and, in `SharingDev`, the account's budget. Deployed twice, as
 * `SharingDev` and `SharingProd`.
 */
export class SharingStack extends Stack {
  constructor(scope: Construct, id: string, props: SharingStackProps) {
    super(scope, id, props);
    Tags.of(this).add('stage', props.stage);

    // Passed at deploy time with `--parameters AlarmEmail=<address>`, so no
    // address is ever written in the repo or in the synthesized template.
    // Later deploys reuse the stack's current value.
    const alarmEmail = new CfnParameter(this, 'AlarmEmail', {
      type: 'String',
      description: 'Where alarm and budget emails go. Passed at deploy time; never written in the repo.',
      allowedPattern: '[^@\\s]+@[^@\\s]+\\.[^@\\s]+',
      constraintDescription: 'must be an email address',
    });

    const table = new Table(this, 'Table', {
      partitionKey: { name: KEY.partition, type: AttributeType.STRING },
      sortKey: { name: KEY.sort, type: AttributeType.STRING },
      billingMode: BillingMode.PAY_PER_REQUEST,
      timeToLiveAttribute: TTL_ATTRIBUTE,
      // Kept if the stack is deleted. Point-in-time recovery stays off, so
      // deleted ciphertext is not kept for up to 35 days.
      removalPolicy: RemovalPolicy.RETAIN,
    });
    for (const index of INDEXES) {
      table.addGlobalSecondaryIndex({
        indexName: index.name,
        partitionKey: { name: index.key, type: AttributeType.STRING },
        projectionType: ProjectionType.KEYS_ONLY,
      });
    }

    // The function's own log group, so its logs are kept for 7 days. Without
    // it, Lambda creates `/aws/lambda/<name>` itself, with no retention. The
    // handler logs only the kind of an internal error, never a request.
    const logGroup = new LogGroup(this, 'HandlerLogs', {
      retention: RetentionDays.ONE_WEEK,
      removalPolicy: RemovalPolicy.DESTROY,
    });

    const fn = new NodejsFunction(this, 'Handler', {
      entry: path.join(HERE, '..', 'src', 'handler.ts'),
      handler: 'handler',
      runtime: Runtime.NODEJS_24_X,
      architecture: Architecture.ARM_64,
      memorySize: 256,
      timeout: Duration.seconds(10),
      // The table name is the only environment variable.
      environment: { TABLE_NAME: table.tableName },
      logGroup,
      bundling: {
        format: OutputFormat.CJS,
        target: 'node24',
        // Bundle the AWS SDK too, so the deployed version is the pinned one.
        externalModules: [],
        minify: true,
      },
    });
    fn.addToRolePolicy(new PolicyStatement({ actions: [...TABLE_ACTIONS], resources: [table.tableArn] }));
    fn.addToRolePolicy(
      new PolicyStatement({
        actions: [...INDEX_ACTIONS],
        resources: INDEXES.map((index) => `${table.tableArn}/index/${index.name}`),
      }),
    );

    const api = new HttpApi(this, 'Api', {
      description: `Sharing Service (${props.stage})`,
      defaultIntegration: new HttpLambdaIntegration('HandlerIntegration', fn),
      createDefaultStage: false,
    });
    new HttpStage(this, 'DefaultStage', {
      httpApi: api,
      stageName: '$default',
      autoDeploy: true,
      throttle: { rateLimit: 50, burstLimit: 100 },
      // No `accessLogSettings`: the API keeps no access logs, so no IP
      // addresses are logged anywhere.
    });

    // Alarms. Traffic is low, so any 5xx response or function error in a
    // 5-minute period is worth an email. A period with no requests has no
    // data, and that is not breaching.
    const alarms = new Topic(this, 'Alarms', { displayName: `CycleTracker Sharing (${props.stage})` });
    alarms.addSubscription(new EmailSubscription(alarmEmail.valueAsString));
    const alarmOn = (alarmId: string, metric: IMetric, description: string) => {
      const alarm = new Alarm(this, alarmId, {
        metric,
        threshold: 1,
        evaluationPeriods: 1,
        comparisonOperator: ComparisonOperator.GREATER_THAN_OR_EQUAL_TO_THRESHOLD,
        treatMissingData: TreatMissingData.NOT_BREACHING,
        alarmDescription: description,
      });
      alarm.addAlarmAction(new SnsAction(alarms));
    };
    alarmOn(
      'ServerErrorsAlarm',
      api.metricServerError({ period: Duration.minutes(5), statistic: 'Sum' }),
      `The ${id} API answered at least one 5xx response in 5 minutes.`,
    );
    alarmOn(
      'HandlerErrorsAlarm',
      fn.metricErrors({ period: Duration.minutes(5), statistic: 'Sum' }),
      `The ${id} function failed at least once in 5 minutes: it threw, timed out or ran out of memory.`,
    );

    if (props.stage === BUDGET_STAGE) {
      // Counts all spend in the account, not only this stack's.
      new CfnBudget(this, 'MonthlyBudget', {
        budget: {
          budgetName: 'cycletracker-account-monthly',
          budgetType: 'COST',
          timeUnit: 'MONTHLY',
          budgetLimit: { amount: MONTHLY_BUDGET_USD, unit: 'USD' },
        },
        notificationsWithSubscribers: [
          {
            notification: {
              notificationType: 'ACTUAL',
              comparisonOperator: 'GREATER_THAN',
              threshold: 100,
              thresholdType: 'PERCENTAGE',
            },
            subscribers: [{ subscriptionType: 'EMAIL', address: alarmEmail.valueAsString }],
          },
        ],
      });
    }

    new CfnOutput(this, 'ApiUrl', { value: api.apiEndpoint });
  }
}
