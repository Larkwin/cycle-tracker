# Beyond the hackathon: the path to a paid iPhone and Android app

> **Historical record.** This doc records the options considered in November 2026. What was built is in [`design.md`](../../.kiro/specs/we-want-to-build-an/design.md) and [`sharing-service-aws-build-plan.md`](sharing-service-aws-build-plan.md).

**Status:** recommendation for the team, 18 November 2026. Nothing is decided yet.

The other two docs answer "what do we build for 4 December?":

- [`sharing-service-cloud-options-stress-test.md`](sharing-service-cloud-options-stress-test.md) tests every backend option against four requirements, including working on Android.
- [`sharing-service-fast-path-ios.md`](sharing-service-fast-path-ios.md) plans the fastest reliable path for the iPhone-only hackathon build.

This doc sets the hackathon aside. It asks what the best path is if we publish on both the App Store and Google Play and aim to make real revenue. It covers the backend choice, and four decisions that matter more than the backend for a serious launch.

## Summary

- **Backend: Cloudflare Workers with one Durable Object per owner.** This is the full design from the stress test (option C), not the single-object hackathon shortcut. Without the deadline, AWS's main drawback, its setup time, goes away, so the gap is narrower. Cloudflare still wins on how well the model fits, on cost, and on how little there is to run. Commit to the protocol, not the vendor: the API spec, the JSON fixtures and the crypto test vectors.
- **Four decisions matter more than Cloudflare versus AWS.** Make them before building more:
  1. **Backup and changing phones.** Today a lost phone loses everything. That's fine for a free app, but for a paid one it will likely be the top cause of 1-star reviews and cancellations.
  2. **The business model.** It decides what the server needs to know about each user. Paid plans are currently listed as out of scope in `requirements.md`.
  3. **Legal review.** Period data is health data under GDPR, US state laws such as Washington's My Health My Data Act, and the FTC's Health Breach Notification Rule.
  4. **An independent security review,** including replacing the 40-bit invite code with PAKE (a password-based key exchange), and testing for abuse with a domestic-abuse organisation.
- **The Android app:** build it natively in Kotlin with Jetpack Compose against shared contracts. The Swift SDK for Android became officially supported in Swift 6.3 (March 2026), so a time-boxed trial of sharing `CycleCore` is worth doing. Don't build the plan on it yet.
- **The hackathon build can stay as it is.** There is no real user data before launch. After judging, switch it off and build production fresh. Nothing needs migrating.

## Backend: Cloudflare, one Durable Object per owner

### Why

- **The model fits the product.** The server stores encrypted copies it can't read and applies a few rules. Giving each owner their own small SQLite database means:
  - **deleting a user is total:** remove the object and every copy, invite and grant goes with it;
  - **one very busy user can't slow anyone else down;**
  - **there's no capacity planning:** objects are created as people need them.
- **Cost:** about half of AWS's at every size the stress test modelled, roughly $80 to $100 a month at 1M monthly users.
- **Little to run:** no IAM, no VPCs, no capacity settings. Deploying is one command from CI.
- **What comes next is on the same platform:**
  - Queues, to send push and process the app stores' purchase notifications outside the request that triggered them;
  - R2, for encrypted backups;
  - scheduled jobs, for clean-up;
  - an `eu` jurisdiction for Durable Objects, if we want EU users' data kept in the EU.

  The EU setting controls where an object runs and stores data. Cloudflare still logs object ids outside the jurisdiction for billing and debugging, so check that against what the privacy policy promises.

### Costs to accept

- **The programming model is Cloudflare-specific.** Leaving means rewriting the storage layer. The rules (TypeScript ported from the Swift reducers) and the SQL carry over.
- **Questions across all users need their own index.** "How many active grants are there?" and support lookups can't be answered by scanning millions of objects. Keep a small separate store, D1 or Analytics Engine, with aggregate counts only and nothing personal.
- **Schema changes run per object, lazily.** Each object upgrades its own SQLite schema the next time it is used. Objects that haven't been used for a year still hold the old schema, so every migration has to stay in the code, and be tested from every old version, for as long as any object might still be on it. That is the main long-term cost of this design. Write a migration test that builds each historical schema and upgrades it.
- **Getting data out takes code.** A bulk export, for a move or an audit, means an admin path that walks every object.

### What would flip the choice to AWS

