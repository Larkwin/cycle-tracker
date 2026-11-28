# Cloud options for sharing

> **Historical record.** This doc records the options considered in November 2026. What was built is in [`design.md`](../../.kiro/specs/we-want-to-build-an/design.md) and [`sharing-service-aws-build-plan.md`](sharing-service-aws-build-plan.md).

**Status:** analysis for the team, 17 November 2026. Nothing is decided yet.

This widens [`sharing-service-decision.md`](sharing-service-decision.md), which proposed TypeScript on AWS Lambda and is still waiting for Ian to confirm. The local, serverless options are covered separately in the doc "Sharing without a server" (https://claude.ai/artifact/6wgVmVr2DbbSpsTR9oHSBp).

## Summary

- **Cloud sharing keeps every requirement as written.** The client was built for a server. `Outbox`, `ViewerStore` and the protocols in [`SharingTransport.swift`](../../Packages/CycleStore/Sources/CycleStore/SharingTransport.swift) only need a `SyncClient` (task 7.3) for whichever backend is chosen.
- **The backend is small.** It stores sealed blobs, applies a few rules (single-use invites, owner-only writes, `seq`, revocation) and runs a staged delete. Push is optional. The hard parts are identity, local testing, and keeping it running until judging ends on 29 January 2027.
- **Recommendation: Cloudflare Workers with Durable Objects.** It keeps the design as written and has the least setup of the custom-service options: no Docker or Java, a free plan that covers judging, and one deploy command.
- **If the team won't add TypeScript, use the CloudKit public database.** It needs no backend code at all. The costs are that sharing needs an iCloud account and the invite rules move to the owner's phone.
- Whichever backend is chosen, ship the first version without silent push.

## What the backend has to do

| Job | Requirement | Notes |
|---|---|---|
| Store one sealed snapshot per grant and refuse an older `seq` | 8.9, 12.2 | Needed |
| Return one identical empty result for revoked, removed, stopped and never-uploaded | 8.10, 8.16 | Needed |
| Let only the grant's owner write its snapshot | 8.11 | Defence in depth: only that grant's Viewer can open the blob anyway |
| Invites: single use, 7-day expiry, at most 3 rejected binds, first redeem wins | 8.4, 8.17, 8.18 | Server-enforced in the design. The owner's approval also gates everything |
| Stop all sharing in one step | 8.15 | A generation bump in the design |
| Delete account: kill reads at once, then purge, idempotent on retry | 9.7, 9.10 | Needed |
| Give each phone an identity with no email | 1.6, 9.2 | An Ed25519 key pair in the design |
| Silent push | 8.9 | Optional. The design meets 8.9 with 15-second foreground polling and sync-before-render, and treats push as "best effort", not a pass criterion |

Every snapshot is sealed to one Viewer under its own grant key, so the server never needs to read data, and removing someone means deleting one grant's blob. Any store with conditional writes and deletes can do the job. The options below differ in setup, testing, cost and who sees the metadata, not in what they protect.

## Options

### 1. AWS: Lambda and DynamoDB (the current proposal)

TypeScript on Node.js 24 in Lambda, behind API Gateway or a Lambda function URL, which gives a function its own HTTPS endpoint without API Gateway. DynamoDB conditional writes, infrastructure in CDK.

For:

- The design maps one to one. Every transition is a conditional write, and the fixtures and the notes for task 7.1 were written with DynamoDB in mind.
- Node's standard library covers Ed25519 and APNs over HTTP/2.
- The Always Free allowances still apply: Lambda gets 1M requests and 400,000 GB-seconds a month, and DynamoDB gets 25 GB with 25 read and 25 write capacity units.

Against:

- The most setup: an AWS account, IAM, CDK bootstrapping, API Gateway or a function URL, and the table design.
- Local tests need DynamoDB Local, which needs Java 17+ or Docker. Neither is installed. The alternatives are a dev table in AWS, or DynamoDB Local in AWS CloudShell.
- Accounts opened since 15 July 2025 get $100 in credits plus up to $100 more on a Free plan. The plan ends after 6 months or when the credits run out, and the account then closes unless upgraded. An account opened now would last past judging. We don't know yet whether the team already has an AWS account.
- Adds Node.js and TypeScript.

### 2. Cloudflare: Workers and Durable Objects

A Worker routes requests. One Durable Object per owner account holds that owner's invites, grants, generation and snapshots in its own SQLite database. Requests to one object run one at a time, so each transition is ordinary code in a transaction rather than a conditional expression.

For:

- Single-use invites and `seq` checks become plain code. Stop all sharing is one `UPDATE`, and delete account clears one object. Replaying the fixtures is straightforward.
- `wrangler dev` runs Workers and Durable Objects locally, with no Docker or Java. It does need Node.js and npm, but `nvm` is already installed.
- The Free plan includes Durable Objects on the SQLite backend:
  - limits per day: 100,000 requests, 13,000 GB-seconds, 5M rows read and 100,000 rows written;
  - storage: up to 5 GB.

  Past a limit, calls fail until 00:00 UTC. That is plenty for the demo and judging; a Viewer polling every 15 seconds makes about 240 requests an hour while the app is open.
- Workers verify Ed25519 signatures through WebCrypto, so the design's key-pair accounts work as written.
- One deploy command and no IAM.

Against:

- Adds Node.js and TypeScript, the same as AWS.
- APNs is not covered by any official doc. In an open GitHub issue (August 2025), the workerd lead at Cloudflare said deployed Workers reach APNs over HTTP/2 through Cloudflare's proxy, but `wrangler dev` cannot, because workerd has no HTTP/2. Push can therefore only be tested on a deployed Worker, which is one more reason to ship without it first.
- The Worker has to find the right object, so invite and grant URLs carry the owner's account id. This is a small change to the API table in `design.md`.

### 3. Supabase: Postgres with row-level security

Hosted Postgres. Anonymous sign-in gives each phone an identity with no email, row-level security policies limit who reads and writes each row, and the invite and grant transitions are SQL functions.

For:

- An official Swift client, `supabase-swift`, which needs iOS 16+, Xcode 26+ and Swift 6.2+. This Mac has Xcode 27.2 and Swift 6.4.2.
- Anonymous sign-in replaces the design's account creation and challenge login.
- Postgres transactions and row locks handle single-use invites, `seq` and the generation counter.
- Possibly no TypeScript at all. Edge Functions are needed only for push.

Against:

- Free projects pause after one week of inactivity, so the backend would probably be paused during judging. Pro starts at $25 a month.
- Local development needs Docker or a compatible runtime such as Podman or colima. An experimental native runtime exists for Apple silicon. Otherwise, test against a hosted dev project.
- The logic lives in SQL and policies, which adds a third language. An over-broad policy is the classic mistake, although here it could only expose ciphertext.
- Identity moves from the design's key pair to Supabase Auth, so the delete saga's "identity key kept until the server confirms" becomes an auth session.

### 4. CloudKit public database (Apple)

The app's CloudKit container acts as a blind store. The owner writes one record per grant holding the sealed snapshot, and the Viewer reads it by its record name. There is nothing to deploy or run.

For:

- Swift only, using a system framework. No new toolchain and no service to operate.
- Reading needs no iCloud account. Public records are world-readable and writable only by their creator by default. Roles (World, Authenticated, Creator) can be set per record type, so owner-only writes and deletes come for free.
- Removing a person means the owner deletes that grant's record. Stop all sharing deletes each grant's record.
- Query subscriptions work on the public database, and Apple sends the silent pushes. No provider server or APNs key is needed.
- No charge at this scale. Apple's page now says only "up to 1PB of storage" for public data, with no per-user formula.

Against:

- Writing needs an iCloud account. The owner needs one to share, and so does the Viewer, to redeem an invite. People without iCloud can't use sharing.
- With no server code, there are no server-side rules:
  - Invite expiry, the bind limit and single use move to the owner's phone, which already has the `InviteState` reducer. This stays safe because nothing is shared until the owner approves. The service-only fixture scenarios no longer apply.
  - "First to create a record name wins" is documented only for the Web Services `create` operation. The native API needs testing before we rely on it.
  - The public database has no custom zones, so there are no atomic multi-record writes. Stop all sharing and delete account become several deletes, retried until done.
- No local emulator. Tests run against the container's development environment, which `xcrun cktool reset-schema` resets. The simulators need iCloud accounts signed in, and the two-simulator test (task 10.2) needs two accounts.
- The schema has to be deployed to the production environment before TestFlight builds can use it.
- Apple sees which records are written and read, and when. The team can see records and their creators' ids in CloudKit Console.
- CloudKit may throttle polling every 15 seconds. Check this in a spike.

### 5. CloudKit sharing (`CKShare`)

Apple enforces access per participant. However, every participant needs an iCloud account, and the owner and participants can see each other's name and email or phone. That conflicts with the private labels and Viewer-chosen display names in the design. Each Viewer would also need their own zone and share, because each sees different categories. Apple's share link replaces our invite flow. Not recommended.

### Ruled out

- **Firebase.** It works technically: anonymous sign-in, rules that check `request.auth.uid`, and transactions. But it puts Google's SDK and hosts into a period tracker, and the privacy research reports that Google agreed to pay $48M in the Flo class action (secondary source, [`research/03-privacy.md`](../research/03-privacy.md)). The emulator needs Java 11+ and Node.js 16+. It also breaks the design's check that the app contacts only the Sharing Service host.
- **A Swift server (Vapor or Hummingbird) on Fly.io or a VPS.** One language, but an always-on machine to run through judging. Fly.io has no free tier for new organisations; a personal organisation's monthly bill under $5 is waived. The shared reducers would also have to build on Linux without CryptoKit (see `sharing-service-decision.md`).

## Comparison

| | AWS | Cloudflare | Supabase | CloudKit public DB |
|---|---|---|---|---|
| New language or toolchain | TypeScript, Node.js, CDK | TypeScript, Node.js | SQL (TypeScript for push) | None |
| Local tests without Docker or Java | No (dev table or CloudShell) | Yes | No (hosted dev project instead) | No emulator; dev environment |
| Invite rules enforced by the server | Yes | Yes | Yes | No, by the owner's phone |
| Account the user needs | None (key pair) | None (key pair) | None (anonymous sign-in) | iCloud, to share or redeem |
| Silent push | Yes | Deployed Worker only | Edge Function | Built in |
| Cost until 29 Jan 2027 | Free (Always Free allowances) | Free plan | $25 a month (Pro) | Free |
| Who sees the sharing graph | Team and AWS | Team and Cloudflare | Team and Supabase | Apple; team in the console |
| Design changes | None | Owner id in URLs | Identity via Supabase Auth | Invite rules on the phone; sharing needs iCloud |

None of the four needs a change to `requirements.md`. All four providers are US companies, so they could be asked for metadata, but never for readable data.

## Simplifications for any backend

1. **Ship without silent push.** Foreground polling and sync-before-render already meet Req 8.9 as the design defines it. Add push after the demo works.
2. **Sign requests instead of keeping sessions (AWS, Cloudflare).** Each request carries an Ed25519 signature over the method, path, timestamp and body hash. That removes the session table and the challenge round trip. Replays are harmless, because uploads carry `seq` and deletes are idempotent.
3. **Keep the owner's approval as the final gate.** It makes a weaker store safe: even if two people redeem one invite, nothing is shared until the owner checks the name and code.
4. **Keep the fixtures as the contract.** The notes for task 7.1 in `sharing-service-decision.md` still apply to AWS and Cloudflare: a Decline endpoint, checking expiry inside the write, retrying `DELETE /account` after a lost response, grants where the deleting account is the Viewer, and test seams.

## What changes in the client

- **`SyncClient` (task 7.3)** is the only backend-specific client code. It implements `SnapshotUploading` and `SnapshotFetching` plus the invite and account calls.
- **Unchanged:** `Outbox`, `ViewerStore`, `ViewerCache`, `ShareCrypto`, `project` and `DeleteSaga`.
- **Task 7.1** is the service for AWS, Cloudflare and Supabase. For CloudKit it becomes record types and security roles set up in CloudKit Console.

## Recommendation and next steps

Use Cloudflare Workers with Durable Objects. It keeps the design, the fixtures and the server-side rules as written, needs no Docker or Java, costs nothing through judging, and is less setup than AWS.

- [ ] Ian and the team confirm, replacing the Lambda proposal in `sharing-service-decision.md`
- [ ] Spike, half a day: install Node.js with `nvm`, scaffold a Worker with one Durable Object, and replay `invite.json` locally
- [ ] Add the owner's account id to the invite and grant URLs in `design.md`
- [ ] Build push only after the demo works end to end

If the team would rather stay in Swift, use the CloudKit public database, after a one-day spike that covers:

- iCloud on two simulators;
- the redeem flow with the owner's phone as the authority;
- deploying the schema to production;
- throttling under 15-second polling.

## Sources

Checked on 17 November 2026.

- CloudKit: [CKDatabase](https://developer.apple.com/documentation/cloudkit/ckdatabase), [public database scope](https://developer.apple.com/documentation/cloudkit/ckdatabase/scope/public), [designing with CloudKit](https://developer.apple.com/icloud/cloudkit/designing/), [save policies](https://developer.apple.com/documentation/cloudkit/ckmodifyrecordsoperation/savepolicy), [Web Services modify records](https://developer.apple.com/library/archive/documentation/DataManagement/Conceptual/CloudKitWebServicesReference/ModifyRecords.html), [record zones](https://developer.apple.com/documentation/cloudkit/ckrecordzone), [CloudKit overview](https://developer.apple.com/icloud/cloudkit/), [CKShare](https://developer.apple.com/documentation/cloudkit/ckshare), [CKUserIdentity](https://developer.apple.com/documentation/cloudkit/ckuseridentity), [CKQuerySubscription](https://developer.apple.com/documentation/cloudkit/ckquerysubscription), [WWDC21 session 10118](https://developer.apple.com/videos/play/wwdc2021/10118/)
- Supabase: [pricing](https://supabase.com/pricing), [anonymous sign-ins](https://supabase.com/docs/guides/auth/auth-anonymous), [CLI getting started](https://supabase.com/docs/guides/local-development/cli/getting-started), [supabase-swift releases](https://github.com/supabase/supabase-swift/releases)
- Firebase: [anonymous auth on iOS](https://firebase.google.com/docs/auth/ios/anonymous-auth), [emulator suite install](https://firebase.google.com/docs/emulator-suite/install_and_configure), [rules conditions](https://firebase.google.com/docs/firestore/security/rules-conditions), [transactions](https://firebase.google.com/docs/firestore/manage-data/transactions)
- Cloudflare: [Durable Objects pricing](https://developers.cloudflare.com/durable-objects/platform/pricing/), [Durable Objects limits](https://developers.cloudflare.com/durable-objects/platform/limits/), [development and testing](https://developers.cloudflare.com/workers/development-testing/), [installing Wrangler](https://developers.cloudflare.com/workers/wrangler/install-and-update/), [workerd issue 4841 (HTTP/2)](https://github.com/cloudflare/workerd/issues/4841), [Web Crypto](https://developers.cloudflare.com/workers/runtime-apis/web-crypto/)
- AWS: [Free Tier plans](https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/free-tier-plans.html), [AWS Free Tier](https://aws.amazon.com/free/), [Lambda function URLs](https://docs.aws.amazon.com/lambda/latest/dg/urls-configuration.html), [DynamoDB Local](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/DynamoDBLocal.DownloadingAndRunning.html)
- Fly.io: [pricing](https://docs.fly.io/about/pricing), [`fly deploy`](https://docs.fly.io/flyctl/deploy)

Content from the linked sources was rephrased for compliance with licensing restrictions.
