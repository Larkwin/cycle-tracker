# Sharing backend: stress test and build plan

> **Historical record.** This doc records the options considered in November 2026. What was built is in [`design.md`](../../.kiro/specs/we-want-to-build-an/design.md) and [`sharing-service-aws-build-plan.md`](sharing-service-aws-build-plan.md).

**Status:** analysis for the team, 18 November 2026. Nothing is decided yet.

This tests every option in [`sharing-service-cloud-options.md`](sharing-service-cloud-options.md) and [`sharing-service-decision.md`](sharing-service-decision.md) against the four requirements below, set on 18 November. The best option is not the AWS Lambda proposal in `sharing-service-decision.md`, so the second half plans both in detail, with steps and time estimates.

The serverless options in "Sharing without a server" are not covered here.

## Requirements

The sharing backend must:

1. **Work on Android too.** We will ship an Android app eventually, so the sharing service has to be platform agnostic.
2. **Ship at least a few days before 4 December**, for the hackathon.
3. **Preferably last long term.** We would like to keep whichever option we choose after the hackathon, not replace it.
4. **Scale without trouble.** We expect scaling not to be a big issue, because sharing is 1:1 at any given time and, even with millions of users, it is an action taken only sporadically. This assumption has to be checked, not taken as given.

How each one is tested:

| # | Requirement | What passing means |
|---|---|---|
| R1 | **Works on Android too** | An Android app can make every call over plain HTTPS with standard cryptography. Nobody needs an Apple account and no Apple-only SDK is involved. The service can send Android push (FCM), and invite links can open an Android app. |
| R2 | **Ships a few days before 4 December** | Submission closes on Friday 4 December at 2:00pm PT. The aim is a finished feature by Monday 30 November. The backend has to be deployed with the fixtures passing by **Wednesday 25 November**, so that the two-simulator test (task 10.2) and the Circle and Viewer screens (tasks 8.8 and 8.9) have time. That leaves about 5 working days from 18 November, or 7 if the team works on 26 and 27 November (Thanksgiving in the US). |
| R3 | **We can keep it long term** (a preference, not a must) | Moving from the hackathon to real users needs no forced migration. Lock-in is acceptable. Upkeep is small for a small team, and the service runs through judging (until 29 January 2027) and beyond. |
| R4 | **Scaling isn't a big issue** | To be checked, not assumed. See "Checking the scaling claim". |

## Summary

- **Best option: Cloudflare Workers with Durable Objects (TypeScript).** It passes all four requirements. It also has the shortest path to a deployed service with every fixture passing: about **24 to 36 focused hours** of backend work, so it can be deployed by Wednesday 25 November.
- **Second: the AWS Lambda and DynamoDB proposal (TypeScript).** It also passes the Android, long-term and scale requirements. It loses on the deadline: the setup is heavier, local testing needs a JDK or Docker, and every rule is a DynamoDB condition expression. That is about **34 to 54 hours**, which lands around 30 November and leaves no buffer before 4 December. At scale it costs roughly twice as much.
- **Out because they don't work on Android:** the CloudKit public database and CloudKit sharing (`CKShare`). Both need an Apple account, and Android has no supported way in.
- **Out on deadline or upkeep:** Swift on Lambda, and a Swift server on Fly.io. Python on Lambda is possible, but it carries all of the AWS setup cost and gives nothing over the proposal.
- **Supabase** works on Android but is third. It needs the $25 Pro plan from day one, because free projects pause, and it changes the design's identity model. It also bills per signed-in user, which makes it 4 to 13 times the cost of the others at 1M users.
- **Scaling holds, with one correction.** Load does not come from invites, which are rare. It comes from every active share, all the time: the owner's app uploads a new copy on each change, and the Viewer's app polls every 15 seconds while open. Even at 10 million monthly users that is about 3,000 requests per second at peak, with tens of gigabytes of storage. Neither Cloudflare nor AWS needs to change its architecture for that.
- **Do these whichever backend is chosen:** use a domain the team owns for the API and invite links, and add the two API calls the design is missing (see "Gaps that apply to any backend").

## Checking the scaling claim

### What drives the load

The claim was: "sharing is 1:1 at any given time, and even with millions of users it is an action taken only sporadically." This holds for **invites**. It does not hold for **sharing itself**:

