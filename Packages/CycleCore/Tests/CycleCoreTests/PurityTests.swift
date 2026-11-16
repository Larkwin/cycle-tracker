import Foundation
import XCTest

/// Enforces the module rule from design.md: CycleCore uses no UI framework,
/// does no I/O and never reads the clock. Dates and times are parameters.
///
/// The check scans the library sources with comments removed. Add a pattern
/// here if a new way to reach the clock or the outside world shows up.
final class PurityTests: XCTestCase {
    private static let banned: [(pattern: String, reason: String)] = [
        (#"^\s*(@testable\s+)?import\s+(UIKit|SwiftUI|AppKit|WatchKit|Network|OSLog|os)\b"#, "UI, network or logging framework"),
        (#"\bDate\s*\(\s*\)"#, "clock: take the date as a parameter"),
        (#"\bDate\.now\b"#, "clock: take the date as a parameter"),
        (#"\bDate\s*\(\s*timeIntervalSinceNow"#, "clock: take the date as a parameter"),
        (#"\b(CFAbsoluteTimeGetCurrent|mach_absolute_time|clock_gettime|gettimeofday)\b"#, "clock"),
        (#"\b(ContinuousClock|SuspendingClock)\b"#, "clock"),
        (#"\bDispatch(Wall)?Time\.now\b"#, "clock"),
        (#"\b(FileManager|FileHandle|InputStream|OutputStream|fopen)\b"#, "file I/O"),
        (#"\bcontentsOf\s*:"#, "file or network I/O"),
        (#"\.write\s*\(\s*to\s*:"#, "file I/O"),
        (#"\b(URLSession|URLRequest|NWConnection|NWPathMonitor)\b"#, "network I/O"),
        (#"\b(UserDefaults|NSUbiquitousKeyValueStore)\b"#, "persistent storage"),
        (#"\bSecItem\w*"#, "Keychain"),
        (#"\bProcessInfo\b"#, "process environment"),
        (#"\b(print|debugPrint|dump|NSLog)\s*\("#, "console output"),
    ]

    func testLibrarySourcesHaveNoIOAndNoClockAccess() throws {
        let sources = Self.librarySourceFiles()
        XCTAssertFalse(sources.isEmpty, "Found no CycleCore sources to scan; the path logic is wrong")

        for file in sources {
            let source = try String(contentsOf: file, encoding: .utf8)
            for violation in try Self.violations(in: source) {
                XCTFail("\(file.lastPathComponent): \(violation)")
            }
        }
    }

    func testScannerFlagsCodeButNotComments() throws {
        let flagged = try Self.violations(in: "let today = Date()\nimport SwiftUI\n")
        XCTAssertEqual(flagged.count, 2)

        let commented = try Self.violations(in: "// let today = Date()\n/* print(\"x\") */\nlet fingerprint = 1\n")
        XCTAssertEqual(commented, [])
    }

    private static func violations(in source: String) throws -> [String] {
        let text = strippingComments(source)
        let range = NSRange(text.startIndex..., in: text)
        return try banned.compactMap { rule in
            let regex = try NSRegularExpression(pattern: rule.pattern, options: [.anchorsMatchLines])
            guard let match = regex.firstMatch(in: text, range: range),
                  let found = Range(match.range, in: text) else { return nil }
            return "found \"\(text[found])\" (\(rule.reason))"
        }
    }

    /// Sources/CycleCore, found relative to this file: Tests/CycleCoreTests/PurityTests.swift.
    private static func librarySourceFiles() -> [URL] {
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sourcesDir = packageRoot.appendingPathComponent("Sources/CycleCore", isDirectory: true)
        guard let walker = FileManager.default.enumerator(at: sourcesDir, includingPropertiesForKeys: nil) else {
            return []
        }
        return walker.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }

    /// Removes `/* */` block comments and `//` line comments. Known gap: code that
    /// follows a string literal containing `//` on the same line is not scanned.
    private static func strippingComments(_ source: String) -> String {
        let patterns = [#"/\*[\s\S]*?\*/"#, #"//[^\n]*"#]
        var text = source
        for pattern in patterns {
            let regex = try! NSRegularExpression(pattern: pattern)
            text = regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        return text
    }
}
