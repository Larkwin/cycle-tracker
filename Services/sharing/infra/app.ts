import { App } from 'aws-cdk-lib';
import { SharingStack } from './sharing-stack';

/**
 * Both stacks go to us-east-1. The account comes from the CLI's credentials
 * (`--profile cycle`), so no account id is written anywhere in the repo. The
 * alarm email address is the `AlarmEmail` parameter, passed on a stack's
 * first deploy with `--parameters AlarmEmail=<address>` and never written in
 * the repo.
 */
const app = new App();
const env = { account: process.env.CDK_DEFAULT_ACCOUNT, region: 'us-east-1' };

new SharingStack(app, 'SharingDev', { env, stage: 'dev' });
new SharingStack(app, 'SharingProd', { env, stage: 'prod' });