- Each grant connects one owner to one Viewer, but an owner can have any number of Viewers (Req 8.2), and two people can share both ways (Req 8.13). So the shape is one owner to many Viewers.
- A grant generates traffic all the time once it is active:
  - The owner's app uploads a new sealed copy for **every Viewer** after each change (the outbox merges changes per grant).
  - The Viewer's app checks every 15 seconds while it is open, and checks again before showing anything (Req 8.9 and 12.4).

So load grows with the number of active grants and how often people open the app, not with how often they invite.

### Model

Assumptions, picked to be on the high side:

- 20% of monthly users share with someone, with 1.5 Viewers each on average. That gives 0.3 active grants per monthly user.
- Each grant gets 2 uploads a day.
- Each Viewer connection gets 15 reads a day: two one-minute opens at 15-second polling, plus the check before showing data and background refresh.
- A sealed copy is about 8 KiB: a 90-day window, padded to 4 KiB buckets.

| | Judging | 100k monthly users | 1M monthly users | 10M monthly users |
|---|---|---|---|---|
| Active grants | under 50 | 30,000 | 300,000 | 3,000,000 |
| Requests a month | under 30,000 | 15M | 150M | 1.5B |
| Requests a second, average / peak (5×) | about 0 | 6 / 30 | 60 / 300 | 600 / 3,000 |
| Stored copies | under 1 MB | 240 MB | 2.4 GB | 24 GB |

### Rough monthly cost at list price

| | 100k users | 1M users | 10M users |
|---|---|---|---|
| Cloudflare (Workers Paid plan) | about $10 | about $80 to $100 | about $1,000 |
| AWS (Lambda function URL, DynamoDB on demand) | about $15 | about $150 | about $1,500 |
| AWS behind API Gateway or CloudFront (needed for your own domain) | about $30 | about $300 | about $3,000 |
| Supabase Pro | $25 to $40 | about $1,200 | about $14,000 |
| CloudKit public database | $0 | $0 | $0, but fails R1 |

How these were worked out:

- **Cloudflare:** $5 a month includes 10M Worker requests, then $0.30 per million. Durable Object requests cost $0.15 per million after the first million. SQLite rows read, rows written and storage stay inside the included amounts (25B rows read, 50M rows written and 5 GB) up to about 1M users.
- **AWS:**
  - DynamoDB costs $0.625 per million write units and $0.125 per million read units. An 8 KiB conditional write uses about 9 write units.
  - Lambda costs $0.20 per million requests, plus compute.
  - API Gateway or CloudFront adds about $1 per million requests.
- **Supabase:** 100,000 monthly active users are included, then $0.00325 each. The docs don't say whether anonymous sign-ins count toward that, but they get real user ids and refresh tokens, so they very likely do.

### Verdict on scale

**Confirmed for Cloudflare and AWS.**

- **Throughput:** about 3,000 requests a second at 10M users is routine for both.
- **Hot spots:**
  - Cloudflare: one owner's Durable Object only ever serves that owner's own Viewers, far below its soft limit of about 1,000 requests a second.
  - AWS: DynamoDB on demand spreads the load across partitions.
- **Storage:** tens of gigabytes even at 10M users.

**Supabase** scales technically, but its per-user billing grows with the user base.

### What would make scale a problem

1. **Free-plan caps.** Cloudflare's Free plan stops serving for the rest of the day after 100,000 requests. That is about 6,000 grants' worth of traffic: fine for judging, not for a launch. Move to the $5 Paid plan before any public release. New AWS accounts can start with a low Lambda concurrency quota, so check it and ask for an increase before launch.
2. **Polling.** It is the main cost at every size. Keep it to the foreground only, as designed. Make every unchanged poll a `304 Not Modified`. Once push works, the interval can go up.
3. **Logs.** Logging every request becomes a real cost at 150M requests a month on either platform: Workers Logs and CloudWatch both charge by volume. Sample request logs, and never log tokens or blobs.
4. **Sending push inside a request.** Send APNs and FCM pushes outside the request that triggered them. On Cloudflare, send them from the Worker, not from the Durable Object, so the object can hibernate and is not billed while idle.

## Stress test of each option

