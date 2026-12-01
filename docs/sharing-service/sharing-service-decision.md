# Sharing Service language

> **Historical record.** This doc records the options considered in November 2026. What was built is in [`design.md`](../../.kiro/specs/we-want-to-build-an/design.md) and [`sharing-service-aws-build-plan.md`](sharing-service-aws-build-plan.md).

**Status:** proposed on 13 November 2026 (task 1.3). Waiting for Ian to confirm.

The state-machine fixtures in [`fixtures/transitions/`](../../fixtures/transitions/README.md) are plain JSON and work with any language. Changing this decision later costs only the service code, not the fixtures or the client tests.

## Recommendation

Write the Sharing Service in **TypeScript on Node.js 24 in AWS Lambda** (`nodejs24.x`). Put it behind API Gateway (HTTP API) and use DynamoDB for conditional writes and TTL, as the design suggests. Write the infrastructure in AWS CDK, also in TypeScript.

The service tests use Vitest. They validate the fixtures with Ajv against `transition-fixture.schema.json`, then replay them against the service running locally (task 7.2).

## Why

- **Lowest delivery risk before 4 December.** Node.js is one of Lambda's own runtimes, so the service needs no cross-compiling and no container build, and deploys are quick. AWS added the Node.js 24 runtime in November 2025 ([AWS](https://aws.amazon.com/about-aws/whats-new/2025/11/aws-lambda-nodejs-24)).
- **No native packages to bundle.** Node's standard library and the AWS SDK cover everything the service does:
  - Ed25519 signature checks for challenge login (`node:crypto`).
  - HTTP/2 and ES256 tokens for APNs silent push.
  - DynamoDB conditional writes (AWS SDK v3).
- **The fixtures are JSON**, which TypeScript reads directly.
- **`CycleCore` stays Apple-only.** A Swift service that reused the reducers would also need them to build on Linux. That means keeping them in a target without CryptoKit and testing on two platforms, which task 1.1 would have to plan for now.
- **Little logic is duplicated.** The service writes each transition as a DynamoDB conditional write, for example "PENDING to BOUND only if state = PENDING and expiresAt > now". It does not copy the Swift reducer. The fixtures check that the two agree.

## Costs

- **A second language and toolchain.** Node.js is not installed on this Mac yet. Homebrew's `nvm` is installed, but it has no Node version.
- **The transition rules exist twice,** with the fixtures as the guard. Change the fixture first whenever a rule changes.
- **Local tests need a database.** DynamoDB Local runs in Docker or Java; the alternative is a dev table in AWS. Docker is not installed here. This applies whatever language the service uses.

## Alternatives considered

| Option | For | Against |
|---|---|---|
| Swift on Lambda (Swift AWS Lambda Runtime 3.x, with Soto or the AWS SDK for Swift) | One language for the whole team. The service could import the same reducer code. Runtime 3.0 can build with Docker, Apple's `container` tool or the static Linux SDK ([Swift Forums](https://forums.swift.org/t/lambda-swift-aws-lambda-runtime-3-0-0-released/89573)). | The static Linux SDK needs the swift.org toolchain alongside Xcode's ([example README](https://github.com/ryan-token/sports-home-automation-swift)). The shared reducer target must build on Linux without CryptoKit, and Ed25519 would come from swift-crypto. The AWS SDK for Swift takes a long time to build. The fixtures are still needed, because they test the conditional writes and not only the reducer. |
| Python on Lambda | Python 3.14 is already installed here. Lambda runs Python natively. | Ed25519 and APNs need native packages (`cryptography` and an HTTP/2 client), built for the Lambda architecture. |

**What would change the recommendation:** if the team would rather stay in Swift than add Node.js and TypeScript, choose Swift. The fixtures and their format stay the same either way.

## Notes for task 7.1, found while writing the fixtures

1. **No endpoint for Decline.** The design's API table has no call for `ownerRevokeInvite` (Decline on the approval card). Proposal: `DELETE /invites/{id}`, owner only.
2. **Check expiry in the write itself.** Every invite condition expression should include `expiresAt > :now`, and the service should not rely on TTL for expiry. DynamoDB deletes expired items only within a few days, and they still show up in reads until then ([AWS](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/TTL.html), [AWS](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/ttl-expired-items.html)).
3. **Retrying `DELETE /account` after a lost response.** When the retry arrives, the purge may already be complete and the account record gone. The retry must still authenticate and answer ok, or the phone stays in `awaitingServer` for good. There are two ways to do this:
   - Verify the signature against the public key sent in the request, and answer ok when no account exists.
   - Keep a short-lived tombstone that holds only the signing key.

   Fixture `delete-response-lost-after-purge` covers this case.
4. **Grants where the deleting account is the Viewer.** `canRead` checks only the owner's status. The design says the purge removes "grants" but not on which side. The fixtures do not assert either way, so decide whether `DELETE /account` also deletes grants made to the account.
5. **Test seams.** Inject the clock, and add a fault seam for the purge. Fixture replay needs them to set `now` and to trigger the `failMidPurge` and `dropResponse` faults.

Content from the linked sources was rephrased for compliance with licensing restrictions.
