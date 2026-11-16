import CoreText
import Foundation

// Registers the bundled fonts for this process, so the app needs no
// `UIAppFonts` entry in its Info.plist.
//
// The files in Fonts/ are the official static builds from Google Fonts,
// unmodified, downloaded on 13 November 2026:
// - Fraunces_72pt-SemiBold.ttf, Copyright 2018 The Fraunces Project Authors.
// - DMSans-Regular, -Medium, -SemiBold and -Bold.ttf, Copyright 2014 The DM Sans
//   Project Authors.
// Both are under the SIL Open Font License 1.1. The licence texts,
// Fraunces-OFL.txt and DMSans-OFL.txt, ship in the same folder.

/// The bundled fonts.
public enum ThemeFonts {
    /// Registers every bundled face once per process. Safe to call any number
    /// of times and from any thread; `cycleTheme(_:)` calls it.
    public static func registerBundledFonts() {
        _ = registration
    }

    /// Faces that are not usable after registration. Empty when all is well.
    public static var unavailableFaces: [FontFace] {
        registerBundledFonts()
        return FontFace.bundled.filter { !isAvailable($0) }
    }

    /// The SIL Open Font License texts that ship with the fonts.
    public static var licenceURLs: [URL] {
        Bundle.module.urls(forResourcesWithExtension: "txt", subdirectory: folder) ?? []
    }

    private static let folder = "Fonts"

    /// Runs once, the first time it is read.
    private static let registration: Void = {
        for face in FontFace.bundled {
            guard let url = Bundle.module.url(forResource: face.fileName, withExtension: nil, subdirectory: folder) else {
                continue
            }
            // An "already registered" error is harmless; any other failure
            // shows up in `unavailableFaces`.
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }()

    /// Core Text substitutes a fallback for an unknown name, so compare the
    /// PostScript name of what it returns.
    private static func isAvailable(_ face: FontFace) -> Bool {
        let font = CTFontCreateWithName(face.postScriptName as CFString, 12, nil)
        return CTFontCopyPostScriptName(font) as String == face.postScriptName
    }
}
