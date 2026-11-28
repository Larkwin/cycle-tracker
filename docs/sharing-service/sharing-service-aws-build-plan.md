# Sharing Service on AWS: build plan and owners

2026-11-18 · Diya Burman

> **Handed off to Kiro on 18 November 2026.** This is the exported build plan from the team's shared Claude Doc. From here on, this file and `tasks.md` are the source of truth; update them rather than the Claude Doc. Wherever a step says "Claude", read it as the coding agent, which is now Kiro. The same rules hold:
>
> - no installs without Diya's go-ahead. AWS commands and deploys need none, because the account is a sandbox with no real data or money at stake (Diya, 19 November);
> - AWS only through `AWS_PROFILE=cycle` in `us-east-1` (the organization blocks `us-east-2`), never with access keys;
> - nothing private in the repo, because it goes public: no keys, no AWS account ID, no alarm email address, no `cdk.context.json`.

## Summary

We build the Sharing Service on AWS, as Ian and Diya confirmed on 18 November 2026: TypeScript on Lambda (Node.js 24, arm64) behind an API Gateway HTTP API, one DynamoDB table, and infrastructure in CDK.

- **Who does what.** Claude does everything programmatic in the repo: the service, the infrastructure code, tests, the iPhone app code, docs, and the deploy commands. Diya does what needs a person: accounts, logins, consoles, Apple setup, reviews and the two-phone test. Claude runs no install without Diya's go-ahead. AWS commands and deploys need none, because the account is a sandbox.
- **Targets.**
  - **Thu 19 Nov:** the dev stack answers from the simulator. This is the go/no-go gate.
  - **Tue 24 Nov:** the service is complete on dev.
  - **Tue 1 Dec:** sharing works in the app against the production stack.
  - **Wed 2 to Thu 3 Dec:** the two-simulator test (it can run earlier), the demo video and the freeze.
  - **Fri 4 Dec:** submit before 2:00pm PT.
- **Effort.** Claude's part is about 56 to 82 engineer-hours of work: 28 to 40 for the service and 28 to 42 for the app. Diya's part is about 10 to 14 hours. Claude's elapsed time depends on how often sessions run and how fast reviews and approvals come back. Running two Claude sessions in parallel, one on the service and one on the app, is what makes the dates work.
- **The long pole is the app screens, not the backend.** The Circle and Viewer screens (tasks 8.8 and 8.9) are 14 to 22 of Claude's hours. None of the earlier docs counted them.
- **Kept from the earlier analysis:**
  - push notifications are cut for the hackathon;
  - the server enforces the invite rules;
  - the JSON fixtures in `fixtures/transitions/` are the contract;
  - a first TestFlight build goes to Apple's review early, on Fri 20 Nov, because the review takes 24 to 48 hours and isn't guaranteed.
- **Smaller than the stress test's estimate.** That estimate was 34 to 54 hours for the AWS service. With the team's AWS experience, the account and CDK setup is quicker, which brings it to 28 to 40 hours.

## Decisions and inputs needed first

All nine inputs were settled on 18 November. The app name runs on a placeholder until the team picks one.

| Input | Why it's needed | Who | Needed by | Recommendation | Decided (18 Nov) |
| --- | --- | --- | --- | --- | --- |
| AWS account and region | Where both stacks deploy | Diya | 2026-11-19 | An account the team already uses. A US region near most judges, such as `us-west-2` or `us-east-1`. | `us-east-1`, in the sandbox account Diya signs in to through the organization's access portal. The organization blocks `us-east-2` (found 18 Nov); `us-east-1` and `us-west-2` are allowed. The account ID stays out of the repo. |
| AWS access on this Mac: an IAM Identity Center (SSO) user and profile | Claude runs the CDK commands through `AWS_PROFILE`, and never sees keys | Diya | 2026-11-19 | A permission set that can deploy CDK (AdministratorAccess is fine for the hackathon). Profile name `cycle`. | Done. The `cycle` profile works, and `cdk bootstrap` succeeded in `us-east-1` on 18 Nov. |
| Bundle id to replace `com.example.cycletracker` | App Store Connect, signing and universal links all need the real one | Diya | 2026-11-19 | A reverse-DNS id under a domain the team controls | `co.larkwin.cycletracker`, confirmed 18 Nov. |
| Apple Team ID and an active Apple Developer Program membership | Signing, TestFlight, and the `apple-app-site-association` file (`<TeamID>.<bundle id>`) | Diya | 2026-11-19 | — | `5T9HH2XGH7` |
| App name (still a placeholder in `design.md`) | Creating the App Store Connect record. Names must be unique on the store. | Diya and Ian | 2026-11-20 | Pick it now. TestFlight shows it to judges. | Placeholder `CycleTracker` for now. The real name must be in before step 27, the build judges install. |
| Our own domain for the API, or the default `execute-api` address | The API host and universal links | Diya and Ian | 2026-11-20 | The default address for the hackathon, unless a domain is already in Route 53 in the same account | The default `execute-api` address. No domain needed. |
| Note 4 in `sharing-service-decision.md`: does `DELETE /account` also delete grants made *to* the account? | Delete behaviour and its fixtures | Diya and Ian | 2026-11-20 | Yes. With the `byViewer` index it is one query. | Yes. Deleting an account deletes everything tied to it, including grants made to it. |
| Email address for alarms and the budget alert | CloudWatch alarms and the AWS Budgets alert | Diya | 2026-11-24 | A shared inbox both of you read | Diya's address, passed in at deploy time and never committed to the repo. |
| Point-in-time recovery (PITR) on the DynamoDB table | Recovering from a bad write, against keeping deleted ciphertext for up to 35 days | Diya and Ian | 2026-11-24 | Off for the hackathon, for the privacy promise. Revisit before launch. | Off. |

Already settled, so these need no further decision:

- no push in the hackathon build;
- signed requests instead of sessions;
- the owner generates each grant id;
- the API additions from the stress test: `GET /invites/{id}` and `DELETE /invites/{id}`.

## Contract decisions

Settled on 19 November 2026, after the review of the sharing flow. Step 10 writes these into `design.md` (the API table and data model) and into tasks 7.1 to 7.3. The Phase 2 text below already follows them.

### Decided by Diya

**A. The Viewer's phone checks that its grant key came from the owner.** Nothing proves this today. Anyone can wrap a key to the Viewer's public key, so someone in control of the service could hand the Viewer a grant key of their own and serve invented snapshots under the owner's name. They still couldn't read the owner's real data.

- The fix reuses the secret both phones already share from the invite code and token. `ShareCrypto.deriveInviteKeys` derives a third key, `grantKeyMacKey`, with HKDF-SHA256 and the info `CycleCore.ShareCrypto.grantKeyMAC.v1`.
- At approve, the owner's phone sends `grantKeyMac = HMAC-SHA256(grantKeyMacKey, inviteId || grantId || wrappedKey)` with the wrapped key. The service stores it on the grant and returns it with the wrapped key from `GET /invites/{id}`.
- The Viewer's phone checks it, in constant time, before it unwraps or stores the grant key. A failed check is handled like any failed invite. The Viewer's invite secrets are deleted only after the check.
- Snapshots need no signatures. They are sealed with ChaChaPoly, which refuses anything not sealed with the grant key, and the service never has that key.
- This holds only while a grant's key never changes after approval, which is true in this design. Replacing grant keys later would need owner signatures.
- Build it together with B, and never cut B on its own. A is safe only because B keeps the token from the service. Without B, the service could guess the code offline and rebuild this key.
- The open-decision comment in `SnapshotSealing.swift` is reworded to point here. `SnapshotSealer` and `SnapshotOpener` don't change.

**B. Redeem no longer sends the invite token.**

- Both phones derive `redeemKey = HKDF-SHA256(token)`, 32 bytes, with the info `CycleCore.ShareCrypto.inviteRedeem.v1`.
- `POST /invites` sends `redeemHash = SHA-256(redeemKey)` where it used to send the token hash. `POST /invites/{id}/redeem` sends `redeemKey`, and the service checks it against `redeemHash`.
- The service never learns the token. The token is the salt that stretches the code, so the service has nothing to test guessed codes against. An offline guess now needs both the link and the service's stored data. The "Residual risk" text in `design.md` is updated to say so. The PAKE item in `requirements.md` stays out of scope.
- Ian confirmed on 19 November that the token reaches the service nowhere else.

**C. Copies that outgrow the size limit are out of scope for the first version** (`requirements.md`).

- The service answers `413` with `tooLarge` when a blob is longer than 393,244 bytes: 96 buckets of 4 KiB plus the 28-byte seal overhead. That keeps a copy under DynamoDB's 400 KB item limit. The same check applies to the first copy sent with approve.
- `SyncClient` maps `413` to a new `SnapshotUploadOutcome.tooLarge`. The outbox drops the job, as it does for `notOwner`, so it doesn't retry forever. The next change to that person's view tries again.

**D. Kiro writes the spec.** Step 10 turns this section into `design.md` and the tasks, then builds from them.

**E. Review before testers install sharing.** Step 11 is the 20-minute read of the contract by Diya and Ian. It must happen before any build with sharing reaches TestFlight, because the service has to keep accepting the format of every installed build.

### Standard choices

These have standard answers, change nothing users see and nothing the service can learn. Nobody objected to them.

