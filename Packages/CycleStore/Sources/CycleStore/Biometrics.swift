import Foundation
import LocalAuthentication

// Face ID, Touch ID or Optic ID as a quicker way to unlock (Req 9.4), behind a
// small protocol so `AppLock` can be tested without the hardware.
//
// Only the biometrics-only policy is used. The device-passcode policy would let
// anyone who knows the phone's passcode open the app, which the app lock exists
// to prevent.
//
// The device's enrolment state (the "domain state") is captured when the user
// turns biometrics on, and compared on every biometric unlock. If faces or
// fingers were added or removed since, `AppLock` refuses the unlock, turns
// biometrics off and asks for the passcode (design.md, error handling:
// "Biometrics change or are unavailable"). This stops someone who knows the
// phone's passcode from enrolling their own face to open the app. Apple warns
// the state can also change across a major iOS update; the cost is one
// passcode entry and turning biometrics back on.

/// The kind of biometrics the device offers.
public enum BiometryKind: Sendable, Equatable {
    case touchID
    case faceID
    case opticID
}

public enum BiometricAvailability: Sendable, Equatable {
    case available(BiometryKind)
    /// No hardware, nothing enrolled, or locked out after failed matches.
    case unavailable
}

/// The result of one biometric prompt.
public enum BiometricAuthResult: Sendable, Equatable {
    /// Matched. `enrollment` is the device's enrolment state at that moment.
    case success(enrollment: Data?)
    /// Did not match.
    case failed
    /// Cancelled by the user or the system, or the user chose the fallback
    /// button (the lock screen's passcode entry).
    case cancelled
    case unavailable
}

public protocol BiometricAuthenticator: Sendable {
    func availability() -> BiometricAvailability

    /// Shows the system prompt.
    ///
    /// - Parameters:
    ///   - reason: shown by Touch ID. Face ID shows the app's
    ///     `NSFaceIDUsageDescription` instead. Must not be empty.
    ///   - fallbackTitle: the prompt's fallback button. nil keeps the system's
    ///     title, an empty string hides the button.
    func authenticate(reason: String, fallbackTitle: String?) async -> BiometricAuthResult
}

/// The real biometrics, through `LAContext`.
///
/// Face ID needs `NSFaceIDUsageDescription` in the app's Info.plist; without
/// it the prompt fails.
public struct LocalAuthenticationBiometrics: BiometricAuthenticator {
    public init() {}

    public func availability() -> BiometricAvailability {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error),
              let kind = Self.kind(of: context.biometryType) else { return .unavailable }
        return .available(kind)
    }

    public func authenticate(reason: String, fallbackTitle: String?) async -> BiometricAuthResult {
        let context = LAContext()
        context.localizedFallbackTitle = fallbackTitle
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            return .unavailable
        }
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                                   localizedReason: reason) else { return .failed }
            return .success(enrollment: Self.enrollment(of: context))
        } catch let error as LAError {
            switch error.code {
            case .authenticationFailed:
                return .failed
            case .userCancel, .systemCancel, .appCancel, .userFallback:
                return .cancelled
            case .biometryNotAvailable, .biometryNotEnrolled, .biometryLockout, .passcodeNotSet, .notInteractive:
                return .unavailable
            default:
                return .failed
            }
        } catch {
            return .failed
        }
    }

    private static func kind(of type: LABiometryType) -> BiometryKind? {
        switch type {
        case .touchID: .touchID
        case .faceID: .faceID
        case .opticID: .opticID
        case .none: nil
        @unknown default: nil
        }
    }

    private static func enrollment(of context: LAContext) -> Data? {
        if #available(iOS 18.0, macOS 15.0, *) {
            return context.domainState.biometry.stateHash
        }
        return context.evaluatedPolicyDomainState
    }
}

/// Biometrics that answer as told, for tests and previews.
public final class StubBiometricAuthenticator: BiometricAuthenticator, @unchecked Sendable {
    private let lock = NSLock()
    private var currentAvailability: BiometricAvailability
    private var nextResult: BiometricAuthResult
    private var prompts: [String] = []

    public init(availability: BiometricAvailability = .available(.faceID),
                result: BiometricAuthResult = .success(enrollment: Data([1]))) {
        currentAvailability = availability
        nextResult = result
    }

    /// What `availability()` returns from now on.
    public func setAvailability(_ availability: BiometricAvailability) {
        lock.withLock { currentAvailability = availability }
    }

    /// What every later prompt returns while biometrics are available.
    public func setResult(_ result: BiometricAuthResult) {
        lock.withLock { nextResult = result }
    }

    /// The reason passed to each prompt so far.
    public var promptReasons: [String] {
        lock.withLock { prompts }
    }

    public func availability() -> BiometricAvailability {
        lock.withLock { currentAvailability }
    }

    public func authenticate(reason: String, fallbackTitle: String?) async -> BiometricAuthResult {
        lock.withLock {
            prompts.append(reason)
            return currentAvailability == .unavailable ? .unavailable : nextResult
        }
    }
}
