import CycleCore
import CycleStore
import Foundation

// Export all of the user's data as a JSON or CSV file (task 8.10; design.md,
// "Export schema" and the error handling table; Req 9.6).
//
// - The bundle is built in one place, `ExportBundle(log:appLockEnabled:
//   biometricsEnabled:)`, from one `RawLog` read in one transaction. The app
//   lock flags come from `AppLock`, never from the `settings` table (task 6.6).
// - `ExportBundle` has no field for a secret, so the file never holds the
//   database key, a passcode or its hash, identity or grant keys, invite
//   tokens or codes, or any account, grant, invite or Circle member id. Circle
//   members appear only as the user's label and their categories.
// - The file is written to a folder of its own in the app's temporary
//   directory with complete file protection, so it cannot be read while the
//   phone is locked, and is excluded from backups. Settings offers it with the
//   share sheet and deletes it when the sheet closes. Each new export first
//   clears that folder, so a file left by a crash goes on the next export, and
//   delete everything clears the temporary directory as a cache folder.
// - The CSV file starts with a UTF-8 byte order mark. Without it Excel reads a
//   UTF-8 CSV in the system's legacy encoding and garbles anything outside
//   ASCII, such as "’" or "é" in a note. Numbers, Google Sheets and LibreOffice
//   accept the mark, and `ExportCodec.decodeCSV` skips it, so the file still
//   round-trips. JSON has no mark: RFC 8259 says JSON must not start with one.
// - File names carry the date and say nothing about what the app is for:
//   "export-2026-11-11.json".

extension ExportBundle {
    /// Everything in `log`, as the export writes it (Req 9.6).
    ///
    /// - Parameters:
    ///   - appLockEnabled: `AppLock.isEnabled`.
    ///   - biometricsEnabled: `AppLock.isBiometricsEnabled`.
    public init(log: RawLog, appLockEnabled: Bool, biometricsEnabled: Bool) {
        let settings = log.settings
        self.init(
            days: log.days,
            trackers: log.trackers,
            medications: log.medications,
            pauses: log.pauses,
            settings: ExportSettings(
                periodWord: settings.periodWord,
                name: settings.name,
                pronouns: settings.pronouns,
                themeId: settings.themeId,
                typicalCycleLength: settings.typicalCycleLength,
                reminders: settings.reminders,
                appLockEnabled: appLockEnabled,
                biometricsEnabled: biometricsEnabled
            ),
            circle: log.circle.map { ExportCircleMember(label: $0.label, categories: $0.categories) }
        )
    }
}

/// The two export formats (Req 9.6).
public enum ExportFormat: String, CaseIterable, Hashable, Sendable {
    case json
    case csv

    public var fileExtension: String { rawValue }

    /// The UTF-8 byte order mark written at the start of a CSV export.
    public static let csvByteOrderMark = Data([0xEF, 0xBB, 0xBF])

    /// The file's bytes for `bundle`.
    public func data(for bundle: ExportBundle) throws -> Data {
        switch self {
        case .json: try ExportCodec.encodeJSON(bundle)
        case .csv: Self.csvByteOrderMark + Data(ExportCodec.encodeCSV(bundle).utf8)
        }
    }

    /// "export-2026-11-11.json".
    public func fileName(on day: LocalDay) -> String {
        let date = LocalDayCalendar.components(of: day)
        func padded(_ value: Int, _ width: Int) -> String {
            let digits = String(value)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        return "export-\(padded(date.year, 4))-\(padded(date.month, 2))-\(padded(date.day, 2)).\(fileExtension)"
    }
}

/// An export file waiting for the share sheet.
public struct ExportFile: Hashable, Sendable, Identifiable {
    public let id: UUID
    public let url: URL
    public let format: ExportFormat

    public init(id: UUID = UUID(), url: URL, format: ExportFormat) {
        self.id = id
        self.url = url
        self.format = format
    }
}

/// Writes and removes export files. Injected so that tests choose the folder.
public protocol ExportFileWriting: Sendable {
    /// Writes `data` to a new file called `fileName` and returns its location.
    func write(_ data: Data, fileName: String) throws -> URL
    /// Deletes a file `write` made. A file that is already gone is not an error.
    func remove(_ url: URL)
}

/// Writes exports to `tmp/Export/` with complete file protection.
public struct TemporaryExportFileWriter: ExportFileWriting {
    public let directory: URL

    /// - Parameter directory: the folder for export files. Its contents are
    ///   deleted before each write, so it must hold nothing else.
    public init(directory: URL = FileManager.default.temporaryDirectory
        .appendingPathComponent("Export", isDirectory: true)) {
        self.directory = directory
    }

    public func write(_ data: Data, fileName: String) throws -> URL {
        let manager = FileManager.default
        // Exports left behind by a crash or a kill go first.
        if let leftovers = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for file in leftovers { try? manager.removeItem(at: file) }
        }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        var url = directory.appendingPathComponent(fileName, isDirectory: false)
        try data.write(to: url, options: Self.writingOptions)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }

    public func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Complete file protection on iOS. The package lists macOS only so that
    /// `swift test` runs on the Mac, and macOS 27.2 refuses complete
    /// protection in the temporary folder (EPERM; the other classes work), so
    /// the Mac writes without it.
    static var writingOptions: Data.WritingOptions {
        #if os(macOS)
        [.atomic]
        #else
        [.atomic, .completeFileProtection]
        #endif
    }
}