- **Business-to-business health deals** (clinics, employers, insurers) that need a HIPAA business associate agreement (BAA) and the compliance paperwork around it. AWS makes that routine.
- **Someone on the team already runs AWS in production,** which takes away most of its setup and operating cost.
- **A real need for heavy cross-user back-office queries.** DynamoDB's indexes, or Postgres, handle those more naturally.

A plain Postgres service, such as TypeScript on a container platform with managed Postgres, is the most portable choice and the most familiar to hire for. It also means an always-on database to size, patch and back up. I wouldn't start there for a product whose server mostly holds data it can't read.

## Four decisions that matter more than the vendor

### 1. Backup and changing phones

**Today:** data lives only on the phone. The identity keys are `ThisDeviceOnly`. Losing or replacing the phone loses the whole history, every share in both directions, and any link to a subscription (Req 9.9, by design).

**Why it matters for revenue:** people expect a paid app to survive a new phone. "I lost two years of history" is the kind of review that sinks a health app. Cycle history is also the product's main value, because predictions get better with it.

| Option | What it means | Backend impact |
|---|---|---|
| Keep the current stance | Say so clearly at onboarding and when someone pays | None |
| Optional end-to-end encrypted backup with a recovery key | The phone encrypts a backup under a key derived from a recovery code the user keeps, as Signal and 1Password do. The server stores a blob it can't read. | Blob storage per account on R2, quotas, and the blob included in `DELETE /account` |
| Keys synced by the platform | The backup key is kept in iCloud Keychain or Android's Block Store, so it moves with the user's Apple or Google account | The same blob storage. Recovery depends on Apple or Google, and it doesn't cross between them |

**Recommendation:** offer the optional encrypted backup with a recovery key, and keep "no backup" as the default. It is more work than sharing on the client side, because of the key and recovery screens. It also changes the identity design (whether the identity keys are restored from the backup), so decide it before Android is built against today's design.

### 2. The business model

`requirements.md` lists "Paid plans, subscriptions, and advertising" as out of scope. Earning revenue needs a change to the requirements first.

**Fixed by the product's promises:**
- No ads.
- No selling or sharing data. Req 9.3 already says so, and it is the pitch.
- Never put the safety features behind a paywall: stop sharing, removing a person, delete everything, the app lock, and export.

**If anything is paid** (for example, sharing, themes, or backup), the server has to check who paid:

| Piece | iPhone | Android |
|---|---|---|
| Purchase in the app | StoreKit 2 | Play Billing Library |
| Link a purchase to our anonymous account without an email | `appAccountToken`: a UUID set at purchase and returned on the transaction | `obfuscatedAccountId`: a hashed id set at purchase, which must not contain personal data |
| Check on the server | App Store Server API | Google Play Developer API |
| Hear about renewals, refunds and cancellations | App Store Server Notifications V2, sent to an HTTPS endpoint | Real-time developer notifications through Cloud Pub/Sub push to an HTTPS endpoint |
| Where entitlements live | In the account's Durable Object, updated through a queue | Same |

**Questions to answer:**
- Does a subscription follow someone who switches from iPhone to Android? Without accounts or recovery, the answer is "no", which is simpler. Backup with a recovery key would make "yes" possible.
- What is free? A free tier that includes all tracking and the safety features fits the product's values best.
- The stores take a commission, 15% under their small-business terms. Plan prices with that in mind.

### 3. Legal and compliance before launch

Period and symptom data is health data. A privacy lawyer should review the launch plan. Areas to cover:

- **GDPR (EU and UK):** health data is special-category data. Expect a data protection impact assessment, an Article 9 legal basis (explicit consent), data processing agreements with Cloudflare and any other processor, and a decision on international transfers. Encrypted data is still usually treated as personal data.
- **US state health-data laws:** Washington's My Health My Data Act covers consumer health data, including reproductive health. It has consent requirements and a private right of action, and the first class action under it was filed in February 2025. Other states have similar laws.
- **FTC Health Breach Notification Rule:** since 2024 it explicitly covers health apps, and it sets notification duties if data is exposed.
- **UK Children's Code:** already on the "Out of scope for the first version" list as something to do before any public launch. Decide the minimum age.
- **App stores:** Apple's privacy labels and its health-data rules. Google Play's Data safety form, its health-app declarations, and its account-deletion requirements.

**What the design already gives us:** the operator can't read any log data, so what could be disclosed or breached is limited to metadata. Keep the metadata small:

