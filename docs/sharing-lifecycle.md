# Sharing in the running app

How sharing runs on the phone, from an owner's invite to a Viewer losing access. It covers which type does each step, what each screen shows, every timer and trigger, and what keeps running while the app is locked. It is for developers changing the sharing code.

The wire protocol, the cryptography and the reasons behind them are in [design.md](../.kiro/specs/we-want-to-build-an/design.md): "Invite flow", "Revocation and offline Viewers", "Delete everything", "Viewer-only mode", "Viewer reminders" and "Sharing Service API". This doc links to those sections rather than repeating them.

As built on 28 November 2026.

## Who does what

| Type | Package | Job |
|---|---|---|
| `AppComposition` | CycleFeatures | Takes invite links, chooses the app mode, starts and stops each session's services. |
| `SharingSession` | CycleFeatures | One per open session. Builds and runs the sharing services. Every screen reaches sharing through it (`CircleSharing`, `RecipientSharing`). |
| `CircleViewModel` | CycleFeatures | The owner's Circle, Add a person, the invite screen, the approval card, remove and stop all. |
| `RecipientInviteViewModel` | CycleFeatures | The recipient's code, name and waiting screens. |
| `SharedWithMeViewModel`, `ViewerSyncEngine` | CycleFeatures | The Viewer's cards and their 15-second poll. |
| `ShareUploadCoordinator` | CycleFeatures | Decides when to fill and flush the owner's outbox. |
| `BackgroundShareSync` | CycleFeatures | The background refresh task. |
| `ViewerReminderScheduler` | CycleFeatures | The Viewer's "expected soon" reminders. |
| `SyncClient` | CycleStore | Every call to the Sharing Service. |
| `InviteSecrets` | CycleStore | Invite tokens, codes and `invite_local` rows. `apply(_:to:)` is the one place the invite secret rules live. |
| `GrantKeyCheck` | CycleStore | The recipient's check of `grantKeyMac` before it stores a grant key. |
| `ViewerStore` | CycleStore | The Viewer's connections and cached copies. |
| `Outbox` | CycleStore | The owner's persisted upload jobs, sealing and `seq`. |

## The lifecycle, step by step

### 1. The owner creates an invite

- **Screen:** Circle, then Add a person: a label and the category switches, all off at first (`CircleDraft`).
- **"Create invite":** `CircleViewModel.createInvite()` adds the person to the log first (`LogStore.addCircleMember`, status `invited`), so trying again never adds them twice.
- **The call:** `SharingSession.createInvite(for:)`, then `SyncClient.createInvite(for:)`:
  - `SyncClient.ensureAccount()` makes the identity keys on the first share, then sends `POST /accounts` once per `SyncClient`, so usually once per launch (sessions are rebuilt on a mode change). A repeat is a no-op on the service.
  - The invite id, token and code are stored with `InviteSecrets.addOwnerInvite` before anything is sent.
  - Then `POST /invites`.
- **Screen:** the Invite screen shows the link (`https://<host>/i#<invite id>.<token>`) and the code ("K7QM-2XRD"), from `CircleInvite`. The person's row says "Invited · waiting for them to accept".
- **If `POST /invites` fails:** "The invite wasn't sent. Check your connection, then try again." "Try again" is `CircleViewModel.sendInvite(for:)`, which resends the stored invite with `SyncClient.sendCreate(_:)`.

### 2. The recipient opens the link

- `.onOpenURL` hands the link to `AppComposition.openInviteLink(_:)`. It keeps a link only when `InviteLink` reads it for this build's host. The link waits in memory as `pendingInviteLink` and is never logged.
- Once a session is open, `InviteSecrets.addRecipientInvite` stores the token, and `AppComposition.recipientInvite` routes to the recipient's screens.
- Where the screens show:
  - **A phone with nothing else on it** (no saved app mode): the app switches to viewer-only mode without saving it. During onboarding, the onboarding session stops and a viewer-only session takes its place on the same database (`AppComposition.handlePendingInviteLink()`).
  - **Viewer-only mode**, saved or not: the invite takes the whole screen (`ViewerOnlyRootView`). Close is offered only once the mode is saved.
  - **Tracker mode:** a sheet over the tabs.
