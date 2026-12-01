# Sharing Service

The cycle tracker's Sharing Service: one Lambda behind an API Gateway HTTP API, one DynamoDB table, and the infrastructure in CDK. The API is in `.kiro/specs/we-want-to-build-an/design.md`, "Sharing Service API". The byte-level formats (signing, keys, sealed blobs) are in [`docs/sharing-protocol.md`](../../docs/sharing-protocol.md). The tests run offline and need no AWS account.

## Layout

| Path | What it holds |
|---|---|
| `src/handler.ts` | The Lambda entry point and the router. Every signed route, the public pages, the body rule for each route, and the answer for an id that isn't a UUID. Turns `ApiError` into the error response and logs only the kind of an internal error. |
| `src/auth.ts` | Request signing: `authenticate` checks `X-Key`, `X-Time` and `X-Sig`, then the clock. `accountIdFor` derives the account id. |
| `src/http.ts` | The fixed error list and statuses, response helpers, strict base64url, body field readers, and the size limits (`MAX_BLOB_BYTES`, `WRAPPED_KEY_BYTES`, `isSealedNameLength`). |
| `src/store.ts` | Every DynamoDB read and write. The conditional writes that carry the invite, grant and copy rules, and the account purge. |
| `src/schema.ts` | The table's shape: key names, the two indexes (`byOwner`, `byViewer`), the TTL attribute and the item keys. The store, the CDK stack and the tests all import it, so they can't drift apart. |
| `src/routes/` | One file per area: `accounts.ts`, `invites.ts`, `grants.ts` (`canRead`, uploads, reads, remove, stop all sharing), `public.ts` (health, privacy page, invite landing page, universal-links file) and `context.ts` (what a route receives). |
| `infra/` | The CDK app (`app.ts`, two stacks) and `sharing-stack.ts`. |
| `scripts/` | `smoke.ts` (the deployed smoke check) and `ddb-local.sh` (installs and runs DynamoDB Local). |
| `test/` | Vitest suites. `test/support/` holds `dynamodb-local.ts` (the global setup), `harness.ts`, `fixtures.ts` (reads `fixtures/transitions/`) and `local-http.ts` (serves the handler on `127.0.0.1` for the smoke check). `harness.ts` gives the tests a clock read from an `X-Test-Now` header, which the deployed `systemClock` never reads, and `FaultyStore`, which injects faults into the account purge. |

The state-machine rules are shared with the app as JSON in [`fixtures/transitions/`](../../fixtures/transitions/README.md). `test/fixture-replay.test.ts` replays every scenario meant for the service against the real handler and DynamoDB Local, and `test/fixture-schema.test.ts` validates the files with Ajv. Change the fixture first whenever a rule changes.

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

## Tests that read other files

Some tests read files outside `src/`, so a change there can fail `npm test`:

- **`test/public.test.ts` reads the iOS code.**
  - It reads `privacySummaryText` from `Packages/CycleCore/Sources/CycleCore/CopyCatalogue.swift` and checks that `GET /privacy` shows those paragraphs word for word. Change the privacy summary in the Swift catalogue and in `PRIVACY_PARAGRAPHS` in `src/routes/public.ts` together.
  - It reads `DEVELOPMENT_TEAM` and `PRODUCT_BUNDLE_IDENTIFIER` from `CycleTracker.xcodeproj/project.pbxproj` and checks them against the app id in the universal-links file (`APPLE_APP_SITE_ASSOCIATION`).
- **`test/stack.test.ts` reads `src/store.ts` and `cdk.json`.**
  - It derives the DynamoDB actions the function needs from the `…Command` classes `src/store.ts` uses, and checks that the stack grants exactly those (`TABLE_ACTIONS`, and `Query` on the indexes). A new kind of DynamoDB call needs its action added in `infra/sharing-stack.ts`.
  - It checks that every feature flag in `cdk.json` reaches the template.
- **The fixture suites read `fixtures/transitions/`** at the repo root.

## Deploy

Both stacks, `SharingDev` and `SharingProd`, go to `us-east-1` in the account behind the `cycle` profile:

```sh
npx cdk deploy SharingDev --profile cycle --parameters AlarmEmail="$ALARM_EMAIL"
npx cdk deploy SharingProd --profile cycle --parameters AlarmEmail="$ALARM_EMAIL"
```

- `AlarmEmail` is where alarm and budget emails go, for example `ALARM_EMAIL=you@example.com`. A stack's first deploy needs it, and later deploys reuse the stack's current value. Keep the address in your shell, never in the repo.
- Each stack has its own SNS topic. After a stack's first deploy, confirm the subscription from the email AWS sends, or no alarm reaches you.
- `cdk.context.json` is gitignored because context lookups can record account details. Never commit it.

## Operations

What each stack has, all in `infra/sharing-stack.ts`. `test/stack.test.ts` checks every row on both stacks' templates, apart from how the SDK is bundled.

| Part | Setting |
|---|---|
| Table | On demand, keys `PK` and `SK`, indexes `GSI1` and `GSI2` projecting keys only, TTL on `ttl`. |
| Table removal | `RemovalPolicy.RETAIN`: kept if the stack is deleted. |
| Point-in-time recovery | Off, so deleted ciphertext isn't kept for up to 35 days. |
| Function | Node.js 24 on arm64, 256 MB, 10-second timeout. `TABLE_NAME` is its only environment variable. The AWS SDK is bundled, so the deployed version is the pinned one. |
| Permissions | Only the DynamoDB actions `src/store.ts` uses (`TABLE_ACTIONS`) on the table, and `Query` on the two indexes. |
| API | An HTTP API whose `$default` route and stage point at the function. The stage throttles at 50 requests a second with a burst of 100. |
| Logs | The function's own log group, kept for 7 days. The handler logs only the kind of an internal error, never a request. The API keeps no access logs, so no IP addresses are logged. |
| Alarms | An email through the stack's SNS topic when the API answers at least one `5xx`, or the function fails at least once, in 5 minutes. A period with no requests doesn't alarm. |
| Budget | $10 a month for the whole account, alerting at 100% of actual spend. Only `SharingDev` holds it, because AWS Budgets are account-wide and both stacks share one account. |
