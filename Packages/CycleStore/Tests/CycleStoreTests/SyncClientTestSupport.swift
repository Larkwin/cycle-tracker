@testable import CycleStore
import CryptoKit
import CycleCore
import Foundation
import XCTest

// A `URLProtocol` stub for SyncClient's tests: no network. Each test gets its
// own `StubService` behind a host of its own, so tests never see each other's
// requests.

/// One request as the service received it.
struct StubRequest: Sendable {
    let method: String
    let path: String
    /// Header names in lower case.
    let headers: [String: String]
    let body: Data

    /// The body as a JSON object, or empty.
    var json: [String: Any] {
        (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
    }

    var line: String { "\(method) \(path)" }
}

/// What the stub answers.
enum StubReply: Sendable {
    case response(status: Int, headers: [String: String], body: Data)
    case failure(URLError.Code)

    static let noContent = StubReply.response(status: 204, headers: [:], body: Data())
    static let timeout = StubReply.failure(.timedOut)

    static func json(_ status: Int, _ object: [String: any Sendable], headers: [String: String] = [:]) -> StubReply {
        var all = headers
        all["Content-Type"] = "application/json"
        // swiftlint:disable:next force_try
        return .response(status: status, headers: all, body: try! JSONSerialization.data(withJSONObject: object))
    }

    static func error(_ status: Int, _ code: String, current: UInt64? = nil) -> StubReply {
        var object: [String: any Sendable] = ["error": code]
        if let current { object["current"] = current }
        return json(status, object)
    }

    /// The generic invite error, as the service sends it.
    static let inviteUnavailable = StubReply.error(404, "inviteUnavailable")
}

/// A fake Sharing Service: records every request and answers with `handler`.
final class StubService: @unchecked Sendable {
    typealias Handler = @Sendable (StubRequest) async -> StubReply

    let host = "stub-\(UUID().uuidString.lowercased()).example"
    var baseURL: URL { URL(string: "https://\(host)")! }

    private let lock = NSLock()
    private var recorded: [StubRequest] = []
    private var handler: Handler

    /// `POST /accounts` answers `204` unless `handler` says otherwise.
    init(_ handler: @escaping Handler = { _ in .noContent }) {
        self.handler = handler
        StubURLProtocol.register(self)
    }

    var requests: [StubRequest] { lock.withLock { recorded } }
    /// `METHOD path` of each request, in order.
    var lines: [String] { requests.map(\.line) }

    func requests(_ method: String, _ path: String) -> [StubRequest] {
        requests.filter { $0.method == method && $0.path == path }
    }

    func setHandler(_ handler: @escaping Handler) {
        lock.withLock { self.handler = handler }
    }

    fileprivate func handle(_ request: StubRequest) async -> StubReply {
        let handler = lock.withLock { () -> Handler in
            recorded.append(request)
            return self.handler
        }
        return await handler(request)
    }

    func session() -> URLSession {
        SharingServiceConfiguration.makeSession(protocolClasses: [StubURLProtocol.self])
    }
}

/// Routes each request to the `StubService` registered for its host.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var services: [String: StubService] = [:]
    private var answering: Task<Void, Never>?

    static func register(_ service: StubService) {
        lock.withLock { services[service.host] = service }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let request = self.request
        let service = Self.lock.withLock { Self.services[request.url?.host ?? ""] }
        guard let service, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        var headers: [String: String] = [:]
        for (name, value) in request.allHTTPHeaderFields ?? [:] { headers[name.lowercased()] = value }
        let recorded = StubRequest(method: request.httpMethod ?? "GET", path: url.path, headers: headers,
                                   body: Self.body(of: request))
        let loader = UncheckedBox(self)
        answering = Task {
            let reply = await service.handle(recorded)
            guard !Task.isCancelled else { return }
            loader.value.deliver(reply, for: url)
        }
    }

    private func deliver(_ reply: StubReply, for url: URL) {
        switch reply {
        case .failure(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .response(let status, let headers, let body):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !body.isEmpty { client?.urlProtocol(self, didLoad: body) }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {
        answering?.cancel()
    }

    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

/// Carries a value the compiler cannot prove `Sendable` into a task.
private final class UncheckedBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

/// A one-shot gate a stub handler waits on until the test opens it.
final class StubGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        await withCheckedContinuation { continuation in
            let resumeNow = lock.withLock { () -> Bool in
                if isOpen { return true }
                waiting.append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }

    func open() {
        let continuations = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            isOpen = true
            defer { waiting.removeAll() }
            return waiting
        }
        for continuation in continuations { continuation.resume() }
    }
}

/// Records each wait and returns at once.
final class RecordingSleeper: DeleteRetrySleeper, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Duration] = []

    var waits: [Duration] { lock.withLock { recorded } }

    func sleep(for duration: Duration) async throws {
        lock.withLock { recorded.append(duration) }
        try Task.checkCancellation()
        await Task.yield()
    }
}

/// One phone with a SyncClient talking to a `StubService`.
struct SyncClientFixture {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static let iterations: UInt32 = 1000

    let test: TestStore
    let service: StubService
    let sleeper = RecordingSleeper()
    let viewerStore: ViewerStore
    let client: SyncClient

    init(_ testCase: XCTestCase, service: StubService = StubService(), retryAttempts: Int = 4) throws {
        test = try TestStore(testCase)
        self.service = service
        viewerStore = try ViewerStore(database: test.store.database, secrets: test.secrets)
        client = Self.makeClient(test: test, service: service, viewerStore: viewerStore, sleeper: sleeper,
                                 retryAttempts: retryAttempts)
    }

    /// A new client on the same database and secrets, as after a relaunch.
    func relaunched() -> SyncClient {
        Self.makeClient(test: test, service: service, viewerStore: viewerStore, sleeper: sleeper, retryAttempts: 4)
    }

    private static func makeClient(test: TestStore, service: StubService, viewerStore: ViewerStore,
                                   sleeper: RecordingSleeper, retryAttempts: Int) -> SyncClient {
        SyncClient(baseURL: service.baseURL, session: service.session(), database: test.store.database,
                   secrets: test.secrets, viewerStore: viewerStore, clock: { Self.now }, sleeper: sleeper,
                   jitter: { 0 }, retryAttempts: retryAttempts, inviteIterations: iterations)
    }

    var invites: InviteSecrets { InviteSecrets(database: test.store.database, secrets: test.secrets) }
}

/// The other phone in an invite, computed with ShareCrypto alone.
struct OtherPhone {
    let agreementKey = Curve25519.KeyAgreement.PrivateKey()
    var agreementPub: Data { agreementKey.publicKey.rawRepresentation }

    func keys(token: Data, code: String) throws -> InviteKeys {
        try ShareCrypto.deriveInviteKeys(token: token, code: code, iterations: SyncClientFixture.iterations)
    }

    /// What a recipient's redeem binds: its `bindMac` and `sealedName`.
    func bind(_ invite: CreatedInvite, name: String, code: String? = nil) throws -> (bindMac: Data, sealedName: Data) {
        let keys = try keys(token: invite.token, code: code ?? invite.code)
        return (ShareCrypto.inviteMAC(keys: keys, viewerPub: agreementPub, inviteId: invite.id),
                try ShareCrypto.sealName(name, keys: keys, inviteId: invite.id))
    }
}

func base64url(_ data: Data) -> String { Base64URL.encode(data) }
func fromBase64url(_ value: Any?) -> Data? { (value as? String).flatMap(Base64URL.decode) }