| Option | R1 Android | R2 Deadline | R3 Long term | R4 Scale | Verdict |
|---|---|---|---|---|---|
| **Cloudflare Workers and Durable Objects (TS)** | Pass | Pass, with the most margin | Pass | Pass, cheapest | **Best** |
| **AWS Lambda and DynamoDB (TS)** (the current proposal) | Pass | Just: lands around 30 Nov with no buffer | Pass, the strongest track record | Pass | **Second** |
| Supabase | Pass | Risky: no local runtime without Docker, logic in SQL and policies, identity redesign | Pass, Postgres is the most portable | Costly: per-user billing | Third |
| CloudKit public database | **Fail** | Pass | Apple only | Pass | Out |
| CloudKit sharing (`CKShare`) | **Fail** | Risky | Apple only | Pass | Out |
| Swift on Lambda | Pass | **Fail**: Linux toolchain, crypto library split, slow AWS SDK builds | Pass | Pass | Out |
| Python on Lambda | Pass | Same AWS setup as the proposal | Pass | Pass | No better than the proposal |
| Swift server on Fly.io or a VPS | Pass | **Fail**: Linux build of the reducers, a database on a volume, a server to keep running | Upkeep: patching, uptime, backups | Team runs the scaling | Out |
| Firebase | Pass | Pass | Pass | Pass | Still ruled out on privacy grounds, as before |

### Cloudflare Workers with Durable Objects

- **R1:**
  - Plain HTTPS, and the design's Ed25519 key-pair accounts work as written, because Workers verify Ed25519 through WebCrypto.
  - Android push through FCM's HTTP v1 API is an ordinary `fetch` with a service-account token signed through WebCrypto, so it can even be tested locally.
  - APNs needs HTTP/2, which only works from a deployed Worker. That is already known.
- **R2:**
  - No Docker or Java needed.
  - `wrangler dev` and `@cloudflare/vitest-pool-workers` run the Worker, its Durable Objects and SQLite locally.
  - Each owner's object handles one request at a time, so single-use invites, the `seq` check, the generation bump and the staged delete are plain code inside a transaction.
  - Deploying is one command.
- **R3:**
  - The lock-in is the Durable Object API. The handlers are TypeScript and SQL, though, so moving later means swapping per-owner serialization for database transactions, not rewriting the rules.
  - The Free plan covers judging. The Paid plan is $5 a month.
- **R4:** Each owner gets their own object, so the data is already split by owner. Each object can store up to 10 GB, against a few KiB per grant here.
- **New findings:**
  1. **Deleting an account when it is also a Viewer** (note 4 in `sharing-service-decision.md`). Grants made *to* the deleting account sit in other owners' objects. Each account's object therefore needs its own list of `(ownerId, grantId)` received, and `DELETE /account` has to tell each of those owners, retrying until done. DynamoDB would answer this with an index on `viewerId`. It is the one place where Durable Objects take more work than DynamoDB. Budget about 2 hours.
  2. **Viewer paths need the owner's id** (already noted). A grant id has to stay a UUID, because the sealed blob authenticates its 16 bytes, so the owner id goes in the path: `/owners/{ownerId}/grants/{grantId}/snapshot`. On the client, that adds an owner-id column to `viewer_connection`, which is a small GRDB migration.
  3. **Make ids self-certifying.** Use `accountId = base64url(SHA-256(signingPub))`. The Worker can then check a signature and route the request without looking anything up. It also settles note 3 in `sharing-service-decision.md`: a retried `DELETE /account` arriving after the purge can still be authenticated, and gets ok.
  4. SQLite-backed Durable Objects keep 30 days of point-in-time recovery, so the operator could restore deleted ciphertext within that window. It is still ciphertext. Check whether recovery can be turned off; if it can't, mention the window in the privacy summary.

### AWS Lambda and DynamoDB (the current proposal)

- **R1:** Same as Cloudflare: HTTPS, the key pair and FCM. Node can send APNs over HTTP/2 locally as well, which is one real advantage.
- **R2:**
  - **New account?** We still don't know whether the team has an AWS account. A new one needs card verification, MFA and a sign-in user, and should get a budget alarm.
  - **Setup:** CDK has to be bootstrapped.
  - **Local tests:** they need DynamoDB Local, which needs a JDK or Docker. Neither is installed (`/usr/bin/java` is only the macOS stub). The alternative is a slower loop against a development table in AWS.
  - **The rules:** every transition is a condition expression. Approve is a `TransactWriteItems` across the invite, the grant and the first snapshot. The `seq` and generation checks need a `ConditionCheck` on the account item. All of this works, but it is slower to write and debug than plain code.
- **R3:**
  - The strongest long-term story: mature services, and DynamoDB's point-in-time recovery is off unless you turn it on.
  - One thing to remember: an account opened on the Free plan closes after 6 months, around May 2027, unless it is upgraded.
  - Lambda function URLs can't use your own domain. That needs CloudFront in front, or API Gateway with a custom domain, plus an ACM certificate.
