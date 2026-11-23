# Sharing Service

The cycle tracker's Sharing Service: one Lambda behind an API Gateway HTTP API, one DynamoDB table, and the infrastructure in CDK. The API is in `.kiro/specs/we-want-to-build-an/design.md`, "Sharing Service API". The tests run offline and need no AWS account.

## What to install

- **Node 24**, the Lambda's runtime. `.nvmrc` names it, so `nvm use` picks it up, and `package.json` refuses any other major version. Homebrew's `node@24` is keg-only, so put it first on `PATH`:

  ```sh
  export PATH="/opt/homebrew/opt/node@24/bin:$PATH"
  node --version   # v24.x
  ```

- **DynamoDB Local** for the tests, one of two ways:
  - **Docker** (no JDK needed). Start it once and leave it running; the tests don't stop it, and tables left from earlier runs don't matter. `127.0.0.1` keeps it off the network, because DynamoDB Local accepts any credentials:

    ```sh
    docker run -p 127.0.0.1:8000:8000 amazon/dynamodb-local
    ```

  - **A JDK.** The tests find Java through `JAVA_HOME`, then `java` on `PATH`, and start and stop their own copy of DynamoDB Local on a free port. Download it once into `.dynamodb-local/` (gitignored); the script checks its SHA-256:

    ```sh
    npm run ddb-local:install
    ```

    `npm run ddb-local:start` runs it by hand on port 8000 (or `PORT`). Unlike the tests, that script asks macOS's `/usr/libexec/java_home` for JDK 21 when `JAVA_HOME` isn't set.

## Set up

```sh
npm ci
```

npm reports that it held back the install scripts of `esbuild` and `fsevents`. Leave them unapproved: the tests and the CDK bundle the handler with esbuild without its script.

## Run

```sh
DYNAMODB_ENDPOINT=http://127.0.0.1:8000 npm test   # with DynamoDB Local in Docker
npm test                                           # with a JDK and `npm run ddb-local:install`
npm run typecheck
```

Without `DYNAMODB_ENDPOINT` and without a working Java, `npm test` stops with a message saying how to fix it.

The smoke check runs the whole happy path against a deployed stack with two throwaway accounts, then deletes both, and the throwaway key of its first invite, so a run leaves nothing behind. It prints one PASS or FAIL line per check and exits 1 on any FAIL. Pass the stack's `ApiUrl` output, which must start with `https://` and have no path:

```sh
npm run smoke -- https://<api host>
SHARING_URL=https://<api host> npm run smoke
```

Its calls use every DynamoDB action the function's policy allows, so a missing permission shows up as a FAIL with `500 {"error":"internal"}`. `npm test` also runs it, in `test/smoke.test.ts`, against the real handler and DynamoDB Local over plain HTTP on `127.0.0.1`; the script accepts `http://` only for this machine.

## Deploy

Both stacks, `SharingDev` and `SharingProd`, go to `us-east-1` in the account behind the `cycle` profile:

```sh
npx cdk deploy SharingDev --profile cycle --parameters AlarmEmail="$ALARM_EMAIL"
npx cdk deploy SharingProd --profile cycle --parameters AlarmEmail="$ALARM_EMAIL"
```

- `AlarmEmail` is where alarm and budget emails go, for example `ALARM_EMAIL=you@example.com`. A stack's first deploy needs it, and later deploys reuse the stack's current value. Keep the address in your shell, never in the repo.
- Each stack has its own SNS topic. After a stack's first deploy, confirm the subscription from the email AWS sends, or no alarm reaches you.
- `cdk.context.json` is gitignored because context lookups can record account details. Never commit it.