1. **Bodies.** JSON with camelCase fields. Binary values (keys, MACs, blobs) are base64url without padding.
2. **Request signing.** Ed25519 over `METHOD\nPATH\nX-Time\nhex(SHA-256(body))`. `X-Time` is in Unix seconds. `PATH` has no query string, because the API uses none. `X-Key` and `X-Sig` are base64url. A time more than 5 minutes off gets its own error, `clockSkew`, so the app can ask the user to check the phone's date and time. A replay inside the window is harmless, because every write is conditional or safe to repeat.
3. **Ids and expiry.** Invite and grant ids are random UUIDs made on the owner's phone, and the service refuses duplicates. The service sets the 7-day invite expiry from its own clock. This settles the grant-id note in `SnapshotSealing.swift`.
4. **Invite link.** `https://<api host>/i#<inviteId>.<token>`, with the token in base64url. The part after `#` never reaches a server.
5. **ETag and polling.** The ETag is the copy's `seq`, in quotes. "Shared with me" polls every 15 seconds while open (already built). The two waiting screens poll their invite every 5 seconds while open, and once when the app opens. Since step 25h (26 November) the owner's invite screen polls every 2 seconds; the Circle tab and the recipient's waiting screen stay at 5.
6. **Errors.** `{"error": "<code>"}`, from a fixed list written in step 10. The generic invite error is a `404` with the same body, byte for byte, for unknown, expired, used and dead invites.
7. **Deleting an account** also deletes the invites it redeemed that were never approved.
8. **Out-of-date spec.** Remove session login, push tokens, the Device table and silent push from `design.md` and tasks 7.1 to 7.3.
9. **Versions.** Exact versions in `package.json`, with a lockfile. Node 24 in `.nvmrc`.

### Answers to the spec's open questions

Kiro's spec update for step 10 left seven questions open, numbered 4 to 10 under "Open questions for review" in `design.md`. They were settled on 19 November 2026.

**Decided by Diya:**

- **9. What the invited person sees after a rejected bind.** A rejected bind sends the invite back to `pending`, and the design allows three tries. So the recipient's flow doesn't end when its waiting screen gets the generic invite error after its redeem was accepted.
  - The screen shows a neutral message with a way to enter the code again, for example "Couldn't connect yet. Check the code with the person who invited you, then enter it again."
  - The message doesn't say the code was wrong. A decline or an expiry gives the same error, and the phone can't tell them apart.
  - The phone keeps the invite token and drops the code that was entered. A redeem with the new code works while the invite is `pending`.
  - If a redeem itself gets the generic invite error, the phone shows "This invite can't be used" and deletes the invite secrets.
  - The new wording goes in `CopyCatalogue`.
- **10. How long the invited person has to pick up an approved connection.** Approve sets the invite's `ttl` to 30 days after approval. Until then, `GET /invites/{id}` gives the recipient the active invite, whatever the 7-day `expiresAt` says. After that, the recipient gets the generic invite error. The owner's Circle would still show the person as connected. That edge case is accepted for the first version, and the owner can remove the person and invite them again.

**Standard choices:**

- **4. Lost responses: an exact repeat succeeds.** `POST /invites`, redeem and approve answer `204` when they repeat a write that already succeeded, from the same caller with the same content. That covers:
  - a repeat `POST /invites` with the same `redeemHash`;
  - a repeat redeem while the invite is `bound` to the same recipient with the same `bindMac`;
  - a repeat approve while the invite is `active` with the same grant id.

  Anything else that finds the id taken still gets `duplicateId` or the generic invite error. The app just retries, with no lookup first, so the "Lost responses" rule in `design.md` goes. Every write stays safe to repeat.
- **5. Invite index: yes.** The Invite item carries `GSI2PK = VIEWER#<recipientId>` while it is `bound` or `active`. A rejected bind removes it, along with the recipient.
- **6. Signed string: yes, lower-case hex.**
- **7. Id letter case.** Ids are lower case on the wire. `SyncClient` sends them in lower case, the service lower-cases any it receives, and every response uses lower case. The service checks the signature against the path exactly as received, before it lower-cases anything.
- **8. Body field names: yes,** as `design.md` lists them: `inviteId`, `redeemHash`, `redeemKey`, `agreementPub`, `bindMac`, `sealedName`, `grantId`, `wrappedKey`, `grantKeyMac`, `blob` and `seq`.

**Kiro's follow-up questions.** Folding in these answers left three more questions, numbered 4 to 6 in `design.md`, and one gap. They were settled the same day.

- **Limits on a repeated redeem: both confirmed.** A repeat redeem answers `204` while the invite is `bound` only before `expiresAt`. While the invite is `active` with the same recipient and `bindMac`, it answers `204` only within the 30 days after approval.
- **Clearing the recipient.** A rejected bind, and a decline of a `bound` invite, remove all of the recipient's data from the invite: `recipientId`, `recipientPub`, `bindMac`, `sealedName` and `GSI2PK`. Otherwise a dead invite could keep a recipient's key and sealed name where deleting that recipient's account can't find them.
- **A reject that gets the generic invite error: confirmed.** The owner's phone keeps its invite secrets, and the next poll of `GET /invites/{id}` decides.
- **"Remove this invite" (decided by Diya).** The recipient's waiting screens get a "Remove this invite" button, both while waiting for approval and on "Couldn't connect yet".
  - It deletes the invite's Keychain item and `invite_local` row on the phone, and returns to where the recipient started.
  - It doesn't contact the service. Only the owner can end an invite there, and the invite expires on its own.
  - The wording goes in `CopyCatalogue`.

**Kiro's third pass** found three more gaps, settled the same day:

- **A reject names the bind it rejects.** The reject body carries the `bindMac` being rejected, and the write's condition requires it to match. Otherwise a reject retried after a lost response could reject a new bind the owner never checked. Approve carries it too, with the same condition, so a grant only ever goes to the bind the owner checked.
- **Every invite has a `ttl`.** Create sets `ttl` to `expiresAt`, and approve moves it to 30 days after approval. Without this, an invite that expires or is removed while `bound` would keep the recipient's key and sealed name on the service indefinitely.
- **Where "Remove this invite" leads on a new install.** On a phone with nothing else on it, such as a new install made only to accept this invite, it leads to the start screen a new install shows. Nothing else on the phone changes.

## The checklist, in order

There are thirty steps: Claude owns 20, Diya 6, and Diya and Ian 4 together. Work down the list, and update Status as you go. Steps 19 to 24 run in a second Claude session alongside the service work.

_[Timeline: plan by track · 18 Nov to 4 Dec 2026. See the checklist table below for the same dates.]_

The service is done on dev by 24 November. The Circle and Viewer screens run to 1 December, and they set the finish date.