- **R4:** Passes, at about twice Cloudflare's cost once API Gateway or CloudFront sits in front for the domain.
- **Calendar:** the backend is ready about 30 November if one person builds it. That is past the 25 November target and leaves 10.2 squeezed into 1 and 2 December.

### Supabase

- **R1:** `supabase-kt` is an official Kotlin client, so Android works.
- **R2 and R3:**
  - Free projects pause after about a week with too little database activity, and judging runs eight weeks. That means Pro at $25 a month from day one.
  - There is no local runtime without Docker, colima or Podman.
  - The rules move into SQL functions and row-level security policies.
  - The design's key-pair identity becomes Supabase anonymous auth, which changes `DeleteSaga`'s "identity key kept until the server confirms" step and the operator's view (auth logs keep IPs and user agents).
- **R4:** It is the per-user billing above that puts it third.

### CloudKit public database, and CloudKit sharing

- **R1 fails.** Writing to the public database needs a signed-in iCloud user: the owner to upload, and the Viewer to redeem. On Android the only path is CloudKit Web Services with a web Apple ID sign-in. Apple does not support that for native Android apps, developers report it is fragile, and it would force every Android user to have an Apple ID.
- The earlier doc's point that "reading needs no iCloud account" is true, but it doesn't help: Viewers still need iCloud to redeem.
- `CKShare` fails for the same reason, and it was already not recommended.

### Swift on Lambda, Swift on Fly.io, Python on Lambda

- **Swift, either way:** the shared reducers would have to build on Linux without CryptoKit, using swift-crypto, and be tested on two platforms. That is too much new work for the time left.
- **Fly.io** also means running an always-on machine and its database through judging and beyond.
- **Python:** `sharing-service-decision.md` says Ed25519 and APNs need native packages built for Lambda. That overstates it: `cryptography` publishes prebuilt Linux wheels for x86_64 and arm64, and `pip install --platform … --only-binary=:all:` fetches them without Docker. It doesn't change the ranking, though. Python saves learning TypeScript but keeps all of the AWS setup, which is the real cost.

## Gaps that apply to any backend

These turned up during the stress test. Settle them in the contract step whichever option is chosen.

1. **Two API calls are missing from the design's table.** The design says "poll shows BOUND", but:
   - there is no call for the owner to see that an invite was redeemed;
   - there is no call for the Viewer to collect the grant id and the wrapped grant key after approval. `ViewerStore.addConnection(grantID:grantKey:)` needs both.

   Proposal: `GET /invites/{id}`. The owner gets the state, the sealed name and the bind MAC. The redeemer gets the state, and once the invite is active, also the `grantId` and the `wrappedKey`. The Decline call (`DELETE /invites/{id}`) is still missing too.
2. **Use a domain the team owns from day one,** such as `share.<domain>`:
   - The app hardcodes the API host, and the network allow-list test in 10.1 checks it.
   - iOS universal links need `/.well-known/apple-app-site-association` on that domain, and Android App Links need `/.well-known/assetlinks.json` on the same domain.
   - Invite links should be `https://` links. Messaging apps often don't make custom URL schemes tappable.
   - With your own domain, changing provider later needs no app update and keeps old invite links working.
   - Put the token in the URL fragment (`#…`) so it never reaches access logs.

   A domain costs about $10 a year. On Cloudflare, the domain's DNS has to be on Cloudflare to attach a Worker to it.
3. **Add a platform column to `Device` now** (`apns` or `fcm`), so Android push needs no migration later.
4. **Add cross-platform crypto test vectors.** The backend never sees plaintext, so it stays the same for Android. An Android client, though, has to match `ShareCrypto` byte for byte:
   - HPKE `Curve25519_SHA256_ChachaPoly` with its info string;
   - the ChaChaPoly combined layout;
   - the 4 KiB padding;
   - PBKDF2 at 600,000 iterations, and the HKDF info strings;
   - the associated data, `grantId || schemaVersion`.

   Write vectors into `fixtures/` next to the transition tables (about 2 to 3 hours; it can wait until after the hackathon). Google Tink implements HPKE with this suite, but confirm it in a short Android spike before relying on it.
5. **Req 8.4 says "install the iPhone app".** It will need new wording when Android ships. No change for the first version.
6. **Secrets and the public repo.** The repo goes public before submission. Keep `.dev.vars`, AWS profiles, the APNs `.p8` key and FCM service accounts out of git, and store them as platform secrets.
7. **Kiro.** Do the backend through the Kiro spec and task list like everything else. Not using Kiro enough disqualifies the entry.

