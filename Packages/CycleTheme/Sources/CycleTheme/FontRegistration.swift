import CoreText
import Foundation

// Registers the bundled fonts for this process, so the app needs no
// `UIAppFonts` entry in its Info.plist.
//
// The files in Fonts/ are official static builds, unmodified. All are under
// the SIL Open Font License 1.1, and each licence text ships in the same
// folder.
//
// From Google Fonts, downloaded on 13 November 2026:
// - Fraunces_72pt-SemiBold.ttf, Copyright 2018 The Fraunces Project Authors.
//   Licence: Fraunces-OFL.txt.
// - DMSans-Regular, -Medium, -SemiBold and -Bold.ttf, Copyright 2014 The DM Sans
//   Project Authors. Licence: DMSans-OFL.txt.
//
// For the costume variants, downloaded on 25 November 2026 and checked against
// the git blob hashes GitHub lists for them:
// - BebasNeue-Regular.ttf (the Shower), Copyright 2019 The Bebas Neue Project
//   Authors, from github.com/google/fonts, branch main, ofl/bebasneue (last
//   changed in commit 1e42f68), blob c328c6e0. Licence: BebasNeue-OFL.txt,
//   that folder's OFL.txt, blob da957148.
// - CormorantGaramond-Bold.ttf (the Coffin), Copyright 2015 The Cormorant
//   Project Authors, from github.com/CatharsisFonts/Cormorant, release tag
//   v4.002, fonts/ttf, blob 13058016. Google Fonts ships only the variable
//   font, so the static Bold comes from upstream. Licence:
//   CormorantGaramond-OFL.txt, the repository's OFL.txt at v4.002, blob
//   507d70f4.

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
