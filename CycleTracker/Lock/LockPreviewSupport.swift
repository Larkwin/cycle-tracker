#if DEBUG
import CycleStore
import CycleTheme
import SwiftUI

/// Locks in known states for previews and render tests. In-memory secrets,
/// stub biometrics that answer "cancelled" (so nothing unlocks by itself), a
/// clock that only moves by hand, and a cheap hash. The passcode is "1234".
@MainActor
enum LockPreviewFixture {
    static let passcode = "1234"

    enum Scenario {
        case empty
        case partlyEntered
        case wrong
        case waiting
    }

    /// A lock with a passcode set, still unlocked.
    static func unlockedLock(biometrics: BiometricAvailability = .available(.faceID),
                             delays: EscalatingDelay = .standard,
                             clock: ManualLockClock = ManualLockClock()) async -> AppLock {
        let authenticator = StubBiometricAuthenticator(availability: biometrics, result: .success(enrollment: Data([1])))
        let lock = AppLock(secrets: InMemorySecretStore(), biometrics: authenticator, clock: clock,
                           hasher: PasscodeHasher(iterations: 1_000), delays: delays)
        try? await lock.setPasscode(passcode)
        if biometrics != .unavailable {
            _ = try? await lock.enableBiometrics(reason: "Preview")
        }
        authenticator.setResult(.cancelled)
        return lock
    }

    /// A lock screen model in `scenario`, with announcements dropped.
    static func lockScreenModel(_ scenario: Scenario,
                                biometrics: BiometricAvailability = .available(.faceID)) async -> LockScreenModel {
        let delays = scenario == .waiting ? EscalatingDelay(freeAttempts: 0, delays: [45]) : .standard
        let lock = await unlockedLock(biometrics: biometrics, delays: delays)
        lock.lock()
        let model = LockScreenModel(lock: lock, announce: { _ in })
        switch scenario {
        case .empty:
            break
        case .partlyEntered:
            model.enterDigit(1)
            model.enterDigit(2)
        case .wrong, .waiting:
            for digit in [9, 9, 9, 9] {
                model.enterDigit(digit)
            }
            await model.pendingWork?.value
        }
        return model
    }
}

/// Builds a lock screen model in a scenario, then shows `content` with it.
struct LockPreviewHost<Content: View>: View {
    let scenario: LockPreviewFixture.Scenario
    let biometrics: BiometricAvailability
    @ViewBuilder let content: (LockScreenModel) -> Content
    @State private var model: LockScreenModel?

    init(_ scenario: LockPreviewFixture.Scenario,
         biometrics: BiometricAvailability = .available(.faceID),
         @ViewBuilder content: @escaping (LockScreenModel) -> Content) {
        self.scenario = scenario
        self.biometrics = biometrics
        self.content = content
    }

    var body: some View {
        Group {
            if let model {
                content(model)
            } else {
                Color(Theme.default.palette.ground).ignoresSafeArea()
            }
        }
        .cycleTheme(.default)
        .task {
            model = await LockPreviewFixture.lockScreenModel(scenario, biometrics: biometrics)
        }
    }
}

/// Builds an unlocked lock, with or without a passcode, then shows `content`.
struct UnlockedLockPreviewHost<Content: View>: View {
    let hasPasscode: Bool
    @ViewBuilder let content: (AppLock) -> Content
    @State private var lock: AppLock?

    init(hasPasscode: Bool, @ViewBuilder content: @escaping (AppLock) -> Content) {
        self.hasPasscode = hasPasscode
        self.content = content
    }

    var body: some View {
        Group {
            if let lock {
                content(lock)
            } else {
                Color(Theme.default.palette.ground).ignoresSafeArea()
            }
        }
        .cycleTheme(.default)
        .task {
            if hasPasscode {
                lock = await LockPreviewFixture.unlockedLock(biometrics: .unavailable)
            } else {
                lock = AppLock(secrets: InMemorySecretStore(), biometrics: StubBiometricAuthenticator(),
                               clock: ManualLockClock(), hasher: PasscodeHasher(iterations: 1_000))
            }
        }
    }
}
#endif
