# Sharing for the hackathon: the fastest reliable path (iPhone only)

> **Historical record.** This doc records the options considered in November 2026. What was built is in [`design.md`](../../.kiro/specs/we-want-to-build-an/design.md) and [`sharing-service-aws-build-plan.md`](sharing-service-aws-build-plan.md).

**Status:** analysis for the team, 18 November 2026. Nothing is decided yet.

[`sharing-service-cloud-options-stress-test.md`](sharing-service-cloud-options-stress-test.md) tested every option against four requirements, including working on Android. This doc drops the Android requirement for the hackathon build. It asks one question: what is the fastest way to ship sharing in the iPhone app that is still reliable enough to demo, submit and leave running through judging? It goes into the same depth as the stress test, with steps and time estimates.

## Requirements for this build

1. **iPhone only for the hackathon.** An Android app comes later, so the sharing service does not need to work on Android for this build.
2. **As fast as possible.** Sharing works on two iPhones by Wednesday 25 November, and a TestFlight build is with Apple for review the same day. Submission closes on Friday 4 December at 2:00pm PT, and we want to finish a few days before that.
3. **Reliable enough to trust.** See "What reliable means here" below.
4. **Nice to have: not throwaway.** If the fast option is also the start of the long-term one, that is better than a stopgap.

### What reliable means here

| Must hold | Why |
|---|---|
| The demo works end to end on two iPhones: invite, redeem, approve, share a category, remove, and the Viewer's copy cleared within a minute | The video has to show the app "working end to end" (judging: Presentation) |
| It keeps working, unattended, from **16 December 2026 to 29 January 2027** | Judging period. Nobody should have to wake up a paused project or renew a plan. |
| A judge installs from a TestFlight link and needs nothing else | The submission gives judges "a URL to the working app" |
| The privacy promises hold:<br>• the operator never sees plaintext<br>• invites are single-use and expire<br>• only the owner writes<br>• removal is silent<br>• "stop all sharing" and "delete everything" work | These are the product's whole pitch (Req 8, 9). A shortcut here would undercut it. |
| A client bug can't take sharing down for everyone | For example, a retry loop using up a free daily cap |

## Summary

- **Fastest reliable path: a cut-down version of the Cloudflare plan.** One Worker in front of **one Durable Object** that holds every account, invite, grant and copy in a single SQLite database. The rules are the existing Swift reducers translated line for line into TypeScript, and each request does load, step and save inside one transaction.
  - About **16 to 23 hours of backend work and 14 to 20 hours on the client**, so **30 to 43 hours in total**.
  - That is about 2 to 3 days less than the full plan in the stress test (40 to 60 hours).
- **Speed and Android are not really a trade-off.** The fast path is the same platform-agnostic Cloudflare design minus the parts that only matter later:
  - splitting the data by owner;
  - push notifications;
  - a domain of our own;
  - preparation for Android.

  Every hour spent on it carries over. Getting from it to the stress test's plan later is about 4 to 6 days of work (see "After the hackathon").
- **The "no server" option, the CloudKit public database, is not faster.** It comes to about 33 to 53 hours, with more unknowns:
  - the server's rules move into the app, and both phones have to coordinate through records;
  - testing needs two Apple IDs signed in on two simulators, with no local emulator;
  - invite links still need a website to live on;
  - all of it is thrown away when Android arrives.
- **Never cut** the server-side invite rules, owner-only writes, the identical empty result, "stop all sharing", the staged delete, signed requests, or the fixture replay. Those are what make the fast path reliable.
- **Plan for the schedule risk that isn't technical:** TestFlight's first external build needs Beta App Review. That usually takes 24 to 48 hours but isn't guaranteed. Submit a build on 25 November, not 30 November.

## Options for the fast path

