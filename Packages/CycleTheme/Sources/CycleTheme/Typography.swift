import SwiftUI

// Type (design.md, "Type"). Display: Fraunces SemiBold (600) for screen titles,
// the hero number, section titles and large codes. Text: DM Sans 400 to 700 for
// everything else. Two costume variants change only the display face: the
// Coffin uses Cormorant Garamond Bold and the Shower Bebas Neue
// (docs/costume-launch/<variant>/README.md, section 1). Sizes are the mockups' at the default text size, and every
// style scales with Dynamic Type through `Font.custom(_:size:relativeTo:)`.
//
// The faces are bundled in Fonts/ with their SIL Open Font License texts and
// registered at run time (FontRegistration.swift). If a face were missing,
// `Font.custom` falls back to the system font at the same scaled size; the
// font tests make sure that does not happen silently.

/// A bundled font face, named by its PostScript name.
public struct FontFace: Hashable, Sendable {
    public let postScriptName: String
    /// The file in the package's Fonts folder.
    public let fileName: String

    public init(postScriptName: String, fileName: String) {
        self.postScriptName = postScriptName
        self.fileName = fileName
    }
}

extension FontFace {
    /// Fraunces SemiBold at its 72 pt optical size, the static instance Google
    /// Fonts ships. The display sizes run from 20 to 92 pt.
    public static let frauncesSemiBold = FontFace(postScriptName: "Fraunces72pt-SemiBold", fileName: "Fraunces_72pt-SemiBold.ttf")
    public static let dmSansRegular = FontFace(postScriptName: "DMSans-Regular", fileName: "DMSans-Regular.ttf")
    public static let dmSansMedium = FontFace(postScriptName: "DMSans-Medium", fileName: "DMSans-Medium.ttf")
    public static let dmSansSemiBold = FontFace(postScriptName: "DMSans-SemiBold", fileName: "DMSans-SemiBold.ttf")
    public static let dmSansBold = FontFace(postScriptName: "DMSans-Bold", fileName: "DMSans-Bold.ttf")
    /// The Coffin's display face.
    public static let cormorantGaramondBold = FontFace(postScriptName: "CormorantGaramond-Bold",
                                                       fileName: "CormorantGaramond-Bold.ttf")
    /// The Shower's display face. Capitals only.
    public static let bebasNeueRegular = FontFace(postScriptName: "BebasNeue-Regular", fileName: "BebasNeue-Regular.ttf")

    /// Every face in Fonts/.
    public static let bundled: [FontFace] = [
        .frauncesSemiBold, .dmSansRegular, .dmSansMedium, .dmSansSemiBold, .dmSansBold,
        .cormorantGaramondBold, .bebasNeueRegular,
    ]
}

/// What a piece of text is. Screens ask for a role, never for a font or size.
public enum TypeRole: String, CaseIterable, Hashable, Sendable {
    /// Screen titles such as "Today". Display, 30.
    case screenTitle
    /// The hero number, such as "16–18". Display, 92.
    case heroNumber
    /// The hero number for "Day 1". Display, 84.
    case heroNumberCompact
    /// The line under the hero number, such as "days away". Text, 24.
    case heroSubline
    /// Section titles such as "Past cycles". Display, 20.
    case sectionTitle
    /// Large codes: the invite code and the check code. Display, 34.
    case code
    /// Body text. Text, 17.
    case body
    /// Emphasised body text, such as card titles. Text semibold, 17.
    case bodyStrong
    /// Smaller body text, such as help text. Text, 15.
    case bodySmall
    /// Labels and captions. Text medium, 13.
    case label
    /// Chips, pills and option buttons. Text semibold, 14.
    case chip
    /// Button labels. Text bold, 17.
    case button
    /// Tab bar labels. Text semibold, 11.
    case tab
}

/// The face, size and Dynamic Type scaling of one role.
public struct TypeStyle: Hashable, Sendable {
    public let face: FontFace
    /// Point size at the default text size.
    public let size: CGFloat
    /// The text style whose Dynamic Type scaling this size follows.
    public let relativeTo: Font.TextStyle

    public init(face: FontFace, size: CGFloat, relativeTo: Font.TextStyle) {
        self.face = face
        self.size = size
        self.relativeTo = relativeTo
    }

    /// The font, scaled with Dynamic Type.
    public var font: Font {
        .custom(face.postScriptName, size: size, relativeTo: relativeTo)
    }
}

/// The type of a theme: a display face and the four text weights.
public struct Typography: Hashable, Sendable {
    public let display: FontFace
    public let regular: FontFace
    public let medium: FontFace
    public let semibold: FontFace
    public let bold: FontFace

    public init(display: FontFace, regular: FontFace, medium: FontFace, semibold: FontFace, bold: FontFace) {
        self.display = display
        self.regular = regular
        self.medium = medium
        self.semibold = semibold
        self.bold = bold
    }

    /// Fraunces and DM Sans, used by all six neutral themes.
    public static let standard = Typography(
        display: .frauncesSemiBold,
        regular: .dmSansRegular,
        medium: .dmSansMedium,
        semibold: .dmSansSemiBold,
        bold: .dmSansBold
    )

    /// The Coffin: Cormorant Garamond Bold for display, DM Sans for text.
    public static let vampire = Typography(
        display: .cormorantGaramondBold,
        regular: .dmSansRegular,
        medium: .dmSansMedium,
        semibold: .dmSansSemiBold,
        bold: .dmSansBold
    )

    /// The Shower: Bebas Neue for display, DM Sans for text.
    public static let slasher = Typography(
        display: .bebasNeueRegular,
        regular: .dmSansRegular,
        medium: .dmSansMedium,
        semibold: .dmSansSemiBold,
        bold: .dmSansBold
    )

    public func style(_ role: TypeRole) -> TypeStyle {
        switch role {
        case .screenTitle: TypeStyle(face: display, size: 30, relativeTo: .largeTitle)
        case .heroNumber: TypeStyle(face: display, size: 92, relativeTo: .largeTitle)
        case .heroNumberCompact: TypeStyle(face: display, size: 84, relativeTo: .largeTitle)
        case .heroSubline: TypeStyle(face: medium, size: 24, relativeTo: .title2)
        case .sectionTitle: TypeStyle(face: display, size: 20, relativeTo: .title3)
        case .code: TypeStyle(face: display, size: 34, relativeTo: .largeTitle)
        case .body: TypeStyle(face: regular, size: 17, relativeTo: .body)
        case .bodyStrong: TypeStyle(face: semibold, size: 17, relativeTo: .body)
        case .bodySmall: TypeStyle(face: regular, size: 15, relativeTo: .subheadline)
        case .label: TypeStyle(face: medium, size: 13, relativeTo: .footnote)
        case .chip: TypeStyle(face: semibold, size: 14, relativeTo: .subheadline)
        case .button: TypeStyle(face: bold, size: 17, relativeTo: .body)
        case .tab: TypeStyle(face: semibold, size: 11, relativeTo: .caption2)
        }
    }

    /// The font for a role, scaled with Dynamic Type.
    public func font(_ role: TypeRole) -> Font {
        style(role).font
    }
}
