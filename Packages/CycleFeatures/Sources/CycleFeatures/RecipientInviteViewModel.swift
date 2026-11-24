import CycleCore
import CycleStore
import Foundation
import Observation

// RecipientInviteViewModel: the recipient's side of an invite (task 8.9;
// design.md, "Invite flow", "Viewer-only mode", "Invite secrets" and Error
// Handling; Req 8.4, 8.17, 8.18).
//
// Steps
// - Code entry: the 8-character code from the person who invited them. After
//   a rejected bind the same screen says "Couldn't connect yet" and asks for
//   the code again. It never says the code was wrong: a decline or an expiry
//   gives the same answer, and the phone cannot tell them apart.
// - Display name: what the owner sees before approving. At most 40
//   characters and never more than the 1,020 bytes of UTF-8 a sealed name
//   holds; the field stops taking input at either limit, and spaces at either
//   end are trimmed before it is sent.
// - Waiting for approval: the check code both phones show, while
//   `watch()` polls `GET /invites/{id}` every 5 seconds through the sharing
//   session. A first connection reaches the app composition there, which
//   saves the app mode and closes this screen.
// - "This invite can't be used": a redeem got the generic invite error, or
//   the grant key check failed. The invite's secrets are already deleted.
//
// Sending
// - The code and the name are stored with the invite (`InviteSecrets`) before
//   the redeem is sent, so a redeem that never reached the service is sent
//   again by the waiting screen's polls and at the next app open. Its answer
//   decides the screen: accepted waits, the generic invite error is "This
//   invite can't be used". When it doesn't reach the service, the screen
//   waits anyway and says the app keeps trying.
// - After "Couldn't connect yet" the token stays and the entered code is
//   gone; the name chosen before is offered again.
//
// "Remove this invite" and Close belong to the app composition
// (`removeRecipientInvite()`, `dismissRecipientInvite()`), which the screens
// call directly.

/// What the recipient's screens need from sharing. `SharingSession` in the app.
@MainActor
public protocol RecipientSharing: AnyObject {
    /// What the poll at app open, and any poll since, found.
    var inviteStatuses: [UUID: InvitePollResult] { get }
    /// The `invite_local` row, or nil when the invite is no longer open.
    func openInvite(_ inviteID: UUID) throws -> OpenInvite?
    func inviteSecret(_ inviteID: UUID) throws -> InviteSecret?
    /// Stores the entered code and the chosen name with the invite.
    func storeCode(_ code: String, displayName: String, for inviteID: UUID) throws
    func redeem(_ inviteID: UUID, displayName: String) async throws -> RedeemOutcome
    /// The four digits this phone shows, once it has identity keys.
    func checkCode(for inviteID: UUID) throws -> String?
    /// Polls now and every 5 seconds until a final result.
    func watch(_ inviteID: UUID) -> AsyncStream<Result<InvitePollResult, any Error>>
}

/// The invite code as the recipient types it.
public enum RecipientInviteCode {
    public static let length = 8

    /// What the field shows for `typed`: upper case, only the invite
    /// alphabet's symbols, at most 8 of them, with a hyphen after the fourth.
    /// "k7qm 2xrd" becomes "K7QM-2XRD".
    public static func formatted(_ typed: String) -> String {
        let alphabet = Set(InviteSecrets.codeAlphabet)
        let symbols = typed.uppercased().filter(alphabet.contains).prefix(length)
        guard symbols.count > 4 else { return String(symbols) }
        return String(symbols.prefix(4)) + "-" + String(symbols.dropFirst(4))
    }

    /// All 8 symbols are there.
    public static func isComplete(_ formatted: String) -> Bool {
        formatted.filter { $0 != "-" }.count == length
    }
}

/// The display name's limits (docs/end-of-cycle-checks.md, "No limit on the
/// display name's length").
public enum ViewerDisplayName {
    public static let maximumCharacters = 40
    /// A sealed name is at most four 256-byte buckets, less the 4-byte length
    /// that goes with it: 1,020 bytes of UTF-8.
    public static let maximumBytes = 4 * ShareCrypto.nameBucketSize - 4

    /// `typed` cut to fit both limits, so the field stops taking input at
    /// either one.
    public static func limited(_ typed: String) -> String {
        var name = String(typed.prefix(maximumCharacters))
        while name.utf8.count > maximumBytes { name.removeLast() }
        return name
    }