| Option | Total hours (backend + client + TestFlight) | Biggest unknowns | Works for judges from a TestFlight link | Kept after the hackathon |
|---|---|---|---|---|
| **A. Cloudflare: one Worker and one Durable Object** (recommended) | **30 to 43** | Few. A half-day check on Thursday 19 November covers them. | Yes, with nothing to set up | Yes. Split by owner later (8 to 12 hours). |
| B. Cloudflare: one Worker and D1 | 31 to 45 | Each rule becomes a conditional write with a version column, because D1 has no interactive transactions | Yes | Yes. One D1 database is single-threaded: about 1,000 queries a second at 1 ms each. |
| C. Cloudflare, the full stress-test plan (one object per owner) | 40 to 60 | The extra work comes from splitting by owner: routing, the client migration, deletes across objects | Yes | Yes, as it stands |
| D. CloudKit public database (no server) | 33 to 53 | Many. See "Why not CloudKit". | Only if the judge is signed into iCloud and the schema is deployed to production | No: Android needs a server, and everything is rebuilt |
| E. AWS Lambda and DynamoDB | 49 to 77 | Account setup, a JDK for local tests, every rule as a DynamoDB condition | Yes | Yes |
| F. A fake or local-only demo | about 8 | None | **No** | No |

- **F is not an option.** The rules ask for a working app, and the video has to show it working. A demo that only works on one laptop or one phone fails both, and presenting it as working would be misleading.
- **Firebase and Supabase** stay out for the reasons in the stress test: privacy for Firebase, and for Supabase the paid plan from day one plus local tests needing Docker. Neither would be faster than A.

### Why A beats B and C

- **A versus B (D1):**
  - Both are the same Worker with the same ported rules and tests.
  - The difference is the store. One Durable Object handles one request at a time, so "load the invite, run the reducer, save it" can't race with another request.
  - D1 needs an optimistic version check and a retry on every write.
  - B is the fallback if the Durable Object side fails the Thursday check. Switching costs only the load and save code, about 2 to 3 hours.
- **A versus C (one object per owner):**
  - C needs the owner's id in every Viewer path, which means a client migration.
  - It also needs a list of received grants in each account's object, and a delete that reaches across objects when the deleted account is a Viewer.
  - With one object, all of that is one SQL statement.
  - The cost is a throughput ceiling. Cloudflare's guidance puts one object at about 200 to 500 requests a second for handlers that write to storage. The stress test's model gives about 60 requests a second on average, and 300 at peak, at 1M monthly users. That covers the hackathon and growth to a few hundred thousand monthly users. Split by owner before about 1M.

### Why not CloudKit, the "no server" option

It is the obvious candidate for "fastest", so here it is in detail. For it:

- no service to write or run;
- Swift only;
- Apple keeps it up;
- free.

Against it, for this deadline:

1. **The rules move into the app, so the client work grows.** The server's work doesn't disappear. Both phones have to coordinate through records:
   - The owner writes an invite-status record.
   - The recipient writes a redeem record.
   - The owner polls for it, runs `InviteState`, and writes an approval record holding the grant id and the wrapped key.
   - The recipient polls for that.

   Rejecting a bind is awkward. Only a record's creator can change it, so the owner can't clear the recipient's redeem record. Each attempt therefore needs its own record name, `redeem-<invite>-<attempt>`. That is about 6 to 9 hours for the invite flow alone, against 4 to 6 hours for *all* the remaining endpoints in option A.
2. **Testing is slower and partly manual.**
   - There is no local emulator.
   - The two-simulator test needs two Apple IDs signed into iCloud.
   - Tests run against the container's development environment.
   - Whether "the first save of a record name wins" holds for the native API has to be checked by hand.
   - Polling every 15 seconds may be throttled (`requestRateLimited`). Nobody knows until it is tried.
3. **Invite links still need a website.** Universal links need an `apple-app-site-association` file on an HTTPS domain, and recipients without the app need a landing page. With no server, that means setting up hosting anyway.
4. **Judging is less certain.**
   - TestFlight builds use the production environment, so the schema has to be deployed to production by hand, and forgetting that is a classic last-day failure.
   - Judges have to be signed into iCloud.
   - Anyone who builds the public repo themselves can't reach the team's container.
5. **It changes the design and is thrown away later.**
   - Identity becomes the iCloud account, so `DeleteSaga`'s server step needs iCloud still signed in.
   - Apple becomes the operator who sees the metadata.
   - When Android comes, everything is rebuilt on a server, and every existing share has to be invited again.

## The plan: option A in detail

### How the estimates work

Same as the stress test:

