import * as path from 'node:path';
import { fileURLToPath } from 'node:url';
import { CfnOutput, Duration, RemovalPolicy, Stack, Tags, type StackProps } from 'aws-cdk-lib';
import { HttpApi, HttpStage } from 'aws-cdk-lib/aws-apigatewayv2';
import { HttpLambdaIntegration } from 'aws-cdk-lib/aws-apigatewayv2-integrations';
import { AttributeType, BillingMode, ProjectionType, Table } from 'aws-cdk-lib/aws-dynamodb';
import { Architecture, Runtime } from 'aws-cdk-lib/aws-lambda';
import { NodejsFunction, OutputFormat } from 'aws-cdk-lib/aws-lambda-nodejs';
import type { Construct } from 'constructs';
import { INDEXES, KEY, TTL_ATTRIBUTE } from '../src/schema';

// `cdk` runs this file as CommonJS through tsx, and Vitest runs it as an ES module.
const HERE = typeof __dirname === 'string' ? __dirname : path.dirname(fileURLToPath(import.meta.url));

export interface SharingStackProps extends StackProps {
  readonly stage: 'dev' | 'prod';
}

/**
 * The Sharing Service: one DynamoDB table, one Lambda and an HTTP API whose
 * `$default` route and stage both point at it. Deployed twice, as
 * `SharingDev` and `SharingProd`.
 */
export class SharingStack extends Stack {
  constructor(scope: Construct, id: string, props: SharingStackProps) {
    super(scope, id, props);
    Tags.of(this).add('stage', props.stage);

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

    const fn = new NodejsFunction(this, 'Handler', {
      entry: path.join(HERE, '..', 'src', 'handler.ts'),
      handler: 'handler',
      runtime: Runtime.NODEJS_24_X,
      architecture: Architecture.ARM_64,
      memorySize: 256,
      timeout: Duration.seconds(10),
      // The table name is the only environment variable.
      environment: { TABLE_NAME: table.tableName },
      bundling: {
        format: OutputFormat.CJS,
        target: 'node24',
        // Bundle the AWS SDK too, so the deployed version is the pinned one.
        externalModules: [],
        minify: true,
      },
    });
    table.grantReadWriteData(fn);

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
    });

    new CfnOutput(this, 'ApiUrl', { value: api.apiEndpoint });
  }
}
