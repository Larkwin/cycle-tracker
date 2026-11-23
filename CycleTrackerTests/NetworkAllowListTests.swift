import CycleStore
import Foundation
import MachO
import XCTest
@testable import CycleTracker

/// The network allow-list (task 10.1; design.md, "Integration tests": "the app
/// contacts only the Sharing Service host, and no analytics or advertising SDK
/// is linked"; Req 9.3).
///
/// - The only host is the Sharing Service's API host: SharingDev's in Debug,
///   SharingProd's in Release, from Config/*.xcconfig, which read them from
///   each stack's ApiUrl output.
/// - Only `SyncClient` makes requests, through the session `SharingSession`
///   hands it, and no source file has a web address in its code.
/// - No analytics, advertising, attribution or crash-reporting library is
///   linked, and no package comes from outside the repository except
///   SwiftCheck, which only test targets use.
///
/// The sources and the Config files are read from the repository, found from
/// this file's path, as CycleCore's PurityTests do.
final class NetworkAllowListTests: XCTestCase {
    /// SharingDev's API host: the Debug builds' only host.
    private static let sharingDevHost = "r6kujnythd.execute-api.us-east-1.amazonaws.com"
    /// SharingProd's API host: the Release builds' only host.
    private static let sharingProdHost = "eyivd469d0.execute-api.us-east-1.amazonaws.com"

    private static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    // MARK: Hosts

    func testTheOnlyHostIsTheSharingServicesAPIHost() throws {
        XCTAssertEqual(try Self.xcconfigValue("SHARING_SERVICE_HOST", in: "Config/Debug.xcconfig"), Self.sharingDevHost)
        XCTAssertEqual(try Self.xcconfigValue("SHARING_SERVICE_HOST", in: "Config/Release.xcconfig"), Self.sharingProdHost)

        // This Debug build.
        XCTAssertEqual(SharingServiceConfiguration.baseURL(), URL(string: "https://\(Self.sharingDevHost)"))
        XCTAssertEqual(SharingServiceConfiguration.host(), Self.sharingDevHost)
        let info = Bundle.main.infoDictionary ?? [:]
        XCTAssertNil(info["NSAppTransportSecurity"], "no exceptions to App Transport Security")
        // Invite links open the app for that host only.
        let entitlements = try String(contentsOf: Self.repository.appendingPathComponent("Config/CycleTracker.entitlements"),
                                      encoding: .utf8)
        XCTAssertTrue(entitlements.contains("<string>applinks:$(SHARING_SERVICE_HOST)$(ASSOCIATED_DOMAINS_MODE)</string>"))
    }