- They are focused hours for one engineer who knows TypeScript but is new to Cloudflare, building with Kiro.
- A working day is about 6 focused hours.
- Each range runs from "nothing surprising" to "one stubborn problem".
- The Circle and Viewer screens (tasks 8.8 and 8.9) are already planned and are not counted here.

### What's cut compared with the stress test's plan, and the risk accepted

| Item | Stress-test plan | Fast path | Risk accepted |
|---|---|---|---|
| How data is split | One Durable Object per owner | One object for everyone | A throughput ceiling of a few hundred requests a second. Split before about 1M monthly users (8 to 12 hours). |
| Owner id in Viewer paths, plus a client migration | Yes | Not needed | None |
| Delete reaching other owners' objects | Alarms and retries | One `DELETE … WHERE viewer_id = ?` | None |
| How the rules are written | By hand in each handler | Swift reducers ported, then load, step and save | None: the fixtures check the port against the same tables as the Swift tests |
| Push (APNs) | After the demo works | Cut | Revocation relies on 15-second foreground polling and checking before showing anything. That already meets Req 8.9 as the design defines it, and the design says push is never a pass criterion. |
| Our own domain | Yes | The `workers.dev` address | Moving later needs an app update. Invite links expire after 7 days anyway, so none break. |
| Android preparation (a platform column, crypto test vectors) | Yes | Cut | Add later: 0.5 hours plus 2 to 3 hours |
| Rate limiting, log sampling | After the hackathon | Cut | Abuse at judging scale is unlikely, and the Paid plan removes the daily cap (see S7) |
| `POST /sessions` (challenge login) | Already replaced by signed requests | Same | None |

### Never cut

- **Invites:** single use, with the expiry checked inside the write (Req 8.4, 8.17); the owner's approval as the final gate (8.18).
- **Writes:** only the owner can write, and anyone else gets 403 (8.11).
- **Empty results:** revoked, removed, stopped and never uploaded all return one identical response (8.10, 8.16).
- **Stop all sharing:** one generation bump (8.15).
- **Delete account:** set `DELETING` first so reads die at once, then purge, and answer ok to a retry (9.7, 9.10).
- **Signed requests:** an Ed25519 signature on every call.
- **Fixture replay:** of every table and scenario against the ported rules.
- **Client backoff** on errors, so a bug can't hammer the service.

### Backend steps

