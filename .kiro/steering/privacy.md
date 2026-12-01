---
inclusion: always
---

# Privacy

The failures in docs/research/03-privacy.md ("Track record") came through third-party code or untrue claims. Flo's health data reached Facebook's and Google's analytics, Maya called Facebook at launch before consent, and Stardust advertised end-to-end encryption while sending phone numbers to Mixpanel.

## No third parties

- No analytics, crash reporting, attribution or ad SDKs, CDN fonts, remote images, web views or in-app browsers (Req 9.3). This is the research's own list ("Do's and don'ts"), drawn from those cases.
- The Sharing Service is the only host. `NetworkAllowListTests` fails on a web address in source, a request outside `SyncClient`, or a linked analytics or crash-reporting library.

## Nothing readable leaves the phone

- Log data leaves only sealed (Req 9.2). The one exception is an export the user starts (Req 9.6).
- Never log health data, on the phone or in the service: no entries, notes, dates, names, pronouns, the user's word, snapshots, keys or invite codes. Phone logs travel in sysdiagnose reports, and the service's sit in CloudWatch. Log the kind of error, as `handler.ts` does.

```swift
// Before
logger.error("Couldn't save note \(noteText) for \(day)")
// After
logger.error("Save failed: \(String(describing: type(of: error)), privacy: .public)")
```

- Keychain items are `ThisDeviceOnly`, so keys never reach iCloud Keychain or another phone through a backup. That is what makes the privacy summary's "can't be recovered" true (Req 9.9; docs/security-model.md).

## The repo goes public

- Add signing certificates (`.p12`) and App Store Connect API keys (`.p8`) to product.md's never-commit list. History stays readable once the repo opens, so a committed secret must be rotated, not just deleted.

## In what the user reads

- Never say "anonymous" (product.md's "anonymous device key pair" is team shorthand). The service still sees account ids, timing and bucketed sizes, and Stardust shows what a loose claim costs.
- Don't promise that removing someone erases what they've seen. Their app deletes its copy at the next sync, but a screenshot keeps it (03-privacy.md, "Do's and don'ts").
  - Before: "Remove Sam and erase everything they've seen."
  - After: "They lose access the next time their app checks in. They aren't told." (`personRemoveConfirmBody`)