    func testOnlySyncClientMakesRequestsAndNoSourceHasAWebAddress() throws {
        let files = try Self.appSourceFiles()
        XCTAssertGreaterThan(files.count, 50, "found the app's sources")
        let networkAPI = try NSRegularExpression(pattern: #"\b(URLSession|URLRequest|NWConnection|NWEndpoint|NWBrowser|NWListener|CFStream\w*|WKWebView|SFSafariViewController|ASWebAuthenticationSession|Link\s*\(\s*destination)\b"#)
        let webAddress = try NSRegularExpression(pattern: #""[^"\n]*\b(https?|wss?)://"#)
        // `SyncClient` sends every request; `SharingSession` only holds the
        // session it hands to the client and the account delete.
        let allowedNetworkFiles: Set<String> = ["SyncClient.swift", "SharingSession.swift"]

        var usesNetwork: Set<String> = []
        for file in files {
            let code = Self.strippingComments(try String(contentsOf: file, encoding: .utf8))
            let range = NSRange(code.startIndex..., in: code)
            if networkAPI.firstMatch(in: code, range: range) != nil { usesNetwork.insert(file.lastPathComponent) }
            if let match = webAddress.firstMatch(in: code, range: range), let found = Range(match.range, in: code) {
                XCTFail("\(file.lastPathComponent) has a web address in its code: \(code[found])")
            }
        }
        XCTAssertEqual(usesNetwork, allowedNetworkFiles)
    }

    // MARK: SDKs

    func testNoAnalyticsOrAdvertisingSDKIsLinked() throws {
        let linked = Self.librariesLinkedByTheApp()
        XCTAssertTrue(linked.contains { $0.hasPrefix("/System/Library/Frameworks/SwiftUI.framework") },
                      "read the app's load commands")
        for library in linked {
            let name = library.lowercased()
            for banned in Self.bannedLibraries where name.contains(banned) {
                XCTFail("\(library) is linked (\(banned))")
            }
            XCTAssertTrue(library.hasPrefix("/System/Library/") || library.hasPrefix("/usr/lib/")
                              || Self.embeddedLibraries.contains(library),
                          "only the system, the app's own code and SQLCipher: \(library)")
        }

        let frameworks = Bundle.main.privateFrameworksURL.flatMap {
            try? FileManager.default.contentsOfDirectory(atPath: $0.path)
        } ?? []
        for framework in frameworks {
            for banned in Self.bannedLibraries where framework.lowercased().contains(banned) {
                XCTFail("\(framework) is embedded (\(banned))")
            }
        }
    }

    func testEveryPackageComesFromTheRepositoryExceptATestOnlyOne() throws {
        let project = try String(contentsOf: Self.repository.appendingPathComponent("CycleTracker.xcodeproj/project.pbxproj"),
                                 encoding: .utf8)
        XCTAssertFalse(project.contains("XCRemoteSwiftPackageReference"), "the app target links local packages only")

        let remote = try NSRegularExpression(pattern: #"\.package\(\s*url:\s*"([^"]+)""#)
        for package in ["CycleCore", "CycleTheme", "CycleStore", "CycleFeatures"] {
            let manifest = try String(contentsOf: Self.repository.appendingPathComponent("Packages/\(package)/Package.swift"),
                                      encoding: .utf8)
            let range = NSRange(manifest.startIndex..., in: manifest)
            for match in remote.matches(in: manifest, range: range) {
                let url = Range(match.range(at: 1), in: manifest).map { String(manifest[$0]) } ?? ""
                XCTAssertEqual(url, "https://github.com/typelift/SwiftCheck.git", "\(package) depends on \(url)")
            }
            // SwiftCheck is a product of test targets only.
            if let library = manifest.range(of: ".target("), let tests = manifest.range(of: ".testTarget(") {
                XCTAssertFalse(manifest[library.lowerBound..<tests.lowerBound].contains("SwiftCheck"),
                               "\(package)'s library uses SwiftCheck")
            }
        }
    }

    // MARK: Helpers

    /// What the app embeds besides the system: its own code (the debug dylib
    /// in Debug builds) and SQLCipher, which the patched GRDB links for the
    /// encrypted database (docs/spike-grdb-sqlcipher.md).
    private static let embeddedLibraries: Set<String> = [
        "@rpath/CycleTracker.debug.dylib",
        "@rpath/SQLCipher.framework/SQLCipher",
    ]

    /// Analytics, advertising, attribution and crash-reporting libraries, and
    /// Apple's advertising frameworks.
    private static let bannedLibraries = [
        "adsupport", "apptrackingtransparency", "adservices", "/iad.framework", "storekit/skadnetwork",
        "firebase", "google", "fbsdk", "facebook", "fbaudience", "amplitude", "mixpanel", "segment", "appsflyer",
        "adjust", "branch", "crashlytics", "sentry", "bugsnag", "flurry", "appcenter", "onesignal", "braze",
        "appboy", "newrelic", "datadog", "instabug", "kochava", "singular", "tenjin", "chartboost", "unityads",
        "applovin", "ironsource", "admob", "posthog", "heapanalytics", "smartlook", "uxcam", "clevertap",
    ]

    private static func xcconfigValue(_ key: String, in path: String) throws -> String? {
        let text = try String(contentsOf: repository.appendingPathComponent(path), encoding: .utf8)
        return text.split(separator: "\n").lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("\(key) =") }
            .map { String($0.dropFirst(key.count + 2)).trimmingCharacters(in: .whitespaces) }
    }

    /// The Swift sources that make up the app: the app target and the four
    /// local packages' library targets. GRDB is the patched copy in the repo,
    /// and has no networking.
    private static func appSourceFiles() throws -> [URL] {
        let roots = ["CycleTracker", "Packages/CycleCore/Sources", "Packages/CycleTheme/Sources",
                     "Packages/CycleStore/Sources", "Packages/CycleFeatures/Sources"]
        return roots.flatMap { root -> [URL] in
            let walker = FileManager.default.enumerator(at: repository.appendingPathComponent(root),
                                                        includingPropertiesForKeys: nil)
            return (walker?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "swift" }
        }
    }

    /// Removes `/* */` and `//` comments, so only code is scanned.
    private static func strippingComments(_ source: String) -> String {
        var text = source
        for pattern in [#"/\*[\s\S]*?\*/"#, #"(?m)^\s*//[^\n]*"#, #"\s//\s[^\n]*"#] {
            let regex = try! NSRegularExpression(pattern: pattern)
            text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        return text
    }

    /// The libraries named in the load commands of every image loaded from
    /// the app bundle, except the test bundle, which is not shipped.
    private static func librariesLinkedByTheApp() -> Set<String> {
        let bundlePath = Bundle.main.bundlePath
        let loadDylib: UInt32 = 0xC, loadWeakDylib: UInt32 = 0x8000_0018
        let reexportDylib: UInt32 = 0x8000_001F, lazyLoadDylib: UInt32 = 0x20
        var names: Set<String> = []
        for index in 0..<_dyld_image_count() {
            guard let imageName = _dyld_get_image_name(index), let header = _dyld_get_image_header(index) else { continue }
            let path = String(cString: imageName)
            guard path.hasPrefix(bundlePath), !path.contains("/PlugIns/") else { continue }
            let raw = UnsafeRawPointer(header)
            let commandCount = raw.load(as: mach_header_64.self).ncmds
            var command = raw.advanced(by: MemoryLayout<mach_header_64>.size)
            for _ in 0..<commandCount {
                let load = command.load(as: load_command.self)
                if [loadDylib, loadWeakDylib, reexportDylib, lazyLoadDylib].contains(load.cmd) {
                    let dylib = command.load(as: dylib_command.self)
                    let name = command.advanced(by: Int(dylib.dylib.name.offset)).assumingMemoryBound(to: CChar.self)
                    names.insert(String(cString: name))
                }
                command = command.advanced(by: Int(load.cmdsize))
            }
        }
        return names
    }
}