| Step | What exactly | Hours |
|---|---|---|
| **S0. Decide and check prerequisites** | Get Ian and the team to confirm. Confirm the team has an Apple Developer Program membership, which TestFlight needs. Create a free Cloudflare account. Settle note 4 in `sharing-service-decision.md` (yes: delete grants made *to* the deleting account; with one database it is one statement). | 0.5 to 1 |
| **S1. Toolchain and scaffold** | `nvm install 24`, then `npx wrangler login`. Scaffold `Services/sharing/` with `npm create cloudflare@latest` and the Durable Object template in TypeScript. In `wrangler.jsonc`, add a Durable Object binding `STORE` and the migration `{"tag": "v1", "new_sqlite_classes": ["Store"]}`. Add `vitest`, `@cloudflare/vitest-pool-workers` and `ajv`. Put `TEST_SEAMS=1` in `.dev.vars`, which `wrangler deploy` never uploads. | 1 to 1.5 |
| **S2. Port the rules and replay them** | In `src/rules/`:<br>• `invite.ts`: a line-for-line port of `step` from `InviteStateMachine.swift` (97 lines);<br>• `ledger.ts`: `canRead` and `canWriteSnapshot` from `GrantLedger.swift` and `Authorizer.swift`;<br>• `deleteAccount.ts`: the service side.<br>`rules.test.ts` validates `fixtures/transitions/*.json` with Ajv, then replays the 80-row invite table, the 42-row delete-saga table and every scenario marked `service` against these pure functions. Everything here is plain logic with no storage, so it is quick to get green. | 3 to 4 |
| **S3. Walking skeleton (go or no-go)** | The Worker checks the signature, the timestamp and the body hash, then derives `accountId = base64url(SHA-256(signingPub))`. It forwards to `env.STORE.get(env.STORE.idFromName("main"))`. In the object:<br>• create the SQLite schema (below);<br>• `POST /invites` and `POST /invites/{id}/redeem` as `ctx.storage.transactionSync(() => { load; step; save })`.<br>Then `npx wrangler deploy`, and `curl` the `workers.dev` address from the simulator.<br>**Gate:** `invite-happy-path` passes over HTTP locally and the deployed address answers, by the end of **Thursday 19 November**. | 2 to 3 |
| **S4. Contract** | Update the API table in `design.md` with the calls below. Make the owner generate the grant id (a UUID) and send it with approve, so the first copy can be sealed with that id before it is uploaded. The service refuses a duplicate id. This is a small change to the note in `SharingTransport.swift`. Map the status codes to `SnapshotUploadOutcome` and `SnapshotFetchOutcome`. | 1 to 1.5 |
| **S5. The rest of the endpoints** | **Invites:**<br>• `GET /invites/{id}`: the owner sees the state, the sealed name, the recipient's key and the MAC; the recipient sees the state, plus the grant id and wrapped key once active;<br>• `reject`;<br>• `approve`: one transaction that sets the invite active, inserts the grant and the first copy;<br>• `DELETE /invites/{id}` (Decline).<br>**Copies:** `PUT` and `GET /grants/{id}/snapshot` with the `seq` check, ETag and `304`.<br>**Grants:** `DELETE /grants/{id}`, and `DELETE /grants`, which adds 1 to the generation and deletes that owner's copies.<br>**Accounts:** `POST /accounts` (register the keys, idempotent), and `DELETE /account`: set `status = 'deleting'`, delete the copies, grants (as owner *and* as Viewer) and invites, answer ok, and answer ok again on a retry. | 4 to 6 |
| **S6. Replay over HTTP (task 7.2)** | Replay the scenarios marked `service` through `SELF.fetch` with real signatures. Give each scenario its own object (`idFromName(scenario.id)`), so they share no state. Drive `now` and the faults `failMidPurge` and `dropResponse` through `X-Test-Now` and `X-Test-Fault`, which only work when `TEST_SEAMS` is set. Send `concurrent` steps with `Promise.all` and assert that exactly `expectApplied` succeed. Add the test that a Viewer's `PUT` returns 403. | 3 to 4 |
| **S7. Ready for judging** | The Worker serves `/.well-known/apple-app-site-association`, a plain landing page at `/i`, and `GET /health`. Point a free uptime monitor at `/health`, emailing the team. Move to **Workers Paid ($5 a month) from 30 November to February**, so a client bug can't exhaust the Free plan's daily cap of 100,000 requests and take sharing down until midnight UTC. With push cut, **there are no secrets** to store, rotate or leak when the repo goes public. Optionally, create the object with a location hint near most judges. | 1 to 1.5 |
| **Backend total** | | **16 to 23 h, about 3 to 4 days** |

Schema, in the one object:

```sql
CREATE TABLE account  (id TEXT PRIMARY KEY, signing_pub BLOB NOT NULL, agreement_pub BLOB NOT NULL,
                       status TEXT NOT NULL DEFAULT 'active', generation INTEGER NOT NULL DEFAULT 0);
CREATE TABLE invite   (id TEXT PRIMARY KEY, owner_id TEXT NOT NULL, token_hash BLOB NOT NULL,
                       state TEXT NOT NULL, failed_binds INTEGER NOT NULL DEFAULT 0, expires_at INTEGER NOT NULL,
                       viewer_id TEXT, viewer_agreement_pub BLOB, bind_mac BLOB, sealed_name BLOB, grant_id TEXT);
CREATE TABLE grants   (id TEXT PRIMARY KEY, owner_id TEXT NOT NULL, viewer_id TEXT NOT NULL,
                       wrapped_key BLOB NOT NULL, revoked INTEGER NOT NULL DEFAULT 0, generation INTEGER NOT NULL);
CREATE TABLE snapshot (grant_id TEXT PRIMARY KEY, seq INTEGER NOT NULL, blob BLOB NOT NULL,
                       etag TEXT NOT NULL, updated_at INTEGER NOT NULL);
CREATE INDEX grants_owner  ON grants(owner_id);
CREATE INDEX grants_viewer ON grants(viewer_id);
CREATE INDEX invite_owner  ON invite(owner_id);
```