- A link to this phone's own invite is ignored.
- If the Keychain can't be written (the phone is locked), the link stays pending and is stored when the app next becomes active.
- After a relaunch:
  - **Viewer-only mode:** the invite in progress shows again.
  - **Tracker mode:** it does not show again. Opening the link again shows it (`InviteSecretsError.alreadyOpen`), and the poll at app open still moves it on.
- **Screen:** "Enter the code".

### 3. The recipient redeems

- **Screens:** the code (`RecipientInviteCode`, 8 symbols), then "What name should they see?" (`ViewerDisplayName`: at most 40 characters and 1,020 bytes).
- `RecipientInviteViewModel.send()`:
  1. `SharingSession.storeCode(_:displayName:for:)` stores the code and name with the invite first.
  2. `SharingSession.redeem(_:displayName:)` calls `SyncClient.redeem(_:displayName:)`: `ensureAccount()`, then `POST /invites/{id}/redeem`.
- **Outcomes:**
  - **`204`:** `InviteSecrets.markRedeemAccepted`. Screen: "Waiting for them to approve you", with "Your check code" (four digits).
  - **The generic invite error:** "This invite can't be used". The invite secrets are deleted.
  - **Not reached:** the screen waits anyway and says "Couldn't reach the server. The app keeps trying while this screen is open, and each time the app opens." Every later poll goes through `SyncClient.resumeRecipientInvite(_:)`, which sends the redeem again, rather than polling, until one is accepted.
- **The waiting screen polls:** `RecipientInviteViewModel.watch()` calls `SharingSession.watch(_:)`, which wraps `SyncClient.watchInvite(_:)`. It polls every 5 seconds while the screen is open and the app is active, until a final answer.
- **After the owner rejects a bind:** the next poll gets the generic invite error, and the screen shows "Couldn't connect yet". The token stays, the entered code goes, and the name is offered again.

### 4. The owner sees the bind

- **Polls:** the Circle tab every 5 seconds, the invite screen every 2 seconds, and once at app open. The tab and the invite screen go through `SharingSession.poll(_:)`, which calls `SyncClient.pollInvite(_:)` and then `pollOwnerInvite(_:)`. The poll at app open is `SharingSession.openApp()`, which calls `SyncClient.pollOpenInvites()`.
- **A `bound` invite:** the owner's phone checks `bindMac` and opens the sealed name with its invite keys.
  - **Pass (`awaitingApproval`):** the approval card shows at the top of the Circle and of the invite screen. It says "{label} accepted your invite" and "They chose the name {name}. Check their screen shows the same code before you approve.", with Approve and Decline. The row says "Accepted · waiting for you to approve".
  - **Fail (`bindFailedCheck`):** "Couldn't confirm this person", with Reject.
- `CircleViewModel.pollOnce()` skips invites that weren't sent and invites waiting for the owner.
- A pass that starts while another runs does nothing, so the tab and the invite screen never poll one invite twice at once.

### 5. The owner approves, declines or rejects

**Approve:** `CircleViewModel.approve(_:)`.

1. It reuses the stored grant id when the member's `grantBindMac` matches this bind, and otherwise makes a new one. The member is stored as `bound` with that id before anything is sent (`LogStore.setCircleMemberState`). A retry after a lost answer is then an exact repeat.
2. `SyncClient.approve(_:grantID:owner:)`:
   - sends any pending stop all sharing first;
   - makes or reuses the grant key and wraps it to the recipient's key;
   - computes `grantKeyMac`;
   - seals an all-empty first copy at the next `seq` (`Outbox.nextSeq`);
   - sends `POST /invites/{id}/approve`.
3. On `204`:
   - the member becomes `active`;
   - `SharingSession.flushUploads()` calls `ShareUploadCoordinator.flushNow()`;
   - the coordinator sees the new active grant (reason `shareStarted`) and enqueues it;
   - the `Outbox` seals the full snapshot and sends `PUT /grants/{id}/snapshot`.