## Recommendation

**Use Cloudflare Workers with Durable Objects.** It passes all four requirements, which the AWS proposal also does. It wins on the one that is hard to make up later, the deadline:

- no JDK or Docker;
- a local loop that runs the real runtime;
- each rule written as plain code;
- one deploy command;
- about 2 days less work.

It is also the cheapest at every scale tested.

**Choose AWS instead if** the team already has an AWS account and someone who has shipped with CDK and DynamoDB before. That removes most of AWS's setup and debugging cost, and its long-term story is the strongest.

**Fallback trigger:** if the Cloudflare spike (step C2) is not green by the end of Thursday 19 November, switch to AWS that evening, defer push, and keep the deferred `DELETE /account` Viewer-side fan-out as a known gap.

## Build plan

### How the estimates work

- They are focused hours for one engineer who knows TypeScript but is new to the platform, building with Kiro. A working day is about 6 focused hours.
- Each range runs from "nothing surprising" to "one stubborn problem".
- Client work is listed once under "Client steps for either option", because it is almost the same for both.

### Option 1: Cloudflare Workers with Durable Objects

| Step | What exactly | Hours |
|---|---|---|
| **C0. Decide** | Get Ian and the team to confirm. Buy the domain, or agree to use `workers.dev` until after judging. Settle notes 1 to 5 in `sharing-service-decision.md`, especially note 4 (delete grants made *to* the deleting account: yes). | 0.5 to 1 |
| **C1. Toolchain** | `nvm install 24`. Create a free Cloudflare account and run `npx wrangler login`. Scaffold `Services/sharing/` with `npm create cloudflare@latest` and the Durable Object template in TypeScript. In `wrangler.jsonc`, add a Durable Object binding `ACCOUNT` and the migration `{"tag": "v1", "new_sqlite_classes": ["Account"]}`. Add `vitest`, `@cloudflare/vitest-pool-workers` and `ajv`. Add `.dev.vars` to `.gitignore`. | 1 to 1.5 |
| **C2. Walking skeleton (go or no-go)** | Build one `Account` object with a SQLite table, `POST /invites` and `POST /invites/{id}/redeem`. Verify an Ed25519 signature with `crypto.subtle.importKey("raw", pub, {name: "Ed25519"}, …)`. Replay fixture `invite-happy-path` in vitest. `wrangler deploy`, then `curl` the `workers.dev` URL from the simulator. **Gate:** green by the end of Thu 19 Nov. | 3 to 4 |
| **C3. Contract** | Update the API table in `design.md`:<br>• `/owners/{ownerId}/…` paths<br>• `GET /invites/{id}` and `DELETE /invites/{id}`<br>• a signed-request header: `X-Key` (the signing key), `X-Time`, and `X-Sig` over `method\npath\ntime\nsha256(body)`, refused if more than 5 minutes off<br>• status codes mapped to `SnapshotUploadOutcome` and `SnapshotFetchOutcome`: 409 with the current `seq` for `staleSeq`, 403 for `notOwner`, 410 for `grantGone`<br>• one byte-identical empty response with no ETag<br>• the generic invite error. | 1.5 to 2 |
| **C4. Worker edge** | Parse requests, cap the body (for example 64 KiB), verify the signature, derive `accountId` from the key, and route with `env.ACCOUNT.idFromName(ownerId)`. Unknown routes get the generic error. Add a test-only clock and fault seam: honour `X-Test-Now` and `X-Test-Fault` only when the `TEST_SEAMS` variable is set in `.dev.vars` or the test config, and never in production. | 2 to 3 |
| **C5. `Account` object: account and invites** | SQLite tables `account(status, generation, agreementPub, signingPub)`, `invite`, `grant`, `snapshot`, `device(platform, token)` and `received_grant(ownerId, grantId)`. Handlers:<br>• **create invite:** store `hash(token)` and `expiresAt`<br>• **redeem:** check expiry *inside* the transaction; the first redeem wins<br>• **reject:** add a failed bind; the third makes the invite dead<br>• **approve:** one transaction that sets the invite active, inserts the grant with its wrapped key and stores the first snapshot with its `seq`, then tells the Viewer's object to add a `received_grant` row<br>• **decline** and **get**. | 5 to 7 |
| **C6. Grants and snapshots** | **`PUT` snapshot:** owner only (else 403); `grantGone` if the grant is revoked, from an old generation, or its owner is deleting; refuse a `seq` at or below the stored one and return it.<br>**`GET` snapshot:** check `canRead`, return `304` on a matching ETag, and the identical empty result otherwise.<br>**`DELETE /grants/{id}`:** revoke and delete the blob.<br>**`DELETE /grants`:** add 1 to the generation and delete the blobs.<br>**`PUT` push token.** | 3 to 4 |
| **C7. `DELETE /account`** | Set `status = DELETING` first, so reads die at once. Delete own rows with `ctx.storage.deleteAll()`. Tell each owner in `received_grant` to drop the grant, keeping the job in storage and retrying through an alarm. Answer ok only when everything is done. A retry after a finished purge still verifies the self-certifying key and answers ok. | 2 to 4 |
| **C8. Fixture replay (task 7.2)** | Validate all three fixture files with Ajv against `transition-fixture.schema.json`. Map aliases (`A`, `B`, `g1`, `i1`) to real keys and UUIDs. Drive `now` and the faults `failMidPurge` and `dropResponse` through the test seams. Run `concurrent` steps with `Promise.all`, and assert that exactly `expectApplied` succeed. Add the test that a Viewer's `PUT` returns 403. Run `npx vitest` in CI or before each deploy. | 5 to 7 |
| **C9. Deploy and settings** | `npx wrangler deploy`. Attach the custom domain route if the domain was bought. Add secrets with `wrangler secret put`. Turn on Workers Logs with sampling, logging no ids or tokens. Stay on the Free plan through judging, or pay $5 a month so judging can't hit the daily cap. Serve the AASA and `assetlinks.json` from the Worker. | 1 to 2 |
| **Backend total, without push** | | **24 to 36 h, about 4 to 6 days** |
| C10. Push (after the demo works) | Generate the APNs ES256 token with WebCrypto in the Worker, sent outside the request that triggered it, as a silent push with no alert text. It can only be tested from the deployed Worker. FCM comes later for Android. | 4 to 6 |