    /// What is sent: spaces at either end trimmed.
    public static func trimmed(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// One step of the recipient's screens.
public enum RecipientInviteStep: Hashable, Sendable {
    /// "Enter the code", or "Couldn't connect yet" after a rejected bind.
    case enterCode(couldNotConnect: Bool)
    case chooseName
    /// "Waiting for them to approve you", with the check code.
    case waiting(checkCode: String?)
    /// "This invite can't be used".
    case unusable
    /// Connected: the app composition closes the screen.
    case connected
}

/// The recipient's screens' state. See the file header.
@MainActor
@Observable
public final class RecipientInviteViewModel {
    public let inviteID: UUID
    public private(set) var step: RecipientInviteStep = .enterCode(couldNotConnect: false)
    /// The code as the field shows it, "K7QM-2XRD".
    public private(set) var code = ""
    public private(set) var name = ""
    /// True while the redeem is being sent.
    public private(set) var isSending = false
    /// The last attempt to reach the service failed. The screen says the app
    /// keeps trying.
    public private(set) var notReached = false
    /// The code and name could not be stored, or the service refused the
    /// request: "Couldn't do that right now…".
    public private(set) var failed = false

    private let sharing: any RecipientSharing

    /// Reads the invite's stored state at once, so the first screen is the
    /// right one: code entry, the name, or waiting.
    public init(inviteID: UUID, sharing: any RecipientSharing) {
        self.inviteID = inviteID
        self.sharing = sharing
        load()
    }

    public var canContinueWithCode: Bool { RecipientInviteCode.isComplete(code) }
    public var canSend: Bool { !ViewerDisplayName.trimmed(name).isEmpty && !isSending }
    public var isWaiting: Bool {
        if case .waiting = step { true } else { false }
    }

    // MARK: Code and name

    public func editCode(_ typed: String) {
        let next = RecipientInviteCode.formatted(typed)
        if next != code { code = next }
    }

    /// "Continue" on code entry.
    public func continueWithCode() {
        guard canContinueWithCode else { return }
        failed = false
        step = .chooseName
    }

    /// Back from the name to the code.
    public func backToCode() {
        guard step == .chooseName else { return }
        step = .enterCode(couldNotConnect: hadCouldNotConnect)
    }

    public func editName(_ typed: String) {
        let next = ViewerDisplayName.limited(typed)
        if next != name { name = next }
    }

    /// "Continue" on the name: stores the code and the name, then redeems.
    public func send() async {
        guard step == .chooseName, canSend, canContinueWithCode else { return }
        isSending = true
        defer { isSending = false }
        failed = false
        let displayName = ViewerDisplayName.trimmed(name)
        name = displayName
        do {
            try sharing.storeCode(code, displayName: displayName, for: inviteID)
        } catch {
            failed = true
            return
        }
        do {
            switch try await sharing.redeem(inviteID, displayName: displayName) {
            case .accepted(let checkCode):
                notReached = false
                step = .waiting(checkCode: checkCode)
            case .unusable:
                step = .unusable
            }
        } catch SyncClientError.inviteNotOpen {
            step = .unusable
        } catch let error as SyncClientError where !error.isRetryable {
            // Refused for another reason. The code and name stay stored, so
            // the next app open tries again.
            failed = true
        } catch {
            // Never reached the service. Stored, so the waiting screen's polls
            // send it again.
            notReached = true
            step = .waiting(checkCode: try? sharing.checkCode(for: inviteID))
        }
    }

    // MARK: Waiting (Req 8.18)

    /// Polls while the waiting screen is open, until a final answer or until
    /// the calling task is cancelled. Run it with `.task(id:)` while
    /// `isWaiting` and the app is active.
    public func watch() async {
        guard isWaiting else { return }
        for await result in sharing.watch(inviteID) {
            switch result {
            case .success(.recipient(let status)):
                apply(status)
            case .success(.owner):
                break
            case .failure(SyncClientError.inviteNotOpen):
                step = .unusable
            case .failure:
                notReached = true
            }
            guard isWaiting else { return }
        }
    }

    // MARK: State

    /// Code entry after a rejected bind: the code was dropped, and the name
    /// sent with it is still stored.
    private var hadCouldNotConnect = false

    private func load() {
        guard let invite = try? sharing.openInvite(inviteID), invite.role == .recipient else {
            // Gone: connected, or the redeem or the grant key check ended it.
            if case .recipient(.connected)? = sharing.inviteStatuses[inviteID] {
                step = .connected
            } else {
                step = .unusable
            }
            return
        }
        let secret = try? sharing.inviteSecret(inviteID)
        name = secret?.displayName ?? ""
        if let stored = secret?.code {
            code = RecipientInviteCode.formatted(stored)
            if secret?.displayName == nil {
                step = .chooseName
            } else {
                step = .waiting(checkCode: try? sharing.checkCode(for: inviteID))
            }
        } else {
            hadCouldNotConnect = secret?.displayName != nil
                || sharing.inviteStatuses[inviteID] == .recipient(.couldNotConnectYet)
            step = .enterCode(couldNotConnect: hadCouldNotConnect)
        }
    }

    private func apply(_ status: RecipientInviteStatus) {
        switch status {
        case .waitingForApproval:
            notReached = false
            if case .waiting(nil) = step { step = .waiting(checkCode: try? sharing.checkCode(for: inviteID)) }
        case .connected:
            step = .connected
        case .unusable:
            step = .unusable
        case .couldNotConnectYet:
            // The token stays and the entered code is gone; the name is
            // offered again.
            notReached = false
            code = ""
            hadCouldNotConnect = true
            step = .enterCode(couldNotConnect: true)
        case .awaitingCode:
            code = ""
            step = .enterCode(couldNotConnect: hadCouldNotConnect)
        }
    }
}