| Approve gets | What happens |
|---|---|
| `204` | Active, and the first full copy goes out at once. |
| The generic invite error | The grant is cleared and the invite has ended: "Make a new invite". |
| `409 duplicateId` | The grant is cleared, so the next tap makes a new id. |
| Anything else | The grant is kept, so trying again sends the same id. "Couldn't do that right now. Check your connection and try again." |

- **A lost answer:** if a later poll finds the invite `active`, `CircleViewModel` makes the member active with the stored grant, ends the invite secrets and flushes the uploads.
- **Decline:** `CircleViewModel.decline(_:)` sends `DELETE /invites/{id}`. The invite ends at once; the person stays, so the owner can make a new invite.
- **Reject:** `CircleViewModel.reject(_:)` sends `POST /invites/{id}/reject` with the `bindMac` that failed the check. The card goes back to waiting, and the next poll decides. After the third rejected bind the invite is dead: "This invite can't be used any more. Add {label} again to make a new one."

### 6. The recipient connects

1. Its next poll, from the waiting screen or at app open, finds the invite `active`.
2. `SyncClient.pollRecipientInvite(_:)` hands it to `GrantKeyCheck.run`, which:
   - checks `grantKeyMac`;
   - unwraps the grant key;
   - calls `ViewerStore.addConnection(grantID:grantKey:)`;
   - ends the invite secrets.
3. The result `.connected` goes to `SharingSession`, which records it and calls `onConnectionAdded`.
4. `AppComposition` clears `recipientInvite`, so the screen closes. In viewer-only mode it also saves `.viewerOnly` as the app mode (`ViewerOnlySession.saveMode()`).

- A failed check shows "This invite can't be used", and nothing is stored.
- The recipient has 30 days after approval to collect the grant (design.md, "Error Handling").

### 7. The Viewer reads

- **Where:**
  - **Viewer-only mode:** "Shared with me" is the only screen.
  - **Tracker mode:** a row at the bottom of the Circle ("Alex shares with you") opens it. The row reads the stored connections only (`CircleSharing.sharedWithMeOwners()`) and fetches nothing.
- **`SharedWithMeViewModel.run()`**, while the screen is open and the app is active:
  1. Every card goes to `.checking`: "Checking for changes…".
  2. A sync starts as soon as a network path is reported.
  3. Then a sync every 15 seconds while online.
- **A sync:** `ViewerSyncEngine.syncAll()` fetches every connection in parallel with `GET /grants/{id}/snapshot` and `If-None-Match`, and hands each answer to `ViewerStore.apply(_:to:at:)`.
- **No network path:** "You're offline. This is what {name} last shared.", with the time of the last sync.
- **Path back:** a round still in flight is cancelled, every card goes back to checking, and a sync starts at once.
- **Pull to refresh:** `SharedWithMeViewModel.refresh()`. It does nothing while offline.
- **Owner-side changes:** a category switch is a `LogStore` write. The coordinator, which follows the store, uploads it. `CircleViewModel` never calls an upload itself.

### 8. The owner removes a person

- `CircleViewModel.remove(_:)`:
  1. **A person with a grant:** `SharingSession.removeGrant(_:)` sends `DELETE /grants/{id}` first. If it fails, the screen says "Couldn't do that right now…" and nothing changes, so nobody keeps access while this phone shows them as removed.
  2. Their open invites are declined and forgotten, `LogStore.removeCircleMember` removes them, and the grant key is deleted.
- **Someone only invited** goes at once. The invite is declined if the service can be reached, and forgotten on this phone either way.
- The `Outbox` drops any job for a grant that no active member holds.
- Nobody is told.

### 9. The owner stops all sharing

- `CircleViewModel.stopAllSharing()`, after "Stop sharing with everyone?".
- **No one holds a grant:** no `DELETE /grants` is sent. Each open invite that was sent is declined (`DELETE /invites/{id}`, whatever it answers), then forgotten, and the people are removed. Open invites are declined the same way when people do hold grants.
- **Otherwise:** `SyncClient.stopAllSharing()` stores `settings.stop_all_pending_since`, then sends `DELETE /grants`, and clears the mark on `204`.
  - **The send fails but the mark was stored:** everyone is still removed on this phone. The Circle says "Sharing hasn't stopped yet because the app couldn't reach our server. It stops for everyone the next time the app is open and online."
  - **The mark couldn't be stored:** nobody is removed.
