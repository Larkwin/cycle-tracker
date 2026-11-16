@testable import CycleStore
import CycleCore
import Foundation
import GRDB
import XCTest

/// A fresh folder for one test's files, removed when the test ends.
struct TemporaryDirectory {
    let url: URL

    init(for testCase: XCTestCase) throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("cyclestore-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        testCase.addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        self.url = url
    }

    var databaseURL: URL { url.appendingPathComponent("db/log.sqlite") }
    var markerURL: URL { url.appendingPathComponent("install-marker") }

    /// Every file under the folder, including the database's WAL and SHM files.
    func allFiles() throws -> [URL] {
        let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey])
        return try (enumerator?.allObjects as? [URL] ?? []).filter {
            try $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        }
    }
}

/// A store on a new encrypted database, with secrets in memory.
struct TestStore {
    let directory: TemporaryDirectory
    let secrets: InMemorySecretStore
    let marker: InMemoryInstallMarker
    let store: GRDBLogStore

    init(_ testCase: XCTestCase, now: Date = Date(timeIntervalSince1970: 1_800_000_000)) throws {
        directory = try TemporaryDirectory(for: testCase)
        secrets = InMemorySecretStore()
        marker = InMemoryInstallMarker()
        let result = try StoreBootstrap(databaseURL: directory.databaseURL, secrets: secrets, marker: marker).open()
        store = GRDBLogStore(database: result.database, clock: { now })
    }

    var writer: DatabasePool { store.database.writer }
}

/// A `SecretStore` whose reads fail, like the Keychain while the device is locked.
struct UnreadableSecretStore: SecretStore {
    struct ReadError: Error {}
    let base: InMemorySecretStore

    func data(for account: String) throws -> Data? { throw ReadError() }
    func setData(_ data: Data, for account: String) throws { try base.setData(data, for: account) }
    func removeData(for account: String) throws { try base.removeData(for: account) }
    func removeAll() throws { try base.removeAll() }
}

/// Collects every value a stream emits, so a test can wait for the n-th one.
actor Recorder<Value: Sendable> {
    private(set) var values: [Value] = []
    private var task: Task<Void, Never>?

    init(_ stream: AsyncStream<Value>) {
        Task { await self.start(stream) }
    }

    private func start(_ stream: AsyncStream<Value>) {
        task = Task { [weak self] in
            for await value in stream {
                await self?.append(value)
            }
        }
    }

    private func append(_ value: Value) {
        values.append(value)
    }

    func stop() {
        task?.cancel()
    }

    /// Waits until at least `count` values have arrived and returns the
    /// `count`-th. Fails the test after `timeout`.
    func value(number count: Int, timeout: Duration = .seconds(5),
               file: StaticString = #filePath, line: UInt = #line) async throws -> Value {
        let deadline = ContinuousClock.now + timeout
        while values.count < count {
            guard ContinuousClock.now < deadline else {
                XCTFail("Timed out waiting for value \(count); got \(values.count)", file: file, line: line)
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        return values[count - 1]
    }
}

/// Counts committed transactions that changed the database.
final class CommitCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var cancellable: AnyDatabaseCancellable?

    init(_ writer: DatabasePool) {
        cancellable = DatabaseRegionObservation(tracking: DatabaseRegion.fullDatabase).start(
            in: writer,
            onError: { error in XCTFail("observation failed: \(error)") },
            onChange: { [weak self] _ in self?.increment() }
        )
    }

    private func increment() {
        lock.withLock { count += 1 }
    }

    var commits: Int { lock.withLock { count } }
}

let day0: LocalDay = LocalDayCalendar.day(year: 2026, month: 11, day: 1)