### Option 2: AWS Lambda and DynamoDB (the current proposal)

| Step | What exactly | Hours |
|---|---|---|
| **A0. Decide and set up the account** | Get Ian and the team to confirm. Find out whether the team has an account. If not: create one (Free or Paid plan), turn on MFA for the root user, set up an IAM Identity Center user, add a budget alarm at $10, and pick a region. | 1.5 to 4 |
| **A1. Toolchain** | `nvm install 24`. Install AWS CLI v2 and run `aws configure sso`. `npx cdk init app --language typescript` in `Services/sharing/infra`, then `npx cdk bootstrap`. Use `NodejsFunction` (esbuild), `arm64`, `nodejs24.x`. Add `vitest`, `ajv`, `@aws-sdk/client-dynamodb` and `@aws-sdk/lib-dynamodb`. | 2 to 3 |
| **A2. Local database** | `brew install openjdk@21`, then download DynamoDB Local and start it on a port for the tests. Alternative: a dev table in AWS with prefixed keys for each test run. | 1 to 2 |
| **A3. Walking skeleton (go or no-go)** | Build a Lambda with a function URL (auth type `NONE`), one on-demand table, create and redeem invite, and Ed25519 verification with `node:crypto`. Replay `invite-happy-path` against DynamoDB Local. `cdk deploy`, then `curl` from the simulator. | 4 to 6 |
| **A4. Contract** | Same as C3, without the owner id in paths. | 1 to 1.5 |
| **A5. Table design** | One table:<br>• partition key `ACCOUNT#id`, `INVITE#id` or `GRANT#id`<br>• the snapshot on the grant item, or as its own item<br>• global secondary indexes `byOwner` and `byViewer`, for stop-all and delete<br>• TTL on invites only as cleanup (expiry is still checked in each write). | 2 to 3 |
| **A6. Router and auth** | One handler that routes on method and path. Verify the signed request. Use the same test-only clock and fault seams through an environment variable. | 2 to 3 |
| **A7. Invites as conditional writes** | **Redeem:** `UpdateItem` with `state = PENDING AND expiresAt > :now`.<br>**Reject:** `ADD failedBinds 1`, then a second conditional write to `DEAD` at 3.<br>**Approve:** `TransactWriteItems`: the invite moves from BOUND to ACTIVE, `Put` the grant, `Put` the snapshot, and `ConditionCheck` that the owner's account is `ACTIVE`.<br>**Decline** and **get.** Map `ConditionalCheckFailedException` (using `ReturnValuesOnConditionCheckFailure`) to the generic error. | 6 to 9 |
| **A8. Grants and snapshots** | **`PUT` snapshot:** a transaction that conditions on owner, not revoked and `seq < :seq`, plus a `ConditionCheck` on the account's generation and status. A refused `seq` is read back for the `staleSeq` answer.<br>**`GET`:** `BatchGetItem` of the account and the grant, then `canRead`, ETag and `304`.<br>**`DELETE` grant,** and **`DELETE /grants`** (add 1 to the generation). | 4 to 6 |
| **A9. `DELETE /account`** | Set `status = DELETING` with a conditional write. Query `byOwner` and `byViewer` page by page, and `BatchWriteItem` deletes, retrying unprocessed items. Then delete invites and devices. Idempotent, with the self-certifying key for retries after the purge. | 3 to 5 |
| **A10. Fixture replay (task 7.2)** | Same as C8, plus creating and dropping the DynamoDB Local table for each test file. | 6 to 8 |
| **A11. Deploy and settings** | Stack outputs for the URL, log retention of 7 days with sampled request logs, an alarm on errors, and the budget. Function URLs can't take a custom domain, so: for judging, use the `lambda-url` host and host the AASA file from the Lambda; long term, add CloudFront with an ACM certificate in us-east-1 and DNS. | 1.5 to 3 |
| **Backend total, without push** | | **34 to 54 h, about 6 to 9 days** |
| A12. Push (after the demo works) | `node:http2` to APNs with an ES256 token. It can be tested locally. FCM later. | 3 to 5 |