- Don't log IP addresses. Keep request logs briefly and sample them.
- Keep the sharing graph and timestamps only as long as the grant exists.
- Add no third-party SDKs. For crashes and performance, use Apple's MetricKit and the Xcode Organizer, and Google Play's Android vitals. That keeps the design's test that the app contacts only our own host.

### 4. An independent security review

- **A cryptographer reviews `ShareCrypto` and the invite flow** before launch.
- **Replace the 40-bit invite code** with PAKE, for example SPAKE2+. It is already on the "later" list. At real scale, someone who records a redeem guessing codes offline is the weakest point, and the design says so.
- **Test for abuse with a domestic-abuse organisation.** Pressure to share, a controlling partner, and covert monitoring are real risks for this product. This is on the "later" list today. Before a public launch it is a must.
- **Later:** a bug bounty, and a public security page explaining what the operator can and can't see.

## The Android app

**Recommendation:** native Kotlin with Jetpack Compose, built against contracts that both apps share:

| Contract | Status |
|---|---|
| State-machine fixtures (`fixtures/transitions/`) | Exist. The Android reducers replay them, as the Swift reducers and the service already do. |
| Crypto test vectors (HPKE suite, ChaChaPoly layout, 4 KiB padding, PBKDF2 and HKDF settings, associated data) | New. About 2 to 3 hours. Google Tink implements HPKE. Confirm it supports this exact suite with a short trial. |
| API spec (OpenAPI) for the sharing service | New. Write it once from the API table in `design.md`. |
| Copy rules (banned terms, discreet notification text) | The rules in the copy lint need an Android equivalent, or a shared word list |

**Sharing Swift code on Android:** the Swift SDK for Android became officially supported with Swift 6.3 in March 2026. `CycleCore` is pure Swift with no I/O, so it is a good candidate. Do a one-to-two-day trial:

- build `CycleCore` for Android;
- check the crypto replacements, because `ShareCrypto` uses CryptoKit and CommonCrypto, which Android doesn't have, so swift-crypto would have to cover them;
- call it from Kotlin.

Java and Kotlin interop (swift-java) is still before 1.0, so don't depend on it until the trial shows it is stable enough. If it works, both apps share the logic and the property tests. If not, port `CycleCore` to Kotlin and let the fixtures keep the two in step.

## Backend v1, built properly

These are rough estimates in focused hours for one engineer, on top of the stress test's plan.

| Step | What | Hours |
|---|---|---|
| P1. The sharing service | Steps C0 to C9 of the stress test: one object per owner, the API with the two missing calls, signed requests, the staged delete, and the fixture replay | 24 to 36 |
| P2. Environments and deploys | Staging and production as separate Workers and namespaces. GitHub Actions running the tests, then `wrangler deploy`. A migration framework that runs in each object as it starts, plus the upgrade-from-every-old-schema test. | 6 to 10 |
| P3. Our own domain | The API host, `apple-app-site-association` and `assetlinks.json`, and the invite landing page with links to both stores | 1 to 2 |
| P4. Push on both platforms | A `platform` column on devices. APNs and FCM sent through a Queue, as silent data-changed messages with no content. | 8 to 12 |
| P5. Abuse controls | Rate limits per account and per address on invite creation and redeem, using the Workers rate-limiting binding | 2 to 4 |
| P6. Monitoring with no personal data | Sampled logs with no ids, tokens or IP addresses. Aggregate metrics, alerts on error rate and latency, and a status page. | 4 to 6 |
| P7. Purchases (if anything is paid) | The App Store Server API and Notifications V2, the Play Developer API and real-time notifications through Pub/Sub, entitlements in the account object, and handling renewals and refunds. The in-app purchase screens are not counted here. | 16 to 24 |
| P8. Backup storage (if chosen) | An R2 blob per account, quotas, and removal in `DELETE /account`. The client's key and recovery screens are not counted here, and they are the larger part. | 6 to 10 |
| P9. Load test and failure drills | `k6` at 10 times the expected peak with realistic polling. Practise restoring an object, and practise a bad deploy and its rollback. | 4 to 6 |
| **Total** | Without P7 and P8 | **49 to 76 h, about 2 to 2.5 weeks** |
| | With P7 and P8 | **71 to 110 h, about 2.5 to 4 weeks** |

The large pieces of work are outside the backend: the Android app, the backup screens (if chosen), and the purchase screens on both platforms.

