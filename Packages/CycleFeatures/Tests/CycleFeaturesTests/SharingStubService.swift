import CycleStore
import Foundation

// A fake Sharing Service behind a `URLProtocol`, for the app composition's
// sharing tests: no network. Each `SharingStubService` has a host of its own,
// so tests never see each other's requests.

/// One request as the fake service received it.
struct SharingStubRequest: Sendable {
    let method: String
    let path: String
    var body = Data()
    var line: String { "\(method) \(path)" }

    /// The JSON body's top-level fields, or none.
    var json: [String: Any] {
        (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
    }
}

/// What the fake service answers.
enum SharingStubReply: Sendable {
    case status(Int, json: Data?)
    case failure(URLError.Code)

    static let noContent = SharingStubReply.status(204, json: nil)

    static func json(_ status: Int, _ object: [String: any Sendable]) -> SharingStubReply {
        .status(status, json: try? JSONSerialization.data(withJSONObject: object))
    }
}

final class SharingStubService: @unchecked Sendable {
    typealias Handler = @Sendable (SharingStubRequest) -> SharingStubReply

    let host = "sharing-\(UUID().uuidString.lowercased()).example"
    var baseURL: URL { URL(string: "https://\(host)")! }

    private let lock = NSLock()
    private var recorded: [SharingStubRequest] = []
    private var handler: Handler

    init(_ handler: @escaping Handler = { _ in .noContent }) {
        self.handler = handler
        SharingStubProtocol.register(self)
    }

    var lines: [String] { lock.withLock { recorded.map(\.line) } }
    var requests: [SharingStubRequest] { lock.withLock { recorded } }

    func setHandler(_ handler: @escaping Handler) {
        lock.withLock { self.handler = handler }
    }

    fileprivate func handle(_ request: SharingStubRequest) -> SharingStubReply {
        let handler = lock.withLock { () -> Handler in
            recorded.append(request)
            return self.handler
        }
        return handler(request)
    }

    func session() -> URLSession {
        SharingServiceConfiguration.makeSession(protocolClasses: [SharingStubProtocol.self])
    }
}

final class SharingStubProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var services: [String: SharingStubService] = [:]

    static func register(_ service: SharingStubService) {
        lock.withLock { services[service.host] = service }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let service = Self.lock.withLock({ Self.services[url.host ?? ""] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let reply = service.handle(SharingStubRequest(method: request.httpMethod ?? "GET", path: url.path,
                                                      body: Self.body(of: request)))
        switch reply {
        case .failure(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .status(let status, let json):
            let headers = json == nil ? [:] : ["Content-Type": "application/json"]
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if let json { client?.urlProtocol(self, didLoad: json) }
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}

    /// URLSession hands a protocol the body as a stream.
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

/// Returns at once, so a retry with backoff costs no time.
struct ImmediateSleeper: DeleteRetrySleeper {
    func sleep(for duration: Duration) async throws {
        try Task.checkCancellation()
    }
}

/// Base64url without padding, as the service sends binary values.
func base64urlString(_ data: Data) -> String {
    data.base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}