API for the hackathon build. Every call is signed with `X-Key`, `X-Time` and `X-Sig` over `METHOD\nPATH\nTIME\nsha256(body)`, and is refused if the time is more than 5 minutes off.

| Call | Who | Answers |
|---|---|---|
| `POST /accounts` | anyone | `204` |
| `POST /invites` | owner | `204` |
| `GET /invites/{id}` | owner or recipient | `200` with that party's view; the generic invite error otherwise |
| `POST /invites/{id}/redeem` | recipient | `204`, or the generic invite error (`404`, the same for expired, used and unknown) |
| `POST /invites/{id}/reject`, `/approve`, `DELETE /invites/{id}` | owner | `204`, or the generic invite error |
| `PUT /grants/{id}/snapshot` | owner | `204` stored; `409` with `{"current": n}` for `staleSeq`; `403` for `notOwner`; `410` for `grantGone` |
| `GET /grants/{id}/snapshot` | Viewer | `200` with the blob and ETag; `304`; **`204` with no body and no ETag for every empty case** |
| `DELETE /grants/{id}`, `DELETE /grants` | owner | `204` |
| `DELETE /account` | anyone | `204`, including on a retry after the purge |
| `GET /health`, the AASA file, `/i` | public | Plain responses |

### Client steps

| Step | What exactly | Hours |
|---|---|---|
| **K1. `SyncClient` (task 7.3)** | Create the identity keys on first share: `Curve25519.Signing` and `Curve25519.KeyAgreement`, stored under the existing `SecretAccount.identitySigningKey` and `identityAgreementKey`. Sign each request. Implement `SnapshotUploading`, `SnapshotFetching` and `AccountDeleting` with the status mapping above, throwing for anything retryable. Add the invite calls, including the owner's poll for a bound invite and the recipient's poll for approval, which then calls `ViewerStore.addConnection`. Back off exponentially on errors. Test with a `URLProtocol` stub. | 7 to 9 |
| **K2. Invite links** | Add the Associated Domains entitlement `applinks:<worker host>` (with `?mode=developer` while developing) and `.onOpenURL` in `AppRootView`, where the placeholder already is. Read the token from the URL fragment, so it never reaches a server log. A fresh install opens in viewer-only mode. The landing page at `/i` tells people without the app to install it from TestFlight and tap the link again. | 2 to 3 |
| **K3. Two-simulator test (task 10.2)** | Invite, redeem, approve, share a category, remove, and check the cache is cleared within a minute in the foreground. Run it against `wrangler dev`, then the deployed Worker. Needs no iCloud or Apple IDs. | 3 to 5 |
| **K4. TestFlight** | Archive and upload. Answer the export-compliance questions (the app uses standard encryption through CryptoKit). Create an external group with a public link and submit the first build for Beta App Review. A build stays testable for 90 days, so one uploaded around 25 to 30 November lasts past the end of judging on 29 January. | 1.5 to 3, plus Apple's review wait |
| **Client total** | | **14 to 20 h** |

### Calendar

This assumes one person on the backend and one on the client, out of a team of up to three. With one person doing both, the 30 to 43 hours take about 5 to 7 working days. That finishes between Wednesday 25 and Monday 30 November, which still meets the target if 26 and 27 November are worked.

| Date | Backend | Client |
|---|---|---|
| Wed 18 Nov | S0, S1 | K1 starts against the draft contract, with a stubbed transport |
| Thu 19 Nov | S2, S3. **Gate at the end of the day.** | K1 |
| Fri 20 Nov | S4, S5 | K1 (finish), K2 |
| Mon 23 Nov | S5 (finish), S6 | Circle and Viewer screens (8.8, 8.9) |
| Tue 24 Nov | S6 (finish), S7. **Backend deployed.** | 8.8, 8.9 |
| Wed 25 Nov | K3 together against the deployed Worker; fixes. **K4: first TestFlight build submitted for review.** | |
| Thu 26 to Fri 27 Nov | Free (Thanksgiving in the US), or buffer | |
| Mon 30 Nov | Paid plan on; demo video; later builds go to the already-approved TestFlight group | |
| Tue 1 to Wed 2 Dec | Buffer; make the repo public and add the licence; write up how Kiro was used | |
| Thu 3 Dec | Freeze: no deploys from here except fixes; tag the deployed version | |
| Fri 4 Dec | Submit before 2:00pm PT | |