## Order of work

| Phase | What | Gate before moving on |
|---|---|---|
| 1. Decide (1 to 2 weeks) | Business model and what is paid. Backup stance. Engage a privacy lawyer. A threat model, including abuse. Update `requirements.md`, because paid plans and backup are currently out of scope. | Requirements updated and agreed |
| 2. Backend v1 (2 to 4 weeks) | P1 to P9 | Fixtures green, load test passed, staging and production running |
| 3. Android app | The Swift-on-Android trial first, then the app against the contracts | Android passes the same fixtures and crypto vectors. iPhone and Android can share with each other. |
| 4. Before launch | Crypto review, PAKE, abuse testing, privacy policy, the Children's Code review, and the store privacy forms | Lawyer and reviewer sign off |
| 5. Launch | Both stores, or iPhone first with Android soon after | — |

## What happens to the hackathon build

- **Keep it running until after the winners are announced** (around 3 February 2027), in case judges check again.
- **Then switch it off.** Production should be a fresh Worker on our own domain, not the hackathon's `workers.dev` address.
- **Nothing needs migrating.** The only data is judges' and testers' encrypted test shares. Delete it with the Worker.
- **Ship production under the same bundle id** if the hackathon TestFlight build used the real one. A new App Store build pointing at the production host replaces it.

## Open questions for the team

1. What will be paid, if anything, and does a subscription need to follow someone between iPhone and Android?
2. Do we offer encrypted backup, and is "no backup" still the default?
3. Do we expect business-to-business health deals that would need a HIPAA BAA? If yes, revisit AWS.
4. Do we want EU users' data kept in the EU from day one?
5. Who on the team owns operations: deploys, alerts and incident response?

## Next steps

- [ ] Discuss this doc together with the stress test and the fast-path doc.
- [ ] Decide the business model and the backup stance, then update `requirements.md`.
- [ ] Find a privacy lawyer and a cryptography reviewer, and get rough quotes.
- [ ] After the hackathon, start with the Swift-on-Android trial and P1 to P2.

## Sources

Checked on 18 November 2026. Backend pricing and limits are in [`sharing-service-cloud-options-stress-test.md`](sharing-service-cloud-options-stress-test.md).

- Cloudflare: [Durable Objects data location and jurisdictions](https://developers.cloudflare.com/durable-objects/reference/data-location/), [Data Localization Suite and Durable Objects](https://developers.cloudflare.com/data-localization/how-to/durable-objects/), [Rules of Durable Objects](https://developers.cloudflare.com/durable-objects/best-practices/rules-of-durable-objects/)
- Apple: [`appAccountToken` purchase option](https://developer.apple.com/documentation/storekit/product/purchaseoption/appaccounttoken(_:)), [`appAccountToken` in the App Store Server API](https://developer.apple.com/documentation/appstoreserverapi/appaccounttoken), [App Store Server Notifications](https://developer.apple.com/documentation/appstoreservernotifications), [MetricKit](https://developer.apple.com/documentation/metrickit)
- Google: [obfuscated account ids (developer payload guidance)](https://developer.android.com/google/play/billing/developer-payload), [Android vitals](https://developer.android.com/topic/performance/vitals)
- Washington My Health My Data Act: [first lawsuit under the Act (Orrick, February 2025)](https://www.orrick.com/en/Insights/2025/02/First-Lawsuit-Filed-Under-Washingtons-My-Health-My-Data-Act), [the private right of action (BakerHostetler)](https://www.bakerlaw.com/insights/examining-the-private-right-of-action-in-washingtons-my-health-my-data-act)
- FTC: [Health Breach Notification Rule](https://www.ftc.gov/legal-library/browse/rules/health-breach-notification-rule)
- GDPR: [Article 9, special categories of personal data](https://gdpr-info.eu/art-9-gdpr/)
- Swift on Android: [Swift SDK for Android preview (October 2025)](https://gihyo.jp/article/2025/10/swift-sdk-for-android), [Swift 6.3's Android SDK, what shipped (July 2026 review)](https://www.youngju.dev/transcribe/2026-07-16-swift-android-sdk-official.en), [Android Workgroup announcement](https://forums.swift.org/t/announcing-the-android-workgroup/80666)

This is not legal advice. The legal section lists areas for a lawyer to review. Content from the linked sources was rephrased for compliance with licensing restrictions.
