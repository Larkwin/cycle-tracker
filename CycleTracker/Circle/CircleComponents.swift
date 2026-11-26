import CycleCore
import CycleFeatures
import CycleTheme
import SwiftUI

// Pieces the Circle screens share (task 8.8). They follow the existing
// screens: the daily entry's back link, the Settings cards and switch rows,
// and the delete confirmation's sheet. Person detail and the confirmations
// are not designed yet (design.md, "Not designed yet"), so they are built
// from these.

/// A pushed screen's back link: chevron and title in `link`, at least 44 pt.
struct CircleBackLink: View {
    let title: String
    let action: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Label(title, symbol: .back)
                .themeFont(.chip)
                .foregroundStyle(theme.colors.link)
                .padding(.trailing, 8)
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
    }
}

/// A Circle screen: an optional back link, the title in the display face,
/// optional intro text, then the content, on `ground`, scrolling at any text
/// size.
struct CirclePageLayout<Content: View>: View {
    var backTitle: String?
    var onBack: () -> Void = {}
    let title: String
    var intro: String?
    let content: Content

    init(backTitle: String? = nil, onBack: @escaping () -> Void = {}, title: String, intro: String? = nil,
         @ViewBuilder content: () -> Content) {
        self.backTitle = backTitle
        self.onBack = onBack
        self.title = title
        self.intro = intro
        self.content = content()
    }

    @Environment(\.theme) private var theme
    @Environment(\.circlePageScrolls) private var scrolls

    var body: some View {
        if scrolls {
            ScrollView { page }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .background(theme.colors.ground.ignoresSafeArea())
        } else {
            page
                .frame(maxHeight: .infinity, alignment: .top)
                .background(theme.colors.ground.ignoresSafeArea())
        }
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                if let backTitle {
                    CircleBackLink(title: backTitle, action: onBack)
                }
                Text(title)
                    .themeFont(.screenTitle)
                    .foregroundStyle(theme.colors.ink)
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                if let intro {
                    Text(intro)
                        .themeFont(.body)
                        .foregroundStyle(theme.colors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, theme.shapes.screenPadding)
        .padding(.top, 8)
        .padding(.bottom, 32)
    }
}

/// false lays the Circle pages out without their scroll view, for render
/// tests that draw the whole page.
private struct CirclePageScrollsKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var circlePageScrolls: Bool {
        get { self[CirclePageScrollsKey.self] }
        set { self[CirclePageScrollsKey.self] = newValue }
    }
}

/// A round avatar with the person's initial, never a figure (Symbols.swift).
struct CircleAvatar: View {
    let label: String

    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 44

    var body: some View {
        Text(CircleText.initial(label))
            .themeFont(.bodyStrong)
            .foregroundStyle(theme.colors.ink)
            .frame(width: size, height: size)
            .background(Circle().fill(theme.colors.soft))
            .accessibilityHidden(true)
    }
}

/// A chip for each category that is on, in the category's colours, in the
/// order the categories are listed. Every chip carries its name, so colour is
/// never the only signal.
struct CircleCategoryChips: View {
    let categories: Set<ShareCategory>
    let text: CircleText

    @Environment(\.theme) private var theme

    var body: some View {
        WrapLayout(spacing: 6, lineSpacing: 6) {
            ForEach(ShareCategory.allCases.filter(categories.contains), id: \.self) { category in
                let colors = theme.fixed[category.colorFamily]
                Chip(text.name(category), dot: Color(colors.strong), fill: Color(colors.soft))
            }
        }
    }
}

/// The seven category switches on a white card (Req 8.5): a tile in the
/// category's colour, the name, a one-line description and the switch.
struct CircleCategorySwitches: View {
    let categories: Set<ShareCategory>
    let text: CircleText
    let onChange: (ShareCategory, Bool) -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 0) {
                ForEach(Array(ShareCategory.allCases.enumerated()), id: \.element) { index, category in
                    if index > 0 { SettingsDivider() }
                    CircleCategoryRow(title: text.name(category), subtitle: text.help(category),
                                      family: category.colorFamily, isOn: categories.contains(category)) { isOn in
                        onChange(category, isOn)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: theme.shapes.cardCornerRadius, style: .continuous)
                    .fill(theme.colors.card)
            )
            .clipShape(RoundedRectangle(cornerRadius: theme.shapes.cardCornerRadius, style: .continuous))
            // Step 25f: a Viewer who sees "Cycle phase and prediction" can set
            // an "expected soon" reminder about this person's owner.
            SettingsNote(text(.circlePredictionReminderNote), symbol: .reminders)
        }
    }
}