| # | Step | Owner | Depends on | Hours | Target | Status |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | Confirm the inputs in "Decisions and inputs needed first" | Diya and Ian | — | 1 | 2026-11-19 | Done |
| 2 | Install the AWS CLI, Node.js 24 (through `nvm`) and a JDK 21 for DynamoDB Local | Claude | Diya approves the installs | 0.5 | 2026-11-18 | Done |
| 3 | Set up the `cycle` SSO profile and log in: `! aws configure sso` | Diya | 1, 2 | 0.5 | 2026-11-19 | Done |
| 4 | Scaffold `Services/sharing/`: TypeScript, CDK app, Lambda, HTTP API, table, Vitest, DynamoDB Local runner | Claude | 2 | 2 to 3 | 2026-11-19 | Done |
| 5 | Walking skeleton: signed requests, create and redeem an invite, `invite-happy-path` replayed locally | Claude | 4 | 3 to 4 | 2026-11-19 | Done |
| 6 | **Gate:** `cdk bootstrap`, the first deploy of `SharingDev`, the smoke checks, `/health` from the simulator | Claude | 3, 5 | 0.5 to 1 | 2026-11-19 | Done |
| 7 | Choose the bundle id, select the team in Xcode, create the App Store Connect record | Ian | 1 | 1 | 2026-11-19 | Done (Ian, by 26 November, as Diya reported). App id registered, Apple's updated Program License Agreement accepted, and the App Store Connect record created. Not confirmed yet: Associated Domains for the app id (see step 9), which a Release build for a phone and installing on a phone both need. |
| 8 | Set the bundle id and signing in the project; add a `/privacy` page to the service | Claude | 7 | 0.5 to 1 | 2026-11-20 | Done (Kiro, 19 November): `co.larkwin.cycletracker` with team `5T9HH2XGH7`, tested on the simulator only; `/privacy` deployed to `SharingDev`. Device builds wait for Apple's updated agreement |
| 9 | Upload a first TestFlight build (no sharing yet) and submit it for Beta App Review | Ian | 8 | 1 to 1.5 | 2026-11-20 | Not started. Since step 20 the app has the Associated Domains entitlement, so turn on Associated Domains for the app id `co.larkwin.cycletracker` (Certificates, Identifiers & Profiles → Identifiers) before signing a Release build |
| 10 | API contract: the API table and DynamoDB model in `design.md`; tasks 7.1 to 7.3 updated in Kiro | Claude | 5 | 1 to 1.5 | 2026-11-20 | Done |
| 11 | Review the contract | Diya and Ian | 10 | 0.5 | 2026-11-20 | Done: no changes (19 November) |
| 12 | Invite endpoints | Claude | 10 | 5 to 7 | 2026-11-23 | Done locally (Kiro, 19 November): `GET /invites/{id}`, reject and decline, with tests against DynamoDB Local. Deployed to `SharingDev` (Kiro, 22 November) |
| 13 | Grant and copy endpoints | Claude | 10 | 4 to 5 | 2026-11-23 | Done locally (Kiro, 22 November): `PUT` and `GET /grants/{id}/snapshot`, `DELETE /grants/{id}` and `DELETE /grants`, with tests against DynamoDB Local. Deployed to `SharingDev` (Kiro, 22 November) |
| 14 | `DELETE /account` | Claude | 13 | 3 to 4 | 2026-11-24 | Done locally (Kiro, 22 November): the staged purge through `byOwner` and `byViewer`, and a retry after a fault part-way through it, with tests against DynamoDB Local. Deployed to `SharingDev` (Kiro, 22 November). The repeat passes before the account is deleted are done (Kiro, 22 November): up to 3 more passes through `byOwner` and `byViewer` after the main purge, with tests against DynamoDB Local |
| 15 | Fixture replay against DynamoDB Local (task 7.2) | Claude | 12 to 14 | 5 to 7 | 2026-11-24 | Done locally (Kiro, 22 November): every scenario marked `service` in the three fixture files replayed through the handler, including the concurrent redeem with `Promise.all` and the `failBeforeAnyWrite`, `failMidPurge` and `dropResponse` faults, with 8 new service-only invite scenarios and 1 new delete scenario, and all three files validated with Ajv, with tests against DynamoDB Local |
| 16 | Operations in CDK: alarms, budget, throttling, log retention, no IP addresses in logs | Claude | 6 | 2 to 3 | 2026-11-24 | Done locally (Kiro, 22 November): the alarms, the budget (in `SharingDev` only), the function's log group kept for 7 days, no API access logs and the narrower table permissions, in `infra/sharing-stack.ts`, with assertions on both stacks' templates. The alarm address is the `AlarmEmail` parameter, passed at deploy time. Deployed to `SharingDev` (Kiro, 22 November). The CDK feature flags are set (Kiro, 22 November): 103 flags at their recommended values in `cdk.json`, deployed with step 18 |
| 17 | Confirm the alarm email subscription (click the link AWS sends) | Diya | 16 | 0.1 | 2026-11-24 | Done (Ian, 22 November): `SharingDev`'s subscription is confirmed |
| 18 | Deploy dev and run the smoke test | Claude | 15, 16 | 1 | 2026-11-24 | Done (Kiro, 22 November): `SharingDev` now runs steps 12 to 16 and the service side of step 20, with the 103 CDK feature flags, the two alarms, the budget, the 7-day log group and the narrower table permissions. Its address didn't change. The full smoke test passed all 24 checks against it, with no `AccessDeniedException` in the logs. The log group Lambda created on 19 November is deleted (Claude, 22 November) |
| 19 | `SyncClient` (task 7.3), with tasks 7.4 to 7.7, which it calls: part 1 is 7.4, 7.6 and 7.7; part 2 is 7.5 and 7.3 | Claude | 10 | 10 to 13 | 2026-11-23 | Part 1 done (Kiro, 23 November): 7.4 (`redeemKey`, `redeemHash`, `grantKeyMac` and its check, with test vectors checked in Python), 7.6 (`SnapshotUploadOutcome.tooLarge`, dropped by the outbox, and the outdated comments) and 7.7 (migration v4 for `invite_local`, the `invite.<invite id>` Keychain item, and the invite secret rules in `InviteSecrets.swift`). CycleCore 234, CycleStore 131 and CycleFeatures 204 tests pass on the Mac and on the iPhone 17 simulator, and the app's 88 tests pass on the simulator. Part 2 done (Kiro, 23 November): 7.5 (the Viewer's grant key check in `GrantKeyCheck.swift`) and 7.3 (`SyncClient.swift`, request signing and identity keys in `SharingIdentity.swift`, migration v5 for `settings.stop_all_pending_since`, and `Config/Debug.xcconfig` and `Config/Release.xcconfig`, which set `SharingServiceBaseURL` from each stack's `ApiUrl` output). CycleStore 167 and CycleFeatures 204 tests pass on the Mac and on the iPhone 17 simulator, and the app's 90 tests pass on the simulator. A one-off check on the simulator against `SharingDev`, deleted afterwards, took two phones through invite, redeem, approve, the grant key check, upload, fetch, removal and both account deletes. The app doesn't make a `SyncClient` yet: wiring is task 10.1 (step 21) |
| 20 | Invite links: Associated Domains, `.onOpenURL`, the AASA file and the landing page | Claude | 8, 19 | 2 to 3 | 2026-11-24 | Service side done locally (Kiro, 22 November): the landing page at `/i` and the universal-links file, with tests through the handler. Deployed to `SharingDev` (Kiro, 22 November). Phone side done (Kiro, 23 November), as task 7.9: the Associated Domains entitlement `applinks:` with each build's `SHARING_SERVICE_HOST` (`?mode=developer` in Debug only), `InviteLink` in `CycleStore` to make and strictly read `https://<host>/i#<inviteId>.<token>`, and `.onOpenURL` in `AppRootView`, which keeps a valid link as `AppComposition.pendingInviteLink` for step 21. The service didn't change, so `SharingDev` wasn't deployed again. Simulator only: the Debug and Release simulator builds embed the entitlement with Xcode's ad hoc signing, and the team and signing settings are unchanged. With no provisioning update, nothing was signed for a device, so Apple's pending agreement didn't block anything here. In the simulator, `simctl openurl` with an invite link opened the Debug app, not Safari. CycleStore 174 and CycleFeatures 207 tests pass on the Mac and on the iPhone 17 simulator, and the app's 90 tests pass on the simulator |
| 21 | Wire sharing into the app (task 10.1, sharing parts) | Claude | 19 | 2 to 3 | 2026-11-25 | Done (Kiro, 23 November). `SharingSession` gives each open session the `ViewerStore`, `SyncClient` and `ViewerSyncEngine`, and in tracker mode the `Outbox` and `ShareUploadCoordinator`, as BackgroundShareSync.swift's recipe says. `CycleTrackerApp` registers the background task, and each session sets its participants. The `DeleteExecutor`'s server step is `SharingAccountDeleter`, which needs no database. At app open the app sends any pending stop all sharing, then polls each open invite once, with the "poll at app open can drop a correct code" decision built in. An opened invite link is stored with `InviteSecrets.addRecipientInvite` and becomes `AppComposition.recipientInvite`. On a phone with nothing else on it the app runs in viewer-only mode with no `LogStore`, and saves `.viewerOnly` only when a poll adds the first connection. Until steps 22 and 23, an opened link shows a placeholder with "Remove this invite", which on such a phone returns to the new-install start screen, so a TestFlight build made from main has no dead end. `NetworkAllowListTests` names SharingDev's and SharingProd's API hosts, and checks that only `SyncClient` makes requests, that no source has a web address in its code, and that no analytics or advertising SDK is linked. CycleCore 234, CycleStore 182 and CycleFeatures 219 tests pass on the Mac and on the iPhone 17 simulator, and the app's 94 tests pass on the simulator. Task 10.1 isn't ticked. Left of it: the recipient's screens that an invite link opens, the recipient's waiting screens that read the poll results, and Settings with delete everything in viewer-only mode, all task 8.9 (step 23); and the owner's approval card, task 8.8 (step 22). Each plugs into the seams this step left: `TrackerModels.sharing`, `ViewerOnlyModels` and `AppComposition.recipientInvite` |
| 22 | Circle, Add a person, Preview, Invite and the approval card (task 8.8) | Claude | 21 | 8 to 12 | 2026-11-30 | Done (Kiro, 23 November); task 8.8 is ticked. The Circle tab, Add a person, Preview, Invite, person detail, the approval card and "Couldn't confirm this person" replace `CirclePlaceholderView` and `Copy.circleNotInThisBuild`, all on one `CircleViewModel`. `LogStore` has the Circle writes (`addCircleMember`, `setCircleCategories`, `setCircleMemberState`, `removeCircleMember`), so `ShareUploadCoordinator` picks up a person or category change from `observe()`. Migration v7 adds `circle_member.grant_bind_mac`: a grant id is made once per bind and stored before the first approve, so every retry sends it ("A retried approve must reuse its grant id", ticked). The owner's poll no longer rejects a bind that fails the check; it reports `.bindFailedCheck(bindMac:)` and the owner rejects. Stop all sharing without identity keys stores and sends nothing. `InviteSecretEvent.removedByOwner` deletes the secrets of a removed person's invite. The tasks.md note now has design.md's full "Not designed yet" list (ticked). Person detail and the confirmations follow the existing screens; their new wording is listed under "Draft copy needs a review". design.md's `circle_member` row, "Invite secrets" and "Repeated writes" say what changed. CycleCore 234, CycleStore 188 and CycleFeatures 242 tests pass on the Mac and on the iPhone 17 simulator, the app's 98 tests pass on the simulator, and the Release simulator build succeeds. Simulator only, with no signing changes |
| 23 | Viewer-only mode and "Shared with me" (task 8.9) | Claude | 21 | 6 to 10 | 2026-12-01 | Done (Kiro, 23 November); tasks 8.9 and 10.1 are ticked. The recipient's screens (code entry, the display name, waiting with the check code, "Couldn't connect yet" and "This invite can't be used") replace `RecipientInvitePlaceholderView`, with "Remove this invite" on each; they show over the tabs in tracker mode and take the screen in viewer-only mode. `RecipientInviteViewModel` stores the code and name with the invite, redeems with `SyncClient.redeem`, and waits through `SharingSession.watch`, so the first connection reaches the composition, which saves the app mode. "Shared with me" replaces `ViewerOnlyPlaceholderView`, on `SharedWithMeViewModel`, with the checking state, the offline banner, the empty card, Settings and "Start tracking"; the Viewer card from step 22 now draws both. Viewer-only Settings (theme, app lock, privacy summary, delete everything) uses the new `SettingsRecordStore` on the `settings` row, with no `LogStore`, and `AppComposition.deleteEverything()` now works in viewer-only mode. Both step-23 checklist items are ticked: the display name stops at 40 characters or 1,020 bytes and is trimmed, and design.md defines "a phone with nothing else on it". Two bugs found and fixed: `updateSettings` replaced the whole `settings` row and so cleared a pending stop all sharing; and on a phone where the app had never asked iOS about notifications, a link opened during onboarding never reached viewer-only mode, because stopping onboarding's reminders waited for an iOS answer that didn't come (now cancelled). New checklist items: tracker-mode delete everything has the same wait, and a tracker who accepts an invite has nowhere to see "Shared with me". CycleCore 234, CycleStore 190 and CycleFeatures 260 tests pass on the Mac and on the iPhone 17 simulator, the app's 102 tests pass on the simulator, and the Release simulator build succeeds. On new simulators, an invite link opened with `simctl openurl` on the app's first launch shows "Enter the code". Simulator only, with no signing changes |
| 23b | "Shared with me" in tracker mode: a row in Circle (task 8.15) | Claude | 23 | 2 to 4 | 2026-12-01 | Done (Kiro, 24 November); task 8.15 is added and ticked. Added 24 November, after Diya's decision in docs/end-of-cycle-checks.md, "A tracker who joins someone's Circle can't see what's shared", which is now ticked with what was done. The Circle has a "Shared with me" section at the bottom, below "Stop all sharing", only while the phone has a connection. Its one row names who shares ("Alex and Jo share with you"; "Someone shares with you" before a connection's first copy arrives) and is read from the stored connections through the new `CircleSharing.sharedWithMeOwners()`, so opening the Circle fetches nothing. The row pushes the same `SharedWithMeView` as viewer-only mode, with a back link to Circle and without the Settings button and the "Start tracking" footer (`SharedWithMePlacement.circle`), on a view model from `TrackerModels.makeSharedWithMe()` that runs only while the screen is open and the app is active. A tracker who accepts an invite and a Viewer who chooses "Start tracking" both find their connections there. design.md's navigation map, "Circle", "Shared with me", "Viewer-only mode" and the revocation triggers say so. Six draft strings and a `{names}` placeholder are listed in "Draft copy needs a review". New tests: three `CircleViewModelTests` with the fake `CircleSharing`; three `SharingWiringTests` flows (Start tracking keeps the connection and Circle shows it; a tracker accepts an invite; no Sharing Service, no row); and render tests for Circle with and without the row and for the pushed screen in each card state. `CircleRenderTests` now writes PNGs to `/tmp/cycletracker-renders` when that folder exists (prefix `circle-`), like the other render tests, instead of reading an environment variable. CycleCore 234 and CycleFeatures 270 tests pass on the Mac and on the iPhone 17 simulator, CycleStore 191 (one skipped: the `SharingDev` test) on the Mac, the app's 104 tests pass on the simulator, and the Release simulator build succeeds. Simulator only, with no signing changes. |
| 24 | Two-account integration test against dev | Claude | 18, 21 | 3 to 5 | 2026-12-01 | Done (Kiro and Claude, 23 November); task 10.2 is ticked. `Packages/CycleStore/Tests/CycleStoreTests/SharingDevIntegrationTests.swift` runs two `SyncClient`s, each with its own database, Keychain, `ViewerStore` and keys, against `SHARING_DEV_URL`. It invites, redeems and approves twice, checking that both phones show the same check code and that the owner opens the sealed name. It uploads a snapshot that shares bleed days and a note, fetches it, and fetches again with the ETag for a `304`. It removes the first person and expects the empty result, which clears that card and its grant key, while the second grant still reads. It stops all sharing and expects the empty result on the second grant, then deletes both accounts. A teardown block deletes both accounts again whether the test passed, failed or threw, and reports a delete that fails. The test is skipped unless `SHARING_DEV_URL` is set (checked: skipped in the routine `swift test` runs), and fails at once for `SharingProd`'s host. Kiro's safety check refused the run command because it sends requests to `SharingDev`, so Claude ran it (23 November): `SHARING_DEV_URL=https://r6kujnythd.execute-api.us-east-1.amazonaws.com DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path Packages/CycleStore --filter SharingDevIntegrationTests` passed twice, in 5.7 and 4.2 seconds, and both runs deleted their accounts. Afterwards the function's log group on `SharingDev` showed no `AccessDeniedException` or other error (the table permissions item in docs/end-of-cycle-checks.md). The other bullets of design.md "Integration tests" and their tests: **fixture replay and the Viewer's `403`**: `Services/sharing/test/fixture-replay.test.ts` (the `invite.json`, `grant-ledger.json` and `delete-saga.json` blocks, and "replays every service scenario in every fixture file…") and `test/grants.test.ts` "answers notOwner to the grant's Viewer and to anyone else, and keeps the copy"; not rerun, since no service code changed. **Offline Viewer revocation**: `SharedWithMeViewModelTests.testOfflineShowsTheLastDataAndReconnectingChecksAgain` and `testWithNoPathTheCachedDataShowsAndNothingIsFetched`, with `ViewerStoreTests.testSyncEmptyClearsTheSnapshotAndDeletesTheGrantKey`. **Background revocation (best effort)**: `BackgroundShareSyncTests.testDoesNothingWhileProtectedDataIsUnavailable` (once unlocked, the run fetches and applies an empty result), `testReportsFailureWhenAFetchFails` and `testWithNoParticipantsThereIsNothingToDo`, and `SharingWiringTests.testTheBackgroundRunIsScheduledAndDeleteEverythingStopsSharing`. **Delete**: in airplane mode, `DeleteExecutorTests.testOfflineWaitsWithSharingNotEndedUntilARetryTrigger` (no data and sharing not ended until the network is back); with a server failure, `testTheIdentityKeyStaysUntilTheServerConfirmsAndRetriesBackOff`; with a local cleanup failure, `testAFailedFileCleanupIsRetried`, and on relaunch `testRelaunchResumesFromTheIntentAfterAKill`; kills at each step, `testRelaunchResumesFromTheIntentAfterAKill`, `testRelaunchAfterTheServerConfirmedOnlyFinishes` and `DeleteSagaFixtureTests.testEveryClientScenario` (including "delete-crash-during-local-cleanup"); in viewer-only mode, `ViewerOnlyFlowTests.testDeleteEverythingInViewerOnlyMode`. **Network allow-list**: the app's `NetworkAllowListTests.testTheOnlyHostIsTheSharingServicesAPIHost`, `testOnlySyncClientMakesRequestsAndNoSourceHasAWebAddress` and `testNoAnalyticsOrAdvertisingSDKIsLinked`. **Viewer-only fresh install**: `SharingWiringTests.testAFreshInstallOpenedFromALinkStartsInViewerOnlyModeWithoutSavingIt` (viewer-only phase, no `LogStore` made) and `ViewerOnlyFlowTests.testAFreshInstallRedeemsWaitsAndConnects`. **Airplane mode**: no test covered it, so this step adds `SharingWiringTests.testInAirplaneModeLoggingTheCalendarInsightsAndPredictionsAllWork`. With no network path and every request failing, a tracker who shares with someone logs today's bleed from Today. The store has it; the cycle restarts and the prediction moves about four weeks ahead; the calendar marks today and the predicted days next month; insights appear with the third full cycle; and the upload waits in the outbox, with no `PUT` sent. Also done: the checklist item "Delete everything in tracker mode waits for iOS's notification list". `ReminderScheduler.removeAllReminders()` cancels any running pass, then removes every pending request with `removeAllPendingNotificationRequests`, without listing them; tests use a notification center that never answers. Task 10.2 now matches design.md, and step 26 no longer names it. CycleCore 234, CycleStore 191 (one skipped: the `SharingDev` test) and CycleFeatures 264 tests pass on the Mac and on the iPhone 17 simulator, the app's 102 tests pass on the simulator, and the Release simulator build succeeds. Simulator only, with no signing changes. |
| 25 | Deploy `SharingProd` and point Release builds at it | Claude | 24 | 0.5 to 1 | 2026-12-01 | `SharingProd` first deployed by Ian (Kiro, 22 November), ahead of plan, to close task 7.1, and its smoke test passed. Release builds point at it (Kiro, 23 November, with task 7.3): `Config/Release.xcconfig` sets `SHARING_SERVICE_HOST` to the host of `SharingProd`'s `ApiUrl` output, read with `aws cloudformation describe-stacks --profile cycle`, and a Release build for the simulator carries `https://eyivd469d0.execute-api.us-east-1.amazonaws.com` as `SharingServiceBaseURL`. Done (Claude, 23 November): no service code changed after that deploy (`git log d90bd59..HEAD -- Services/` is empty), so it wasn't deployed again. The smoke test against `SharingProd` (`npx tsx scripts/smoke.ts` with its `ApiUrl`) passed all 24 checks, and its cleanup deleted the three throwaway accounts. |
| 25b | Fixes before the two-phone test: the Viewer card's day count, "28 to 28 days", the lock shield over sheets, and a doc comment | Claude | 23b | 2 to 4 | 2026-12-01 | Done (Kiro, 24 November). Added 24 November; the four items in docs/end-of-cycle-checks.md say what was decided, and each is now ticked with what was done. **The Viewer card:** `SharedCycle.nextBleed(on:)` in CycleCore counts days only while the whole predicted range is ahead, so the card says "Next {bleed} in 5–8 days", "in 1 day" for a count of one, and "Next {bleed} expected any day now" from the range's first day to its last, then nothing. **"28 to 28 days":** Insights says "Your cycles ran 28 days." and Today's "Later than usual" says "Your recent cycles ran 28 days; today is day 35." when the lengths are equal. **The lock shield:** `SceneShield`, carried by `AppLockGate` in every phase, shows the shield in a window above the app's window while the scene is not active, so sheets, nested sheets, full-screen covers and the share sheet are covered. When the lock shuts it dismisses whatever is presented and covers it until it is gone. Whether the system keyboard stays above the shield wasn't tested. **The doc comment:** `ReminderRequest.dateComponents` now says how `ReminderScheduler.triggerComponents(for:)` handles zones. Four draft strings are listed in "Draft copy needs a review", and design.md's "Shared with me" and `AppLock` bullets say what changed. New tests: `NextBleedCountdownTests` and an Insights test in CycleCore; `ViewerCardLineTests`, `TodayTextTests`, an Insights range-card test and `SceneShieldTests` in the app. Both shield tests failed with the shield turned off. Two CycleFeatures assertions now expect "28 days". CycleCore 240 and CycleFeatures 270 tests pass on the Mac and on the iPhone 17 simulator, the app's 117 tests pass on the simulator, and the Release simulator build succeeds. CycleStore didn't change and wasn't rerun. Simulator only, with no signing changes. |
| 25c | Fixes from manual testing: the word picker, Today's fit and bleed chip, undo from the log button, "No" for sexual activity, "More reasons" always shown, approval on the invite screen, Close on a second invite, reconnecting, name and pronoun limits | Claude | 25b | 3 to 5 | 2026-12-01 | Done (Kiro, 24 November). Added 24 November from Diya's manual testing; the ten items under "Found in manual testing" in docs/end-of-cycle-checks.md say what was decided, and each is now ticked with what was done and its tests. **The word picker:** one action for a tap on a choice and one for typing, in Settings and onboarding, so a late write from the closing own-word field can't move the choice back. **Today's fit:** a new render test scrolls every Today state to its end and finds "Fill in today" clear of the tab bar, so the layout is unchanged. **The bleed chip:** "Last {bleed} {dates}", during a bleed too. **The log button:** "✓ Logged today" with "Tap again to remove" stays tappable. A tap removes today's bleed day as the daily entry's switch does, with "{Bleed} removed for today" and Undo, which puts back the flow level; it has a VoiceOver hint. **"No" for sexual activity:** stored as `{"happened":false,"tags":[]}`, with a yes unchanged, so no migration. The export carries a No ("no" in CSV, `"happened": false` in JSON) and reads it back. The share projection leaves it out, as if nothing were logged, because a Viewer's copy can only say it happened, so the Viewer card never shows a No. The Calendar marks the day as an other entry. **"More reasons":** "Hide this message" and the hidden state are gone; the stored hidden range stays, unread. **The invite screen:** while open and active it polls every 5 seconds and follows the store, and shows the Circle's approval card once the invite is redeemed. Polls don't overlap. **Close on a second invite:** `ViewerOnlySession` is observable and the viewer-only root reads it. **Reconnecting:** a path that comes back cancels the fetch in flight and checks at once. **Name and pronouns:** at most 40 characters each, trimmed when stored. design.md and tasks.md's "Open design items" are updated; the new and changed strings are in "Draft copy needs a review". Run on the Mac with `swift test`: CycleCore 243, CycleStore 192 (one skipped: the `SharingDev` test) and CycleFeatures 281 pass. On the iPhone 17 simulator with `xcodebuild test`: CycleCore 243 pass. CycleFeatures' first simulator run had one existing test, `CircleViewModelTests.testAnApproveThatGetsTheGenericErrorEndsTheInviteAndANewOneCanBeMade`, killed by the runner; the rerun passed all 281, and `CircleViewModelTests` repeated ten times passed every time. The app's 120 tests pass, and the Release simulator build succeeds. Simulator only, with no signing changes and nothing sent to `SharingDev` or `SharingProd`. |
| 25d | Centre "More reasons" on Today's later-than-usual state | Claude | 25c | 0.5 | 2026-12-01 | Done (Kiro, 24 November). Added 24 November from Diya's retest of step 25c; the item "More reasons" sits on the left in docs/end-of-cycle-checks.md is ticked with what was done. In TodayView.swift's `.later` case, the `OutlineButton` sits in a full-width frame that centres it, with its label, style, size and action unchanged. The `.fixedSize(horizontal: true, vertical: false)` it had is gone, because it stopped the label from wrapping: at the largest text size the label nearly fills the iPhone 17's column, and on a 375 pt screen it would have run past the side padding. design.md's Today states table says where the button sits. New test: `TodayRenderTests.testMoreReasonsIsCentredOnTheScreenAtEveryTextSize` checks the button is centred within 1 pt, inside the side padding and at least 48 pt high, at five text sizes from the default to the largest on the simulator's screen and at three in a 375 pt column, where the label wraps at the largest size. It failed at every size before the fix. The app's 121 tests pass on the iPhone 17 simulator, and the Release simulator build succeeds. The packages didn't change and weren't rerun. Simulator only, with no signing changes and nothing sent to `SharingDev` or `SharingProd`. |
| 25e | New trackers and choosing several options: Symptoms, Digestion and stool, Physical activity and an opt-in Pregnancy test; more choices for mood, discharge and sexual activity | Claude | 25d | 4 to 6 | 2026-11-27 | Done (Kiro, finished by Claude, 25 November). Kiro reached its monthly usage limit partway through, with the spec, all the package code, the screens and the package tests done. Diya chose to have Claude finish the step. Claude fixed two daily entry render tests that still expected the old sample tag "solo", and added `DailyEntryRenderTests.testTheNewChoicesAreSelectableAndFitAtTheDefaultAndLargestTextSize`. It checks every new choice at the default and the largest text size: a button, selected exactly when chosen, at least 44 pt tall and inside the side padding. An independent review of the whole change by a second agent found nothing serious, and Claude fixed what it raised: the four new tracker names (and "digestion") are reserved words, so none can be chosen as the word for a bleed (Req 1.11); the copy lint also catches "testing" and "tested"; and typing a built-in sexual activity choice's name as a tag picks the choice instead of making a duplicate tag. Decided by Diya on 25 November: Symptoms (on by default), Digestion and stool, Physical activity and Pregnancy test (off by default) are new; mood, discharge and sexual activity get more choices; sex drive stays one level; no share category is added, so the Sharing Service and the fixtures are unchanged. The pregnancy test is never shared, and Req 7.5 is rewritten to allow it. The shared copy is schema 2, and a schema 1 copy still opens. Task 8.16 is ticked. Three items for Diya's retest are in docs/end-of-cycle-checks.md: sexual activity's choices showing before "Yes", "Orgasm" with "No orgasm", and the borrowed colours. Tests: CycleCore 257, CycleTheme 14, CycleStore 194 (one skip, the live SharingDev test) and CycleFeatures 287 pass, as do the app's 122 on the iPhone 17 simulator, and the Release simulator build succeeds. Simulator only, with no signing changes and nothing sent to `SharingDev` or `SharingProd`. On the branch `steps-25e-25f`. A simulator that has run this branch can't open its store with a build from main, so reset it before switching back. |
| 25f | "Expected soon" reminders for someone viewing another person's shared prediction | Claude | 25e | 3 to 4 | 2026-11-29 | Done (Claude, 25 November). Kiro had reached its monthly usage limit, so Diya chose to have Claude build it directly; an independent review by a second agent found seven problems in paths the first tests did not exercise, and all are fixed and tested. A Viewer who sees an owner's cycle phase and prediction can turn on an "expected soon" reminder about that owner from the owner's card on "Shared with me", in both modes: a switch, days before (1 to 5), the time and their own text. It is planned on the Viewer's phone from the newest copy held (`planViewerReminder`), once, never late, and never from bleed days alone. `viewer_reminder` (migration v9 then, v10 since the 26 November merge) holds the choices; the store forgets them when a sync shows the category gone or the Viewer removed, so sharing it again shows the reminder off. `ViewerReminderScheduler` runs in `SharingSession`: it follows the store's updates, syncs connections with a reminder on when it starts and when the app becomes active, is awaited by the background refresh task, and uses `viewer-reminder.` identifiers that the owner's `reminder.` passes never touch (the owner's pass used to remove every `reminder.*` request). The default text avoids the owner's name and word and the Viewer's own word; turning one on is what asks iOS for permission; tapping it opens "Shared with me"; delete everything removes them in both modes. The owner sees "People who see your prediction can set a reminder for it." under the category switches. The DEBUG launch argument `-ViewerReminderInSeconds <n>` makes a reminder fire n seconds after it is planned. Req 10.7 to 10.11, design.md "Viewer reminders" and task 8.17 are added; two out-of-scope items record mood alerts and the accepted gap (a reminder already scheduled can fire once after a revocation the phone hasn't synced). One deviation from the prompt: an owner with no name gives "Reminder" and "Remind me before the next {bleed}" rather than the card's "Someone who shares with you", which reads badly in those sentences. Tests: CycleCore 265, CycleTheme 14, CycleStore 200 (one skip, the live SharingDev test) and CycleFeatures 300 pass, as do the app's 125, and the Release simulator build succeeds. Simulator only, nothing sent to `SharingDev` or `SharingProd`. On the branch `steps-25e-25f`. |
| 25g | Fixes from Diya's retest of steps 25e and 25f | Claude | 25f | 1 | 2026-11-29 | Done (Claude, 25 November). Four fixes, listed in docs/end-of-cycle-checks.md under "Found in manual testing (Diya, 25 November)": the bleed-day switch is grey when off; the singular or plural of a reserved word is refused, and "pregnancy" is reserved; tapping a Viewer reminder no longer stops the app (the tap handler now finishes on the main thread); and the DEBUG test setting for Viewer reminders is remembered across launches. Tests: CycleCore 266 and CycleFeatures 300 pass, as do the app's 127, and the Release simulator build succeeds. On the branch `steps-25e-25f`. Open: whether the pregnancy test can be shared, which is Diya's decision. |
| 25h | Fixes from Diya's retest of the merged build | Claude | 25g | 0.5 | 2026-11-29 | Done (Claude, 26 November). Settings switches between light and dark at once after leaving a costume (it stayed dark until reopened). The invite screen polls every 2 seconds while open, not 5: in both of Diya's tests the phones' logs showed the redeem landing just after a poll, so the approval card was still a few seconds off when she tapped Done, and the Circle, which polls on opening, showed it. The Welcome screen says "CycleTracker" until the real name is chosen. Tests: CycleCore 267, CycleFeatures 310 and the app's 161 pass; the new invite-screen test fails with the old 5-second interval (the card took 4.7 seconds). |
| 26 | Two-simulator test and demo rehearsal (design.md "Manual checks"), then a real-phone follow-up | Diya, with Claude; Ian for the real-phone follow-up | 22, 23, 25, 25g; the follow-up also needs, from 7, Associated Domains for the app id | 1 to 2 | 2026-12-02 | Not started. **What's left, 26 November:** the testing guide already covered six of the eight checks below on the Debug build against `SharingDev` (guide B1 to B10, D1, D3 to D6, F1 to F3, G1 and G2). Diya then checked removing a person and Stop all sharing on the Debug build the same day; both are now in the guide as group M, for Ian to check too. Left for step 26: (1) one pass of the whole flow on the Release build against `SharingProd`, which the app has never written to, including removing the person; (2) the demo rehearsal. **Changed 24 November (Diya):** the full test runs on two simulators on Diya's Mac, both running the Release build against `SharingProd`, any time before 2 December. Claude builds and installs that build, since the Debug build uses `SharingDev`. A real-phone follow-up on Ian's iPhone comes when it's ready, for what a simulator can't show (see the checklist below). **Release builds on a simulator (checked by Claude, 24 November):** a Release build for the simulator carries the production invite-link entitlement, Apple's CDN serves `SharingProd`'s apple-app-site-association file, and a production invite link opened with `xcrun simctl openurl` showed "Enter the code". iOS fetches that file about a minute after an install; a link opened sooner goes to Safari, so wait and open it again. Nothing was written to `SharingProd` by that check. Clean up after the test with Delete everything on both sides. |
| 27 | Upload the sharing build to TestFlight and update the test notes | Diya | 26 | 0.5 to 1 | 2026-12-02 | Not started |
| 28 | Record the demo video (under 3 minutes, on a device) | Diya and Ian | 26, and from 7 Apple's agreement and Associated Domains for the app id, to install on the phone | 2 to 3 | 2026-12-02 | Not started |
| 29 | Freeze: tag the deployed version, write the runbook, check the repo for anything that shouldn't go public | Claude | 27 | 0.5 to 1 | 2026-12-03 | Not started |
| 30 | Make the repo public, add the licence, finish the Kiro write-up, submit before 2:00pm PT | Diya | 29 | 2 to 3 | 2026-12-04 | Not started |

## Phase 1: accounts, tools and the walking skeleton (steps 1 to 9)

Phase 1 ends at the gate on Thursday 19 November: a deployed `SharingDev` stack that answers signed requests, and that the simulator can reach.

**Tools on this Mac (step 2, Claude).** Homebrew on this Mac belongs to another macOS account, so everything installs into Diya's home folder without admin rights. Diya approves each install.

- AWS CLI: done on 18 November. Version 2.41.0, from AWS's signed per-user installer, in `~/aws-cli` and linked into `~/.local/bin`.
- Node.js 24: done on 18 November. Version 24.22.3, through nvm v0.40.8 in `~/.nvm`.
- JDK 21: done on 18 November. Eclipse Temurin 21.0.13.1, checksum verified, in Diya's home folder, used only by the DynamoDB Local runner.

The JDK is only for DynamoDB Local. Its jar is downloaded into `Services/sharing/.dynamodb-local/`, which is gitignored. iOS 27.0 and 27.1 simulators are already installed.

**AWS access (step 3, Diya).**

About 15 minutes. You already sign in through the organization's access portal as SandboxAdmin, so there is nothing to set up in IAM Identity Center. The error you saw in the Identity Center console is expected: the organization runs Identity Center from its management account and blocks it in member accounts.

1. In the access portal, find this account and the SandboxAdmin role, then open **Access keys**. Copy the **SSO start URL** and **SSO Region** from the box marked "AWS IAM Identity Center credentials (Recommended)". Leave the keys themselves alone. They expire within hours, whereas the profile below can be renewed with one command.
2. Once step 2 has installed the AWS CLI, run `! aws configure sso` in this Claude Code session. Without the `!`, it also works in any terminal. Answer the prompts as follows:
   - SSO session name: `cycle`.
   - SSO start URL and SSO region: the two values from the portal. The SSO region is where the organization runs Identity Center, which may not be `us-east-1`.
   - Registration scopes: press Return to keep the default.
   - The browser opens: sign in and choose **Allow**. Pick this account and SandboxAdmin.
   - Default client Region: `us-east-1`.
   - Output format: `json`.
   - Profile name: `cycle`.
3. Check it with `! aws sts get-caller-identity --profile cycle`. The `Arn` it prints should contain `AWSReservedSSO_SandboxAdmin`.
4. Confirmed on 18 November: nothing in this account is ever wiped, so the service can stay up through judging, until about 3 February 2027.
5. When the session expires, run `! aws sso login --profile cycle`.

**Bootstrap done on 18 November.** `cdk bootstrap` (CDK CLI 2.1147.0) created the CDK toolkit stack in `us-east-1`: an S3 bucket, an ECR repository, five IAM roles and an SSM parameter. So SandboxAdmin can create IAM roles there, and the gate in step 6 needs only the first deploy.

Claude only ever uses `AWS_PROFILE=cycle` and never handles keys.

**Repo layout (step 4, Claude).**

```
Services/sharing/
  package.json  tsconfig.json  vitest.config.mts  .nvmrc  .npmrc  cdk.json
  src/handler.ts        one Lambda: routing, errors, responses
  src/auth.ts           signed-request check, account id from the key
  src/http.ts           error codes, responses, base64url, ids, body fields, sizes
  src/schema.ts         the table's keys and indexes, shared with the stack and tests
  src/routes/           invites.ts  grants.ts (step 13)  accounts.ts  public.ts  context.ts
  src/store.ts          every DynamoDB read and write
  infra/app.ts          SharingDev and SharingProd
  infra/sharing-stack.ts
  test/                 fixture replay, unit tests, CDK assertions
  scripts/              ddb-local.sh  smoke.ts
```

**The stack (step 4, Claude).** One CDK stack, deployed twice with a `stage` prop:

- **The table:** a DynamoDB table billed on demand, with string keys `PK` and `SK`.
  - Two secondary indexes: `GSI1` (`byOwner`) and `GSI2` (`byViewer`).
  - TTL on a `ttl` attribute.
  - `RemovalPolicy.RETAIN`, and point-in-time recovery off.
- **The function:** a `NodejsFunction` on `nodejs24.x` and `arm64`, with 256 MB, a 10-second timeout and `TABLE_NAME` in its environment. Nothing else goes in the environment.
- **The API:** an `HttpApi` whose `$default` route and `$default` stage both point at the function. The stage throttles at 50 requests a second with a burst of 100.

**The gate (steps 5 and 6, Claude).** The gate has passed when all four of these hold:

- `invite-happy-path` passes against DynamoDB Local;
- `npx cdk bootstrap` and `npx cdk deploy SharingDev` succeed;
- `scripts/smoke.ts` against `SharingDev`: a signed `POST /invites` gets `204`, and an unsigned one gets `401`. The script signs exactly as `SyncClient` will. A signed call from the simulator itself waits for `SyncClient` (task 7.3);
- `/health` opens in the simulator's Safari.

Status on 19 November: all four hold. Kiro deployed `SharingDev` and ran the smoke checks, Claude ran them again, and Diya opened `/health` in the simulator. The gate is passed.

If it isn't green by the end of Thursday, the scope cuts in the last section start early.

**Apple setup, so the first TestFlight build can go in early (steps 7 to 9).**

- **Diya:**
  - choose the bundle id. It is the app's permanent ID across Apple, written in reverse-DNS form. You choose it; nothing generates it. Users never see it. It must be unique among all apps, and it can't change after the first upload, but it doesn't have to match the app name. confirmed on 18 November: `co.larkwin.cycletracker`;
  - register it at developer.apple.com/account. Go to **Certificates, IDs & Profiles**, then **Identifiers**, then **+**, then **App IDs** and **App**. Description `CycleTracker`. Bundle ID **Explicit**, the id above. Tick **Associated Domains**, which invite links need. Then **Continue** and **Register**;
  - in Xcode, add your Apple ID under **Settings**, then **Accounts**. Claude sets the team and the bundle id in the project;
  - in App Store Connect (appstoreconnect.apple.com), go to **Apps**, then **+**, then **New App**. Choose iOS and the name `CycleTracker` (if it's taken, `CycleTracker by Larkwin`; you can rename it before release). Then English (U.S.), the bundle id from the list, SKU `cycletracker-001`, and Full Access.
- **Claude:**
  - change the four `PRODUCT_BUNDLE_IDENTIFIER` entries in the project;
  - set the development team;
  - add a `/privacy` page to the service, written from the in-app privacy summary, for TestFlight's privacy policy field.
- **Diya:**
  - archive (Product, then Archive, for Any iOS Device) and upload from the Organizer;
  - answer the export-compliance questions (the app uses standard encryption through CryptoKit);
  - fill in Test Information;
  - create an external group;
  - submit for Beta App Review.

Only the first build gets the full review, so later builds with sharing should go through faster.

## Phase 2: the contract and the service (steps 10 to 18)

Phase 2 ends on Tuesday 24 November, with every fixture scenario marked `service` passing against DynamoDB Local, and the smoke test passing on `SharingDev`.

**The contract (step 10, Claude; step 11, Diya and Ian review it).** Claude updates the API table and data model in `design.md`, and tasks 7.1 to 7.3 in Kiro, from "Contract decisions" above. Every call is signed with three headers, `X-Key`, `X-Time` and `X-Sig`, over `METHOD\nPATH\nX-Time\nhex(SHA-256(body))`. A call is refused if its time is more than 5 minutes off. The account id is `base64url(SHA-256(signingPub))`, so the Lambda checks a signature without looking anything up.

| Call | Who | Answers |
| --- | --- | --- |
| `POST /accounts` | anyone | `204`, idempotent |
| `POST /invites` | owner | `204` |
| `GET /invites/{id}` | owner or recipient | `200` with that party's view (the recipient gets the grant id, wrapped key and `grantKeyMac` once the invite is active); otherwise the generic invite error |
| `POST /invites/{id}/redeem` | recipient | `204`, or the generic invite error: a `404` that is the same for expired, used and unknown invites |
| `POST /invites/{id}/reject`, `POST /invites/{id}/approve`, `DELETE /invites/{id}` | owner | `204`, or the generic invite error; approve also `413` for `tooLarge` |
| `PUT /grants/{id}/snapshot` | owner | `204` stored; `409` with `{"current": n}` for `staleSeq`; `403` for `notOwner`; `410` for `grantGone`; `413` for `tooLarge` |
| `GET /grants/{id}/snapshot` | Viewer | `200` with the blob and an ETag; `304`; **`204` with no body and no ETag in every empty case** |
| `DELETE /grants/{id}`, `DELETE /grants` | owner | `204` |
| `DELETE /account` | anyone | `204`, including a retry after the purge |
| `GET /privacy`, `GET /i`, `GET /.well-known/apple-app-site-association`, `GET /health` | public | Plain responses |

**The table (Claude).** It is a single table:

| Item | PK | SK | What it holds | Indexes |
| --- | --- | --- | --- | --- |
| Account | `ACCOUNT#<id>` | `META` | signing and agreement keys, `status`, `generation` | — |
| Invite | `INVITE#<id>` | `META` | `ownerId`, `redeemHash`, `state`, `failedBinds`, `expiresAt`, the recipient's id and key, `bindMac`, `sealedName`, `grantId`, `ttl` | `GSI1PK = OWNER#<ownerId>` |
| Grant | `GRANT#<id>` | `META` | `ownerId`, `viewerId`, `wrappedKey`, `grantKeyMac`, `revoked`, `generation`, `seq`, `etag` | `GSI1PK = OWNER#<ownerId>`, `GSI2PK = VIEWER#<viewerId>` |
| Copy | `GRANT#<id>` | `SNAPSHOT` | `blob`, `seq`, `updatedAt` | — |

**The writes that carry the rules (steps 12 to 14, Claude).** This is the summary from before the build. design.md "The writes that carry the rules" has the current rules, including remove, the copies stop all sharing deletes, and `DELETE /account`'s extra passes. Where the two differ, design.md wins.

- **Redeem:** `UpdateItem` on the invite, on condition that `state = pending AND expiresAt > :now AND redeemHash = :hash`, where `:hash` is `SHA-256` of the `redeemKey` sent. The first redeem wins.
- **Reject:** on condition that the caller is the owner, the invite is `bound` and it hasn't expired. The update adds one to `failedBinds`. The third rejection sets `dead`; otherwise the invite goes back to `pending`.
- **Approve:** one `TransactWriteItems` that:
  - moves the invite from `bound` to `active`, and sets its `ttl` to 30 days after approval;
  - puts the grant (`attribute_not_exists`) and its first copy;
  - runs a `ConditionCheck` that the owner's account is `active` and at the expected `generation`.
- **`PUT` a copy:** one transaction that updates the grant on condition that the caller is the owner, it isn't revoked, `seq < :seq` and the generation matches, then puts the copy. A `ConditionCheck` on the account goes in the same transaction. When the transaction is cancelled, its reasons map to `403`, `409` or `410`.
- **`GET` a copy:** a strongly consistent `Query` on `GRANT#<id>` (the grant and its copy together), plus a `GetItem` on the owner's account. Then the design's `canRead`.
- **Repeats:** an exact repeat of a create, redeem or approve that already succeeded answers `204` (answer 4 in "Contract decisions").
- **Stop all sharing:** add one to the account's `generation`, which kills every read at once. Then delete the copies through `byOwner`, retrying until done.
- **`DELETE /account`:**
  1. Set `status = deleting`, which kills reads at once.
  2. Delete the invites, grants and copies found through `byOwner` and `byViewer`, retrying unprocessed items.
  3. Delete the account.

  A retry that finds no account checks the signature against the key in the header, and answers `204`.

**Tests (step 15, Claude).**

- Validate the three fixture files with Ajv.
- Replay every scenario marked `service` against the handler with DynamoDB Local, including the `concurrent` steps with `Promise.all`, and the `failMidPurge` and `dropResponse` faults.
- Add the test that a Viewer's `PUT` returns `403`.

The clock and fault seams (`X-Test-Now` and `X-Test-Fault`) live only in the test harness. `createHandler` takes the clock and the store as arguments, so the tests pass in a clock that reads `X-Test-Now` and a store that injects faults, and the deployed code has no test-only path (decided 19 November, after steps 4 and 5).

**Operations (steps 16 to 18).** Claude puts all of this in the stack:

- **Alarms:** on 5xx responses and Lambda errors, sent to an SNS topic that emails the address from the inputs table.
- **Budget:** an AWS Budgets alert at $10 a month.
- **Throttling:** the stage throttling from Phase 1.
- **Logs:** retained for 7 days. No API access logs, so no IP addresses get logged.
- **The smoke test:** `scripts/smoke.ts` runs the happy path against the deployed URL.

Diya confirms the SNS subscription email.

## Phase 3: the iPhone app (steps 19 to 25)

Phase 3 ends on Tuesday 1 December, with sharing working end to end in the app against `SharingProd`. Claude does it all, in a second session that starts once the contract is drafted (step 10).

**`SyncClient` (step 19, task 7.3).** It goes in `Packages/CycleStore`, next to `SharingTransport.swift`, and covers:

- **Identity keys:** created on first share with `Curve25519.Signing` and `Curve25519.KeyAgreement`, and stored under the existing `SecretAccount.identitySigningKey` and `identityAgreementKey`.
- **Signing:** a request signer that adds `X-Key`, `X-Time` and `X-Sig`.
- **The existing protocols:** `SnapshotUploading`, `SnapshotFetching` and `AccountDeleting`, with the status mapping from the contract. Anything retryable throws.
- **The invite calls:**
  - create;
  - the owner's poll for a bound invite;
  - redeem;
  - the recipient's poll for approval, which then calls `ViewerStore.addConnection`;
  - approve, reject and decline.
- **Backoff:** exponential backoff on errors.

The base URL comes from an Info.plist key that each build configuration sets through an xcconfig: Debug points at `SharingDev`, and Release at `SharingProd`. The tests use a `URLProtocol` stub. **Decided (Claude, 22 November):** the two API hosts may be written in the xcconfigs, and at step 20 in the Associated Domains entitlement. They're public: the AASA file, the app itself and TestFlight's privacy link all carry them. The repo still holds no account id, alarm address or keys.

**Invite links (step 20).**

- The Associated Domains entitlement `applinks:<API host>`, with `?mode=developer` while developing.
- `.onOpenURL` in `AppRootView`, where the placeholder already is.
- The token is read from the URL fragment, so it never reaches a server.
- The Lambda serves the AASA file, with `<TeamID>.<bundle id>` and the path `/i` (exactly `/i`, so API paths such as `/invites/...` don't open the app), and a landing page at `/i` that tells people without the app to install it from TestFlight and tap the link again.
- The HTTP API's `$default` stage serves from the root of the host, which is where the AASA file has to be.

**Wiring (step 21, task 10.1's sharing parts).** The app composition passes `SyncClient` to the `Outbox`, `ViewerStore` and `DeleteExecutor`. A fresh install opened from an invite link starts in viewer-only mode. The network allow-list check now names the API host.

**Screens (steps 22 and 23, tasks 8.8 and 8.9).** These follow the Dusk handoff and the copy rules in `CopyCatalogue`.

- **Circle (8.8):**
  - the Circle list;
  - the approval card, with the chosen name and the four-digit check code;
  - Decline;
  - category switches, all off by default;
  - the preview before and after the invite;
  - removing a person;
  - "Stop all sharing" with a confirmation.
- **Viewer (8.9):**
  - code entry;
  - the display name and the check code;
  - waiting for approval;
  - the single-destination "Shared with me" screen;
  - the checking state and the empty card;
  - the offline banner;
  - "Start tracking".

These are the longest steps on Claude's side, 14 to 22 hours together.

**Integration test (step 24).** A Swift test with two `SyncClient`s, each holding its own keys, against `SharingDev`. It runs this sequence:

1. invite, redeem, approve;
2. upload, fetch;
3. remove, then expect the empty result;
4. stop all sharing;
5. delete the account.

It is skipped unless `SHARING_DEV_URL` is set, so routine `swift test` runs stay offline.

**Production (step 25, Claude).** `npx cdk deploy SharingProd` creates a separate table and API. Release builds point at it from here on. **Moved earlier (Claude, 22 November, so Ian can close task 7.1):** `SharingProd`'s first deploy and its smoke test happen now, before step 19, so task 7.1 can close. It holds no real data until the sharing build reaches TestFlight (step 27), so deploying it again later costs nothing. Step 25 keeps the rest: point Release builds at it, deploy it again if steps 19 to 24 changed the service, and run the smoke test against it again.

## Phase 4: test on two phones, ship and submit (steps 26 to 30)

Phase 4 runs from Wednesday 2 December to submission on Friday 4 December, and is mostly Diya and Ian's. It needs two iPhones, or two simulators, on the Release build.

**The two-simulator test (step 26, Diya with Claude).** Two simulators on one Mac, both running the Release build against `SharingProd`. Simulators share the Mac's network, so "offline" means turning off the Mac's Wi-Fi, and the link is moved from one simulator to the other with `xcrun simctl openurl`. All eight have now been checked on the Debug build against `SharingDev` (noted in brackets): six with the testing guide, and the remove and Stop all sharing checks by Diya on 26 November, now guide group M. Step 26 runs the main ones once more on the Release build against production. Tick each check off as it passes:

- [ ] The owner adds a person and shares the link; the link is opened on the other simulator, the code is typed in, and the recipient redeems both. (Guide B1 to B6, on dev.)
- [ ] The owner sees the recipient's chosen name and the four-digit check code, and the same code shows on the recipient's phone. Nothing is shared before approval. (Guide B7 to B10, on dev.)
- [ ] A category switched on appears on the Viewer's phone within about 15 seconds while the app is open. (Guide D1, on dev.)
- [ ] Removing the person empties the Viewer's card within a minute, with no notice, and it looks the same as "nothing shared". (Checked by Diya on dev, 26 November; guide M1.)
- [ ] "Stop all sharing" empties every Viewer's card. (Checked by Diya on dev, 26 November; guide M2.)
- [ ] With the Viewer offline, the last copy stays visible with its last-updated time, and clears after reconnecting if access was removed. On simulators: close the Viewer's app, remove access on the owner, turn off the Mac's Wi-Fi, open the Viewer, then turn Wi-Fi back on. (Guide D3 to D6, on dev.)
- [ ] "Delete everything" while offline (the Mac's Wi-Fi off) hides all data at once and says sharing hasn't ended yet. After reconnecting, the Viewer's card empties. (Guide F1 to F3, on dev.)
- [ ] Mutual sharing: the Viewer taps "Start tracking" and finishes onboarding, and the owner's card is still there under Circle → "Shared with me". (Guide G1 and G2, on dev.)

**The real-phone follow-up (step 26, Ian's iPhone, when it's ready).** What a simulator can't show. The other side can be a simulator running the Release build:

- [ ] An invite link sent by Messages or email and tapped on the iPhone opens the app on "Enter the code".
- [ ] Turning on airplane mode on the phone: the last copy stays visible with the offline message, and "Delete everything" says sharing hasn't ended yet.
- [ ] Face ID unlocks the app lock with a real face.
- [ ] A reminder arrives on the lock screen at the chosen time, with discreet text.
- [ ] With the app closed for a while, a removed Viewer's card is empty on next open (background updates are best effort).
- [ ] The task switcher card shows the shield; option taps and switches give haptic feedback.

**Ship (steps 27 and 28).**

- **The TestFlight build (Diya):** upload the sharing build to the same external group. Update the Test Information to say that sharing needs two devices.
- **The public link:** the TestFlight public link is the "URL to the working app" on Devpost.
- **The demo video (Diya and Ian):**
  - under 3 minutes;
  - showing the app running on the device;
  - public on YouTube;
  - no copyrighted music.

**Freeze and submit (steps 29 and 30).**

- **Claude, before the repo goes public:**
  - tag the deployed version;
  - write a short runbook in `docs/sharing-service/`: deploy, roll back, tail the logs, rotate nothing (there are no secrets);
  - check the repo for credentials, the AWS account id and `cdk.context.json`.
- **Diya:**
  - make the repo public;
  - add the open-source licence so it shows in the About section;
  - finish the write-up on how Kiro was used;
  - submit before 2:00pm PT on Friday 4 December.

## Through judging, risks, and what to cut

Keep `SharingProd` running, untouched, until winners are announced around 3 February 2027. Judging runs from 16 December to 29 January.

**During judging (Diya).**

- Watch the alarm and budget emails.
- Keep the AWS account in good standing. An account on AWS's new Free plan closes after 6 months unless it is upgraded.
- Don't run `cdk destroy`. The table is `RETAIN` anyway.
- A TestFlight build lasts 90 days, so one uploaded on 2 December is good until about 2 March.
- After 3 February, Claude can tear down both stacks with Diya's go-ahead. The tables then need deleting by hand.

**Risks.**

| Risk | Effect | Mitigation | Owner |
| --- | --- | --- | --- |
| Beta App Review is slow or rejects the first build | Judges have no link to install | Submit the first build on 20 November (step 9), with no sharing needed for it | Diya |
| The Circle and Viewer screens run long | No sharing in the demo | Start them on 25 November at the latest, and apply the cuts below | Claude |
| A conditional-write bug lets an invite be redeemed twice, or a removed Viewer still read | A privacy promise is broken | The fixture replay, including the `concurrent` and fault scenarios, and the two-phone test | Claude |
| Most of the code is written in Claude Code, not Kiro | Judges rate Kiro use as insufficient, and the rules disqualify for that | Keep the Kiro spec and `tasks.md` as the source of truth, run some tasks through Kiro, and describe the use honestly in the write-up | Diya and Ian |
| Credentials or account details end up in the public repo | A leak once the repo is public | No keys in the repo (SSO only), `cdk.context.json` gitignored, and the check in step 29 | Claude checks; Diya flips visibility |
| The SSO session expires mid-deploy | Claude is blocked | `! aws sso login --profile cycle` | Diya |
| A new account's Lambda concurrency quota is low | Throttling under judge traffic | Check Service Quotas once; request an increase if it is under 100 | Diya |

**If we fall behind, cut in this order.**

1. Universal links: keep only the landing page, with an "Open in app" button that uses a custom URL scheme.
2. The fixture replay: trim it to the race, expiry, delete and `403` scenarios.
3. Then stop and decide together, because everything left is on the list below.

**Never cut:**

- **Invites:** single-use invites with the expiry checked inside the write, and the owner's approval as the final gate.
- **Writes:** only the owner can write.
- **Empty results:** one identical empty result for revoked, removed, stopped and never uploaded.
- **Stopping and deleting:** "stop all sharing", and the staged delete.
- **Signed requests** on every call.

**After the hackathon.** `sharing-service-long-term-path.md` assumed Cloudflare. Its four decisions (backup, the business model, legal review, the security review) still apply on AWS. Its backend section should be redone for AWS once the hackathon is over.