### Client steps for either option

| Step | What exactly | Hours |
|---|---|---|
| K1. `SyncClient` (task 7.3) | Build the signed request with CryptoKit `Curve25519.Signing`. Implement the endpoints, map the outcomes to `SnapshotUploading` and `SnapshotFetching` (throw on anything retryable), send the ETag, and handle invite create, redeem, poll, approve, reject and decline, plus push-token registration. Test it with a `URLProtocol` stub. | 6 to 8 |
| K2. Invite links | Turn on the Associated Domains entitlement and `.onOpenURL` in `AppRootView` (the placeholder for task 10.1 is already there). Read the token from the fragment and route a fresh install into viewer-only mode. | 2 to 4 |
| K3. Owner id on connections (Cloudflare only) | GRDB migration that adds `owner_account_id` to `viewer_connection`, and passes it through `ViewerStore`. | 1 to 2 |
| K4. Two-simulator test (task 10.2) | Invite, approve, share, remove, and check the cache is cleared within a minute in the foreground. Run it against the local service, then the deployed one. | 4 to 6 |

### How each fits the calendar

This assumes one person on the backend and one on the client in parallel. With one person doing both, add the client hours and expect to finish 2 to 3 days later.

| Date | Cloudflare | AWS |
|---|---|---|
| Wed 18 Nov | C0, C1 | A0, A1 |
| Thu 19 Nov | C2 (gate), C3 | A2, A3 |
| Fri 20 Nov | C4, C5 | A3 (finish), A4, A5 |
| Mon 23 Nov | C5 (finish), C6 | A6, A7 |
| Tue 24 Nov | C7, C8 | A7 (finish), A8 |
| Wed 25 Nov | C8 (finish), C9. **Backend done.** | A9 |
| Thu 26 to Fri 27 Nov | Free (Thanksgiving in the US) | A10, unless the team takes the holiday |
| Mon 30 Nov | K4 against the deployed service, fixes | A10 (finish), A11. **Backend done.** |
| Tue 1 Dec | Buffer, demo video, TestFlight | K4, fixes |
| Wed 2 to Thu 3 Dec | Freeze; make the repo public and add the licence | Buffer used up by K4; freeze on 3 Dec at the latest |
| Fri 4 Dec | Submit before 2:00pm PT | Submit before 2:00pm PT |

The client track (K1 to K3, then tasks 8.8 and 8.9) runs from 19 to 25 November against the contract from C3 or A4, using a stubbed transport until the backend is deployed.

### After the hackathon (both options)

- Move to a paid plan before any public release:
  - Cloudflare: Workers Paid, $5 a month.
  - AWS: upgrade before the Free plan's 6 months end, and raise the Lambda concurrency quota.
- Use your own domain:
  - Cloudflare: a custom domain on the Worker.
  - AWS: CloudFront with ACM. Budget 2 to 4 hours.