/// One category switch. The whole row is the tap target, and a change gives a
/// selection haptic. VoiceOver reads the name, the description and the state.
struct CircleCategoryRow: View {
    let title: String
    let subtitle: String
    let family: ColorFamily
    let isOn: Bool
    let onChange: (Bool) -> Void

    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = 30

    var body: some View {
        Toggle(isOn: Binding(get: { isOn }, set: { onChange($0) })) {
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(theme.fixed[family].soft))
                    .overlay(Circle().fill(Color(theme.fixed[family].strong)).padding(tileSize * 0.32))
                    .frame(width: tileSize, height: tileSize)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .themeFont(.bodyStrong)
                        .foregroundStyle(theme.colors.ink)
                    Text(subtitle)
                        .themeFont(.bodySmall)
                        .foregroundStyle(theme.colors.muted)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 6)
            .frame(minHeight: 56)
        }
        .toggleStyle(ThemeSwitchStyle())
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sensoryFeedback(.selection, trigger: isOn)
    }
}

/// A code shown large: the invite code in its two groups, or the four-digit
/// check code. VoiceOver reads it one character at a time.
struct CircleCodeText: View {
    let groups: [String]

    @Environment(\.theme) private var theme

    var body: some View {
        WrapLayout(spacing: 18, lineSpacing: 4) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                Text(group)
                    .fixedSize()
            }
        }
        .themeFont(.code)
        .foregroundStyle(theme.colors.ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(groups.joined()).speechSpellsOutCharacters())
    }
}

/// A text button in `link`, for "Stop all sharing" and "Remove {label}".
struct CircleTextButton: View {
    let title: String
    var symbol: AppSymbol?
    let action: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let symbol {
                    Image(symbol: symbol).accessibilityHidden(true)
                }
                Text(title)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .themeFont(.button)
            .foregroundStyle(theme.colors.link)
            .frame(minHeight: ThemeShapes.minimumTouchTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
    }
}

// MARK: Confirmation sheets

/// The "Remove {label}" and "Stop all sharing" confirmations, styled like the
/// delete everything confirmation: an icon, the question, what happens, then
/// the action and Cancel. Swipe-to-dismiss is off while the action runs.
struct CircleConfirmSheet: View {
    let title: String
    let message: String
    let confirmTitle: String
    let cancelTitle: String
    let isWorking: Bool
    var failure: String?
    let onConfirm: () -> Void
    let onCancel: () -> Void

    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 30

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Image(symbol: .delete)
                    .font(.system(size: iconSize, weight: .regular))
                    .foregroundStyle(theme.colors.ink)
                    .frame(width: iconSize * 1.9, height: iconSize * 1.9)
                    .background(Circle().fill(theme.colors.soft))
                    .accessibilityHidden(true)
                Text(title)
                    .themeFont(.screenTitle)
                    .foregroundStyle(theme.colors.ink)
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                Text(message)
                    .themeFont(.body)
                    .foregroundStyle(theme.colors.ink)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                if let failure {
                    SettingsNote(failure, symbol: .info)
                }
                VStack(spacing: 12) {
                    if isWorking {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    }
                    PrimaryButton(confirmTitle, symbol: .delete, action: onConfirm)
                        .disabled(isWorking)
                    OutlineButton(cancelTitle, action: onCancel)
                        .disabled(isWorking)
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, theme.shapes.screenPadding + 4)
            .padding(.top, 32)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(theme.colors.ground.ignoresSafeArea())
        .interactiveDismissDisabled(isWorking)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(theme.colors.ground)
        .modifier(SheetShield())
    }
}

/// True while the lock shows its shield (the task switcher's card). The app
/// root sets it. The gate's own shield cannot cover a sheet; `SceneShield`
/// covers every sheet from a window above, and this overlay also hides the
/// sheet's content from VoiceOver, as on the Settings sheet.
private struct SheetShieldedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var sheetShielded: Bool {
        get { self[SheetShieldedKey.self] }
        set { self[SheetShieldedKey.self] = newValue }
    }
}

struct SheetShield: ViewModifier {
    @Environment(\.sheetShielded) private var shielded

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(shielded)
            .overlay {
                if shielded {
                    LockShieldView()
                }
            }
    }
}