- **A pending stop all is sent again by:**
  - `SharingSession.openApp()`, at each session start;
  - every `CircleViewModel.pollOnce()` pass;
  - the start of every `SyncClient.approve(_:grantID:owner:)`.
- The background task does not send it.

### 10. What a removed Viewer sees

- The next sync gets `204` with no body (the empty result).
- `ViewerStore` applies `.empty`: it deletes the cached blob and the grant key, and forgets the connection's `viewer_reminder` row. The next `ViewerReminderScheduler` pass removes any pending reminder for it.
- The card stays under the owner's last known name and word, showing "Nothing to show right now.". It is the same card as a category switched off or nothing logged (`SharedWithMeCard.showsNothing`). Stop all sharing looks the same to every Viewer.
- For the reasons, see design.md, "Revocation and offline Viewers" (Req 8.16).
- When the owner deletes everything, Viewers keep the last copy until the server step `DELETE /account` succeeds, then see the same empty card (design.md, "Delete everything").
- See "Known gaps" below for what this leaves open.

### Other paths

| Action | Who | What happens |
|---|---|---|
| "Remove this invite" | Recipient | `AppComposition.removeRecipientInvite()` deletes the invite through `InviteSecrets.apply(.removedByRecipient, to:)` and does not contact the service. On a phone with nothing else on it, the app returns to the start screen a new install shows. |
| Close | Recipient | `AppComposition.dismissRecipientInvite()` hides the invite where there is something else to show. It stays stored. |
| "Start tracking" | Viewer-only user | `AppComposition.startTracking()` saves `.tracker` and leaves viewer-only mode for onboarding, or the tabs if onboarding finished before. The connections stay and show under the Circle's row. |

## The rule for polls

Screens poll through `SharingSession.poll(_:)` and `SharingSession.watch(_:)`, never through `SyncClient` directly.

- `SharingSession` records every result in `inviteStatuses`. The Circle reads that before its own first poll answers.
- A `.recipient(.connected)` result calls `onConnectionAdded`, which closes the invite screen and, in viewer-only mode, saves the app mode.
- A poll that bypasses the session connects the phone but never saves the mode, so the next launch shows the start screen.

## How the objects talk

design.md's "Invite flow" diagram shows the protocol. This one shows which objects on each phone take part.

```mermaid
sequenceDiagram
  participant CV as CircleViewModel
  participant OC as Owner SharingSession and SyncClient
  participant UP as ShareUploadCoordinator and Outbox
  participant S as Sharing Service
  participant RC as Recipient SharingSession and SyncClient
  participant VS as ViewerStore
  participant AC as AppComposition (recipient)
  CV->>CV: LogStore.addCircleMember (invited)
  CV->>OC: createInvite(for:)
  OC->>S: POST /accounts (once per SyncClient), then POST /invites
  Note over AC: link opened, InviteSecrets.addRecipientInvite
  RC->>S: POST /invites/{id}/redeem (code and name stored first)
  loop Waiting screen, every 5 s
    RC->>S: GET /invites/{id}
  end
  loop Circle tab every 5 s, invite screen every 2 s
    CV->>OC: poll(_:)
    OC->>S: GET /invites/{id}
  end
  S-->>OC: bound
  OC-->>CV: awaitingApproval (bindMac and name checked)
  CV->>CV: LogStore.setCircleMemberState (bound, grant id)
  CV->>OC: approve(_:grantID:owner:)
  OC->>S: POST /invites/{id}/approve with an all-empty first copy
  CV->>CV: LogStore.setCircleMemberState (active)
  CV->>UP: flushUploads()
  UP->>S: PUT /grants/{id}/snapshot (full copy)
  RC->>S: GET /invites/{id}
  S-->>RC: active
  RC->>VS: GrantKeyCheck.run, then addConnection
  RC->>AC: onConnectionAdded (close screen, save viewerOnly)
  loop Shared with me open, every 15 s
    VS->>S: GET /grants/{id}/snapshot via ViewerSyncEngine
  end
```