- Push on both platforms: APNs, then FCM through the `Device.platform` column. 4 to 8 hours.
- Add a rate limit per account on invite creation and redeem: the Workers rate-limiting binding, or AWS WAF. 2 to 3 hours.
- Write cross-platform crypto vectors and run an Android crypto spike with Tink. 1 day.
- Run a load test at about 10 times the expected peak with `k6`, polling with ETags. Half a day.
- State the provider's retention windows for deleted ciphertext in the privacy summary.

## Corrections to the earlier docs

| Doc | Claim | Correction |
|---|---|---|
| `cloud-sharing-options.md` | CloudKit public database: "Reading needs no iCloud account" | True but beside the point. Owners need iCloud to write and Viewers to redeem, and there is no supported route on Android. It fails R1. |
| `cloud-sharing-options.md` | Cloudflare Free plan: "plenty for the demo and judging" | True for judging. It needs the $5 Paid plan before any public release, because the cap stops service for the rest of the day. |
| `cloud-sharing-options.md` | Supabase: "would probably be paused during judging" | Yes, so Pro from day one. Its per-user billing also makes it the costliest option at scale: about $1,200 a month at 1M users, against $80 to $300 for the others. |
| `cloud-sharing-options.md` and the design | AWS function URL as the endpoint | It can't take your own domain. That needs CloudFront or API Gateway, which affects universal links and changing provider later. |
| `sharing-service-decision.md` | Python needs native packages built for Lambda | Prebuilt Linux wheels exist for `cryptography`, so this is weaker than stated. It doesn't change the ranking. |
| `sharing-service-decision.md` | Lowest delivery risk before 4 December | Only against the Swift and Python alternatives it compared. Cloudflare has less setup and a faster local loop. |
| `design.md` | API table | Missing calls for the owner to see a bound invite and for the Viewer to collect the grant after approval, plus the Decline call that was already noted. |

## Next steps

- [ ] Ian and the team choose between Cloudflare and AWS. If AWS, answer whether the team already has an AWS account.
- [ ] Buy the domain, or agree to use `workers.dev` or `lambda-url` until after judging.
- [ ] Run the go or no-go spike (C2 or A3) on Thursday 19 November.
- [ ] Update the API table in `design.md` (C3 or A4) and `tasks.md` 7.1 to 7.3 through Kiro.
- [ ] Update the status line in `sharing-service-decision.md` once decided.

## Sources

Checked on 18 November 2026. Earlier sources are listed in [`sharing-service-cloud-options.md`](sharing-service-cloud-options.md).

- Cloudflare: [Durable Objects pricing](https://developers.cloudflare.com/durable-objects/platform/pricing/), [Durable Objects limits](https://developers.cloudflare.com/durable-objects/platform/limits/), [Durable Object lifecycle](https://developers.cloudflare.com/durable-objects/concepts/durable-object-lifecycle/), [SQLite in Durable Objects GA with 10 GB per object](https://developers.cloudflare.com/changelog/post/2025-04-07-sqlite-in-durable-objects-ga/), [Workers pricing](https://developers.cloudflare.com/workers/platform/pricing/)
- AWS: [DynamoDB pricing](https://aws.amazon.com/dynamodb/pricing/), [DynamoDB capacity modes](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/capacity-mode.html), [Lambda web function endpoints and custom domains](https://docs.aws.amazon.com/lambda/latest/dg/web-functions-endpoints.html), [CloudFront with Lambda function URLs](https://aws.amazon.com/blogs/networking-and-content-delivery/secure-your-lambda-function-urls-using-amazon-cloudfront-origin-access-control/)
- Supabase: [pricing](https://supabase.com/pricing), [monthly active users](https://supabase.com/docs/guides/platform/manage-your-usage/monthly-active-users), [free project pausing](https://supabase.com/docs/guides/platform/free-project-pausing)
- CloudKit on Android: [CloudKit JS](https://developer.apple.com/documentation/cloudkitjs/cloudkit), [CloudKit JS and Web Services in an Android app (Apple Developer Forums)](https://developer.apple.com/forums/thread/14906), [authentication error after CloudKit JS sign-in (Apple Developer Forums)](https://developer.apple.com/forums/thread/841292)
- FCM: [send a message with the HTTP v1 API](https://firebase.google.com/docs/cloud-messaging/auth-server), [workers-jwt (service-account tokens on Workers)](https://github.com/sagi/workers-jwt)

Content from the linked sources was rephrased for compliance with licensing restrictions.