### If the gate fails on Thursday

- **The Durable Object side doesn't work** (for example, the SQLite storage or `transactionSync`): switch the store to D1 (option B) that evening. The Worker edge, the ported rules and the tests all stay. Only load and save change, using a version column and a retry. Cost: 2 to 3 hours.
- **Workers as a whole don't work** (very unlikely, because Ed25519 and SQLite are documented features): fall back to AWS. That takes about 6 to 9 days of backend work and no longer fits the target, so cut push and the custom domain, and expect to finish around 1 December.

### If we fall behind, cut in this order

1. **Universal links:** keep only the landing page, with an "Open in app" button using a custom URL scheme. Saves about 1 hour.
2. **The HTTP replay in S6:** trim it to the race, expiry, delete and 403 scenarios. The pure replay in S2 still covers every table row and scenario. Saves 1 to 2 hours.
3. **Then stop and talk.** Everything left is on the "never cut" list.

## After the hackathon: from the fast path to Android

Nothing is thrown away. The steps below turn the fast path into the stress test's plan.

| Step | What | Hours |
|---|---|---|
| Split by owner | One object per owner, the owner id in Viewer paths, the client migration on `viewer_connection`, a list of received grants, and a delete that reaches across objects | 8 to 12 |
| Our own domain | Buy it, attach it to the Worker, serve `assetlinks.json`, and ship an app update with the new host | 1 to 2 |
| Push | APNs, then FCM, with a `platform` column on devices | 4 to 8 |
| Android crypto | Cross-platform test vectors in `fixtures/`, and a short Tink spike | about 6 |
| Hardening | Rate limits on invite creation and redeem, log sampling, and a load test at 10 times the expected peak | 6 to 8 |
| **Total** | | **about 4 to 6 days** |

With CloudKit, the same move would mean building the whole server then (the stress test's 24 to 36 hours plus the client sync), and asking every existing pair to invite each other again.

## Kiro

- Run these steps through the Kiro spec: update tasks 7.1 to 7.3 in `tasks.md` and the API table in `design.md` first. Not using Kiro enough disqualifies the entry.
- The approach is worth featuring in the write-up. The same JSON fixtures check the Swift reducers, the TypeScript port and the deployed service, alongside the property-based tests.

## Next steps

- [ ] The team chooses between this fast path (A) and the full plan in the stress test (C). The difference is about 2 to 3 days now, against 4 to 6 days of follow-up later.
- [ ] Confirm the Apple Developer Program membership, which is needed for TestFlight with any option.
- [ ] Run S0 to S3 by the end of Thursday 19 November, including the gate.
- [ ] Submit the first TestFlight build for Beta App Review on Wednesday 25 November.

## Sources

Checked on 18 November 2026. Earlier sources are listed in [`sharing-service-cloud-options-stress-test.md`](sharing-service-cloud-options-stress-test.md) and [`sharing-service-cloud-options.md`](sharing-service-cloud-options.md).

- Cloudflare: [Durable Objects limits](https://developers.cloudflare.com/durable-objects/platform/limits/), [Rules of Durable Objects](https://developers.cloudflare.com/durable-objects/best-practices/rules-of-durable-objects/), [SQLite-backed Durable Object storage](https://developers.cloudflare.com/durable-objects/api/sqlite-storage-api/), [D1 Worker API (batches run as one transaction)](https://developers.cloudflare.com/d1/worker-api/d1-database/), [D1 limits (single-threaded throughput)](https://developers.cloudflare.com/d1/platform/limits/), [Workers pricing](https://developers.cloudflare.com/workers/platform/pricing/)
- Apple: [invite external testers (TestFlight)](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers/), [TestFlight overview](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/)
- Hackathon rules and dates: [`research/05-kiroween-rules.md`](../research/05-kiroween-rules.md)

Content from the linked sources was rephrased for compliance with licensing restrictions.
