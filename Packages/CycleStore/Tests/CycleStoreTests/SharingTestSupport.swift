@testable import CycleStore
import CryptoKit
import CycleCore
import Foundation
import GRDB
import XCTest

// Helpers for the outbox and ViewerStore tests (task 6.8).

/// A grant id in the form the sealing seam accepts: a UUID string.
func makeGrantID() -> GrantID {
    GrantID(rawValue: UUID().uuidString)
}

extension TestStore {
    /// Adds a Circle member holding `grant`, the way task 8.8 will store one.
    func addMember(grant: GrantID, categories: Set<ShareCategory>, status: CircleMember.Status = .active,
                   label: String = "Sam") async throws {
        try await writer.write { db in
            try db.execute(sql: """
                INSERT INTO circle_member (id, label, grant_id, categories, status, position)
                VALUES (?, ?, ?, ?, ?, (SELECT COALESCE(MAX(position), 0) + 1 FROM circle_member))
                """, arguments: [UUID().uuidString, label, grant.rawValue, CategoryBits.encode(categories),
                                 status.rawValue])
        }
    }

    func setCategories(_ categories: Set<ShareCategory>, for grant: GrantID) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE circle_member SET categories = ? WHERE grant_id = ?",
                           arguments: [CategoryBits.encode(categories), grant.rawValue])
        }
    }

    func removeMember(grant: GrantID) async throws {
        try await writer.write { db in
            try db.execute(sql: "DELETE FROM circle_member WHERE grant_id = ?", arguments: [grant.rawValue])
        }
    }

    /// Stores a fresh grant key for `grant` in the store's secrets.
    @discardableResult
    func addGrantKey(for grant: GrantID) throws -> SymmetricKey {
        let key = ShareCrypto.makeGrantKey()
        try GrantKeys.store(key, for: grant, in: secrets)
        return key
    }
}

/// Records every upload and answers from a script. While `hold` is set, each
/// upload waits until `release()`.
final class ScriptedUploader: SnapshotUploading, @unchecked Sendable {
    enum Answer {
        case outcome(SnapshotUploadOutcome)
        case fail
    }

    struct Offline: Error {}

    private let lock = NSLock()
    private var script: [Answer] = []
    private var sent: [SealedSnapshot] = []
    private var held: [CheckedContinuation<Void, Never>] = []
    private var holding = false

    /// Answers used in order; once they run out every upload succeeds.
    func enqueue(_ answers: Answer...) {
        lock.withLock { script.append(contentsOf: answers) }
    }

    var uploads: [SealedSnapshot] { lock.withLock { sent } }
    var waiting: Int { lock.withLock { held.count } }

    var hold: Bool {
        get { lock.withLock { holding } }
        set { lock.withLock { holding = newValue } }
    }

    func release() {
        let continuations = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            holding = false
            defer { held.removeAll() }
            return held
        }
        for continuation in continuations { continuation.resume() }
    }

    func upload(_ snapshot: SealedSnapshot) async throws -> SnapshotUploadOutcome {
        let answer = lock.withLock { () -> Answer in
            sent.append(snapshot)
            return script.isEmpty ? .outcome(.uploaded) : script.removeFirst()
        }
        if hold {
            await withCheckedContinuation { continuation in
                let wait = lock.withLock { () -> Bool in
                    guard holding else { return false }
                    held.append(continuation)
                    return true
                }
                if !wait { continuation.resume() }
            }
        }
        switch answer {
        case .outcome(let outcome): return outcome
        case .fail: throw Offline()
        }
    }
}

/// Protected data availability that a test switches.
final class SwitchableAvailability: ProtectedDataAvailability, @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool

    init(_ available: Bool) {
        value = available
    }

    var available: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }

    func isAvailable() async -> Bool { available }
}

/// Waits until `condition` holds, polling. Fails the test after `timeout`.
func eventually(_ message: String, timeout: Duration = .seconds(5), file: StaticString = #filePath,
                line: UInt = #line, _ condition: () async throws -> Bool) async throws {
    let deadline = ContinuousClock.now + timeout
    while try await !condition() {
        guard ContinuousClock.now < deadline else {
            XCTFail("Timed out waiting for \(message)", file: file, line: line)
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(2))
    }
}