## Timers and triggers

### Polls and timers

| What | Cadence | Runs while | Where |
|---|---|---|---|
| The owner's invite screen | Every 2 s, the first at once | The screen is open and the app is active | `CircleViewModel.inviteScreenPollInterval`, `CircleViewModel.watchInvites(every:)`, `CircleInviteScreen` |
| The Circle tab | Every 5 s, the first at once | The Circle tab is selected and the app is active | `SyncClient.invitePollInterval`, `CircleViewModel.watchInvites(every:)`, `TrackerRootView` (`isWatching`) |
| The recipient's waiting screen | Every 5 s, the first at once, until a final answer | Waiting, and the app is active | `SyncClient.watchInvite(_:)` through `SharingSession.watch(_:)`, `RecipientInviteScreen` |
| Work at app open | Once: any pending stop all, then each open invite | Each time a session's services start | `SharingSession.openApp()` |
| "Shared with me" | At the first path report, then every 15 s while online, and at once when the path returns | The screen is open and the app is active | `SharedWithMeViewModel.pollInterval`, `SharedWithMeScreen` |
| Viewer reminders' sync | Connections with a reminder on, synced without showing anything | At session start and each time the app becomes active | `ViewerReminderScheduler.refresh()` |
| Background task | iOS decides, no earlier than 15 min after scheduling | See below | `BackgroundShareSync.earliestInterval` |
| Upload retry | About 2, 4, 8 s and so on, at most 5 min, each wait cut by up to half at random | Online only | `OutboxBackoff` (`DeleteBackoff.standard`), `ShareUploadCoordinator.drive()` |
| Delete everything's server step | The same backoff | Until it succeeds | `DeleteExecutor`, `DeleteBackoff` |
| Request timeout | 30 s | Every request | `SharingServiceConfiguration.makeSession(protocolClasses:timeout:)` |

Nothing polls the Circle or the invites in the background. There is no push.

### The background task

- **Registration:** `CycleTrackerApp.init()` registers it with `BackgroundShareSync.register(identifier:)`, before launch ends. The identifier is `<bundle id>.share-sync` (`BackgroundShareSync.taskIdentifier(bundleIdentifier:)`). It is a `BGAppRefreshTaskRequest`.
- **Scheduling:** `AppComposition.sceneEnteredBackground()` asks for a run, and each run asks for the next one before it starts its work. iOS refuses requests in the simulator.
- **`BackgroundShareSync.perform()`:**
  - While protected data is unavailable (the phone is locked) it does nothing and reports failure.
  - Otherwise it runs, at the same time, `ShareUploadCoordinator.performBackgroundSync()` (tracker mode) and `ViewerSyncEngine.syncAll()` (both modes).
  - Then it awaits `ViewerReminderScheduler.replan()`, so a revocation the check found removes its reminder before iOS suspends the app.
- **Participants:** `SharingSession.start()` sets them and `SharingSession.stop()` clears them. A run with no session open finds none.

### What triggers an owner upload

`ShareUploadCoordinator` decides. It flushes:

- after each value the store emits, when the projection changed and the device is online;
- when the network path becomes satisfied;
- when the app becomes active (`AppComposition.sceneBecameActive()` calls `ShareUploadCoordinator.refresh()`);
- on the system's time zone, clock and day change notifications;
- when protected data becomes available after the phone is unlocked (`ShareUploadCoordinator.defaultRefreshNotifications`);
- right after an approve, and after a poll finds an approve went through (`ShareUploadCoordinator.flushNow()`);
- in the background task.

Flushing rules:

- One flush runs at a time. A trigger during a flush asks for one more pass.
- A pass with a retryable failure waits out the backoff while online. Offline, the next satisfied path retries instead.
- A pass that found protected data unavailable is not retried on a timer. The next trigger after unlock flushes.

### Change detection by digest

