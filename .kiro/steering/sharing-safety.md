---
inclusion: fileMatch
fileMatchPattern: ["Packages/CycleCore/Sources/CycleCore/Projection.swift", "Packages/CycleCore/Sources/CycleCore/GrantLedger.swift", "Packages/CycleCore/Sources/CycleCore/InviteStateMachine.swift", "Packages/CycleCore/Sources/CycleCore/ShareCrypto.swift", "Packages/CycleStore/Sources/CycleStore/ShareProjection.swift", "CycleTracker/Circle/**", "CycleTracker/Viewer/**", "Services/sharing/src/**"]
---

# Sharing safety

The people a user shares with can be the ones best placed to misuse it. They can demand to see the phone, and they notice gaps. Refuge warns that cycle data can be used to monitor or coerce (docs/research/04-inclusive-design-and-sharing.md, section 5). So a Viewer learns what the owner chose to share, and nothing about the rest.

- **Four cases look the same to a Viewer (Req 8.10, 8.16):** a category switched off, nothing logged, being removed, and paused sharing. The research's point is that gaps alone give withheld data away. The app has no sharing pause yet; one added later must look the same too.
  - `project` fills all seven slots, and a withheld slot is `.empty`, exactly like an empty one. `ShareCrypto` pads to 4 KiB buckets, so the two seal to the same size (Property 21).
  - A read the Viewer may not make answers `204` with no body, like nothing uploaded.
  - Before: "Sam isn't sharing bleed days with you." After: the same empty card as when nothing is shared.
- **Removal sends no notice (Req 8.16).** No push, email, message or "removed" state. `GrantEffect`'s one case is a data-changed signal with no content (Property 27). The research's model is Apple Safety Check's silent revoke.
- **Every category starts off for a new person (Req 8.6).** Each share needs its own consent (docs/research/03-privacy.md, "Do's and don'ts").
- **Never nudge the user to share more.** No prompts, badges or empty states suggesting more people or categories (section 5).
- **The preview is exactly what's uploaded (Req 8.8, Property 22).** The user agrees to what the preview shows. The preview and the outbox both build through `ShareProjection.snapshot(categories:in:today:)`; never build a preview another way.
- **Viewers can never edit (Req 8.11, Property 29).** No Viewer screen writes to another person's log, and the service takes uploads only from the grant's owner (`notOwner`).
