import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { App } from 'aws-cdk-lib';
import { Match, Template } from 'aws-cdk-lib/assertions';
import { beforeAll, describe, expect, it } from 'vitest';
import { SharingStack, TABLE_ACTIONS, type SharingStackProps } from '../infra/sharing-stack';
import { INDEXES } from '../src/schema';

// CDK assertions on both stacks (build plan, "The stack" and "Operations").
// Synthesizing bundles the Lambda with esbuild, so this also checks the
// handler builds.

/**
 * `cdk.json`'s `context`: the feature flags `cdk synth`, `cdk diff` and
 * `cdk deploy` build the app with. `new App()` alone doesn't read `cdk.json`,
 * so the tests pass it in, read from the file at run time, and check the
 * templates the deploy synthesizes.
 */
const CDK_CONTEXT = (
  JSON.parse(readFileSync(fileURLToPath(new URL('../cdk.json', import.meta.url)), 'utf8')) as {
    readonly context: Readonly<Record<string, unknown>>;
  }
).context;

const STACKS: readonly { readonly id: string; readonly stage: SharingStackProps['stage'] }[] = [
  { id: 'SharingDev', stage: 'dev' },
  { id: 'SharingProd', stage: 'prod' },
];

/** Anything shaped like an email address. */
const EMAIL_ADDRESS = /[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+/;

/** The logical id of the template's only resource of `type`. */
function onlyId(template: Template, type: string): string {
  const ids = Object.keys(template.findResources(type));
  expect(ids).toHaveLength(1);
  return ids[0]!;
}

/** The IAM action each DynamoDB call in the document client needs. */
const COMMAND_ACTIONS: Readonly<Record<string, readonly string[]>> = {
  GetCommand: ['GetItem'],
  PutCommand: ['PutItem'],
  UpdateCommand: ['UpdateItem'],
  DeleteCommand: ['DeleteItem'],
  QueryCommand: ['Query'],
  ScanCommand: ['Scan'],
  BatchGetCommand: ['BatchGetItem'],
  BatchWriteCommand: ['BatchWriteItem'],
  // Transactions have no IAM action of their own; their items are counted below.
  TransactGetCommand: [],
  TransactWriteCommand: [],
};
const TRANSACTION_ITEM_ACTIONS: Readonly<Record<string, string>> = {
  Get: 'GetItem',
  Put: 'PutItem',
  Update: 'UpdateItem',
  Delete: 'DeleteItem',
  ConditionCheck: 'ConditionCheckItem',
};

/**
 * The grants the function needs, read from `src/store.ts`: every action its
 * commands and transaction items use on the table, and `Query` on each index
 * when it queries one. As `<action> on <resource>`, sorted.
 */
function grantsStoreNeeds(): string[] {
  const source = readFileSync(fileURLToPath(new URL('../src/store.ts', import.meta.url)), 'utf8');
  const actions = new Set<string>();
  for (const [, command] of source.matchAll(/new (\w+Command)\(/g)) {
    const mapped = COMMAND_ACTIONS[command!];
    if (mapped === undefined) throw new Error(`add ${command} and its IAM actions to COMMAND_ACTIONS`);
    for (const action of mapped) actions.add(action);
  }
  for (const [, item] of source.matchAll(/^\s*(Get|Put|Update|Delete|ConditionCheck): \{/gm)) {
    actions.add(TRANSACTION_ITEM_ACTIONS[item!]!);
  }
  const grants = [...actions].map((action) => `dynamodb:${action} on table`);
  if (/IndexName:/.test(source)) {
    for (const index of INDEXES) grants.push(`dynamodb:Query on table/index/${index.name}`);
  }
  return grants.sort();
}

interface Statement {
  readonly Effect: string;
  readonly Action: string | string[];
  readonly Resource: unknown;
}

/** Every DynamoDB action the template's IAM policies allow, as `<action> on <resource>`, sorted. */
function dynamoGrantsIn(template: Template): string[] {
  const tableArn = JSON.stringify({ 'Fn::GetAtt': [onlyId(template, 'AWS::DynamoDB::Table'), 'Arn'] });
  const nameOf = (resource: unknown): string => {
    if (JSON.stringify(resource) === tableArn) return 'table';
    const join = (resource as { 'Fn::Join'?: [string, unknown[]] })['Fn::Join'];
    if (join?.[0] === '' && join[1].length === 2 && JSON.stringify(join[1][0]) === tableArn && typeof join[1][1] === 'string') {
      return `table${join[1][1]}`;
    }
    return JSON.stringify(resource);
  };
  const grants: string[] = [];
  for (const policy of Object.values(template.findResources('AWS::IAM::Policy'))) {
    for (const statement of policy.Properties.PolicyDocument.Statement as Statement[]) {
      for (const action of [statement.Action].flat().filter((name) => name.startsWith('dynamodb:'))) {
        expect(statement.Effect).toBe('Allow');
        for (const resource of [statement.Resource].flat()) grants.push(`${action} on ${nameOf(resource)}`);
      }
    }
  }
  return grants.sort();
}

describe.each(STACKS)('$id', ({ id, stage }) => {
  let stack: SharingStack;
  let template: Template;

  beforeAll(() => {
    stack = new SharingStack(new App({ context: { ...CDK_CONTEXT } }), id, { stage });
    template = Template.fromStack(stack);
  }, 120_000);

  it("is built with every feature flag in cdk.json, and the flags reach the template", () => {
    const flags = Object.keys(CDK_CONTEXT);
    expect(flags.length).toBeGreaterThan(0);
    expect(Object.fromEntries(flags.map((flag) => [flag, stack.node.tryGetContext(flag)]))).toEqual(CDK_CONTEXT);
    // One flag's effect on the template: `@aws-cdk/aws-iam:minimizePolicies`
    // sorts each statement's actions. TABLE_ACTIONS isn't sorted, so without
    // the flag the table's statement keeps that order and this fails.
    expect(CDK_CONTEXT['@aws-cdk/aws-iam:minimizePolicies']).toBe(true);
    expect([...TABLE_ACTIONS]).not.toEqual([...TABLE_ACTIONS].sort());
    const statements = Object.values(template.findResources('AWS::IAM::Policy')).flatMap(
      (policy) => policy.Properties.PolicyDocument.Statement as Statement[],
    );
    const tableStatement = statements.find((statement) => [statement.Action].flat().length === TABLE_ACTIONS.length);
    expect(tableStatement?.Action).toEqual([...TABLE_ACTIONS].sort());
  });

  it('has one on-demand table with PK and SK, two keys-only indexes, TTL on ttl and no point-in-time recovery', () => {
    template.resourceCountIs('AWS::DynamoDB::Table', 1);
    template.hasResourceProperties('AWS::DynamoDB::Table', {
      BillingMode: 'PAY_PER_REQUEST',
      KeySchema: [
        { AttributeName: 'PK', KeyType: 'HASH' },
        { AttributeName: 'SK', KeyType: 'RANGE' },
      ],
      GlobalSecondaryIndexes: [
        { IndexName: 'GSI1', KeySchema: [{ AttributeName: 'GSI1PK', KeyType: 'HASH' }], Projection: { ProjectionType: 'KEYS_ONLY' } },
        { IndexName: 'GSI2', KeySchema: [{ AttributeName: 'GSI2PK', KeyType: 'HASH' }], Projection: { ProjectionType: 'KEYS_ONLY' } },
      ],
      TimeToLiveSpecification: { AttributeName: 'ttl', Enabled: true },
      PointInTimeRecoverySpecification: Match.absent(),
    });
  });

  it('keeps the table if the stack is deleted', () => {
    template.hasResource('AWS::DynamoDB::Table', { DeletionPolicy: 'Retain', UpdateReplacePolicy: 'Retain' });
  });

  it('runs one Node.js 24 function on arm64 with 256 MB and a 10-second timeout', () => {
    template.resourceCountIs('AWS::Lambda::Function', 1);
    template.hasResourceProperties('AWS::Lambda::Function', {
      Runtime: 'nodejs24.x',
      Architectures: ['arm64'],
      MemorySize: 256,
      Timeout: 10,
    });
  });

  it('gives the function TABLE_NAME and nothing else', () => {
    const functions = Object.values(template.findResources('AWS::Lambda::Function'));
    for (const fn of functions) {
      const variables = fn.Properties?.Environment?.Variables ?? {};
      expect(Object.keys(variables)).toEqual(['TABLE_NAME']);
    }
  });

  it('routes everything to the function through $default, with stage throttling', () => {
    template.hasResourceProperties('AWS::ApiGatewayV2::Route', { RouteKey: '$default' });
    template.hasResourceProperties('AWS::ApiGatewayV2::Stage', {
      StageName: '$default',
      AutoDeploy: true,
      DefaultRouteSettings: { ThrottlingRateLimit: 50, ThrottlingBurstLimit: 100 },
    });
    template.resourceCountIs('AWS::ApiGatewayV2::Stage', 1);
  });

  it('keeps no API access logs, so no IP addresses are logged', () => {
    template.resourceCountIs('AWS::ApiGatewayV2::Stage', 1);
    template.hasResourceProperties('AWS::ApiGatewayV2::Stage', { AccessLogSettings: Match.absent() });
    // The only log group is the function's.
    template.resourceCountIs('AWS::Logs::LogGroup', 1);
  });

  it("sends the function's logs to its own log group, kept for 7 days", () => {
    const logGroupId = onlyId(template, 'AWS::Logs::LogGroup');
    template.hasResourceProperties('AWS::Logs::LogGroup', { RetentionInDays: 7 });
    template.hasResourceProperties('AWS::Lambda::Function', { LoggingConfig: { LogGroup: { Ref: logGroupId } } });
  });

  it('lets the function use only the DynamoDB actions src/store.ts calls, on the table and its indexes', () => {
    const needed = grantsStoreNeeds();
    expect(needed).toContain('dynamodb:Query on table/index/GSI1');
    expect(dynamoGrantsIn(template)).toEqual(needed);
  });

  it('takes the alarm email address as a deploy-time parameter, so the template holds no address', () => {
    template.hasParameter('AlarmEmail', { Type: 'String', Default: Match.absent() });
    expect(JSON.stringify(template.toJSON())).not.toMatch(EMAIL_ADDRESS);
  });

  it('emails alarms to that address through one SNS topic', () => {
    template.resourceCountIs('AWS::SNS::Topic', 1);
    template.resourceCountIs('AWS::SNS::Subscription', 1);
    template.hasResourceProperties('AWS::SNS::Subscription', {
      Protocol: 'email',
      Endpoint: { Ref: 'AlarmEmail' },
      TopicArn: { Ref: onlyId(template, 'AWS::SNS::Topic') },
    });
  });

  it('alarms on any 5xx response and any function error in 5 minutes, treating missing data as not breaching', () => {
    template.resourceCountIs('AWS::CloudWatch::Alarm', 2);
    const common = {
      Statistic: 'Sum',
      Period: 300,
      EvaluationPeriods: 1,
      Threshold: 1,
      ComparisonOperator: 'GreaterThanOrEqualToThreshold',
      TreatMissingData: 'notBreaching',
      AlarmActions: [{ Ref: onlyId(template, 'AWS::SNS::Topic') }],
    };
    template.hasResourceProperties('AWS::CloudWatch::Alarm', {
      ...common,
      Namespace: 'AWS/ApiGateway',
      MetricName: '5xx',
      Dimensions: [{ Name: 'ApiId', Value: { Ref: onlyId(template, 'AWS::ApiGatewayV2::Api') } }],
    });
    template.hasResourceProperties('AWS::CloudWatch::Alarm', {
      ...common,
      Namespace: 'AWS/Lambda',
      MetricName: 'Errors',
      Dimensions: [{ Name: 'FunctionName', Value: { Ref: onlyId(template, 'AWS::Lambda::Function') } }],
    });
  });

  it("holds the account's $10 monthly budget in SharingDev only, emailing the same address", () => {
    template.resourceCountIs('AWS::Budgets::Budget', stage === 'dev' ? 1 : 0);
    if (stage !== 'dev') return;
    template.hasResourceProperties('AWS::Budgets::Budget', {
      Budget: { BudgetType: 'COST', TimeUnit: 'MONTHLY', BudgetLimit: { Amount: 10, Unit: 'USD' } },
      NotificationsWithSubscribers: [
        {
          Notification: { NotificationType: 'ACTUAL', ComparisonOperator: 'GREATER_THAN', Threshold: 100, ThresholdType: 'PERCENTAGE' },
          Subscribers: [{ SubscriptionType: 'EMAIL', Address: { Ref: 'AlarmEmail' } }],
        },
      ],
    });
  });
});