- For each store value, and with a fresh "today", `ShareChangeDetector.changes(in:today:)` builds every active member's snapshot (`ShareProjection.snapshot`) and compares its digest with the last one seen.
- Only grants whose view changed get a job. The reason is one of `shareStarted`, `categoriesChanged`, `trackersChanged`, `ownerDisplayChanged`, `logChanged` or `dayChanged`.
- So a private note, or a change in a category nobody sees, uploads nothing and reveals no upload time to the service.
- After a relaunch the detector starts from `Outbox.uploadedDigests()`, the digests of the last accepted uploads. An unchanged view is not uploaded again, and a change whose job was never written is still found.
- If a job can't be written, the detector forgets those grants (`ShareChangeDetector.forget(_:)`), so the next value reports them again.
- Jobs are coalesced per grant, and each flush seals the log as it is then (`Outbox`, CycleStore).

## What runs while the app is locked

There are two locks:

- the **app lock**, the app's own passcode (`AppLock`);
- the **phone lock**, when iOS makes protected data unavailable.

### The app lock

| Keeps running | Torn down when the app lock shuts |
|---|---|
| `AppSession` and `ViewerOnlySession` hold services with no screen state. | Everything built in an `UnlockedScope`'s `make`: `OnboardingViewModel`, `TrackerModels` and `ViewerOnlyModels`. |
| `ReminderCoordinator.run()`, in tracker mode and onboarding. | So the Circle's polls stop, and so do the shared `LogViewModel` and every screen built from those models. |
| Everything `SharingSession.start()` starts: `ShareUploadCoordinator.run()`, `ViewerReminderScheduler.run()` and the work at app open. | The daily entry, Settings, "Shared with me" in tracker mode and the recipient's screens are made on demand from those models and held under the lock gate, so they go too. |
| The background task's participants. | |

- Each unlock builds fresh models.
- "Shared with me" then starts again with every card checking.

### The phone lock

Every secret uses a `WhenUnlockedThisDeviceOnly` Keychain class. See [security-model.md](security-model.md) for the Keychain side. On the sharing side:

- **Launch while the phone is locked:** `StoreBootstrap.open()` throws, and the app shows a neutral retry screen (`AppPhase.unavailable`). It tries again when the scene becomes active.
- **Uploads:** `Outbox.flush()` stops at once while `ProtectedDataAvailability` says no, and keeps every job.
- **Background task:** `BackgroundShareSync.perform()` returns at once.
- **After unlock:** `UIApplication.protectedDataDidBecomeAvailableNotification` makes the upload coordinator look again and flush.

## Known gaps

### What a removed Viewer sees

Today's behaviour follows Req 8.16. Whether to change it is an open decision for the team: see [end-of-cycle-checks.md](end-of-cycle-checks.md), "What a removed Viewer sees". As built:

- **The dead connection is still fetched.** `ViewerSyncEngine.syncAll()` fetches every connection, so a removed connection is fetched on every 15-second poll and every background run, and gets the empty result each time.
- **Inviting the same Viewer again makes a second card.** `ViewerStore.addConnection(grantID:grantKey:)` rejects only a grant id it already holds. A new invite gives a new grant, so the Viewer has a new card next to the old, empty one.
- **No screen calls `ViewerStore.removeConnection(_:)`**, so the Viewer can't remove the empty card. design.md, "Revocation and offline Viewers", says they can.
- **The one-minute target (Req 8.9) holds only while "Shared with me" is open** with the app active. Otherwise the copy clears:
  - when "Shared with me" is next opened, where cards start in the checking state;
  - at the sync when the app becomes active, for connections with a reminder on only;
  - in a background run, whenever iOS allows one.

### Delete everything doesn't retry when the network returns

- These comments say the app root should also call `retryNow()` when the network path comes back:
  - the `DeleteExecutor` doc comment and `DeleteExecutor.retryNow()`;
  - `DeleteProgressViewModel.appBecameActive()`;
  - `SettingsDeleteProgressScreen` (CycleTracker/Settings/SettingsDeleteProgressView.swift).
- Nothing does.
- The delete progress screen retries when the app becomes active and on "Try again". Otherwise the server step waits out its current backoff, up to 5 minutes, after the phone is back online.
