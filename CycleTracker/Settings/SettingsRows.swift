import CycleCore
import CycleTheme
import SwiftUI

// The building blocks of the Settings screens (task 8.10). The design has no
// Settings artboard yet, so these follow the Dusk system: a section title in
// the display face with "Saved" beside it, then a white card (radius 24) of
// rows split by `line` dividers, then `muted` help text under the card.
// Every row is at least 56 pt high and every control at least 44 pt.

/// A titled section: heading, "Saved" each time `savedCount` goes up, a card
/// holding the rows, then an optional notice with an icon (such as "Couldn't
/// save, try again") and optional help.
struct SettingsSectionCard<Content: View>: View {
    /// nil for a card of rows that name themselves, with no heading.
    let title: String?
    var savedTitle: String
    var savedCount: Int
    var help: String?
    var notice: String?
    let content: Content

    init(title: String?, savedTitle: String, savedCount: Int = 0, help: String? = nil, notice: String? = nil,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.savedTitle = savedTitle
        self.savedCount = savedCount
        self.help = help
        self.notice = notice
        self.content = content()
    }

    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                // At accessibility sizes "Saved" goes under the title, so the
                // title keeps the whole width.
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                layout {
                    heading(title)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    SavedIndicator(savedTitle, trigger: savedCount)
                }
                .padding(.horizontal, 4)
            }
            VStack(spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: theme.shapes.cardCornerRadius, style: .continuous)
                    .fill(theme.colors.card)
            )
            .clipShape(RoundedRectangle(cornerRadius: theme.shapes.cardCornerRadius, style: .continuous))
            if let notice {
                SettingsNote(notice, symbol: .info)
            }
            if let help {
                SettingsNote(help)
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .themeFont(.sectionTitle)
            .foregroundStyle(theme.colors.ink)
            .accessibilityAddTraits(.isHeader)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// `muted` help text under a card, or `ink` with an icon for a notice.
struct SettingsNote: View {
    let text: String
    var symbol: AppSymbol?

    init(_ text: String, symbol: AppSymbol? = nil) {
        self.text = text
        self.symbol = symbol
    }

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let symbol {
                Image(symbol: symbol).accessibilityHidden(true)
            }
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .themeFont(.bodySmall)
        .foregroundStyle(symbol == nil ? theme.colors.muted : theme.colors.ink)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}

/// A divider between rows in a card, inset from the left.
struct SettingsDivider: View {
    @Environment(\.theme) private var theme

    var body: some View {
        Rectangle()
            .fill(theme.colors.line)
            .frame(height: 1)
            .padding(.leading, 18)
            .accessibilityHidden(true)
    }
}

/// A row that opens another page: an icon, the title, the current value in
/// `muted` and a chevron. At accessibility text sizes the value goes under
/// the title. VoiceOver reads "Your word, Bleed, button".
struct SettingsLinkRow: View {
    let title: String
    var value: String?
    var symbol: AppSymbol?
    let action: () -> Void

    init(_ title: String, value: String? = nil, symbol: AppSymbol? = nil, action: @escaping () -> Void) {
        self.title = title
        self.value = value
        self.symbol = symbol
        self.action = action
    }

    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if let symbol {
                    SettingsRowIcon(symbol: symbol)
                }
                Group {
                    if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 2) {
                            titleText
                            valueText
                        }
                    } else {
                        HStack(spacing: 12) {
                            titleText
                            Spacer(minLength: 8)
                            valueText
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(symbol: .forward)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(theme.colors.muted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsRowButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value ?? "")
        .accessibilityAddTraits(.isButton)
    }

    private var titleText: some View {
        Text(title)
            .themeFont(.bodyStrong)
            .foregroundStyle(theme.colors.ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var valueText: some View {
        if let value {
            Text(value)
                .themeFont(.body)
                .foregroundStyle(theme.colors.muted)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A row that does something at once, such as "Change passcode" or "Export
/// as JSON". `isBusy` shows a spinner in place of the icon.
struct SettingsButtonRow: View {
    let title: String
    var subtitle: String?
    var symbol: AppSymbol?
    var isBusy: Bool
    let action: () -> Void

    init(_ title: String, subtitle: String? = nil, symbol: AppSymbol? = nil, isBusy: Bool = false,
         action: @escaping () -> Void) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.isBusy = isBusy
        self.action = action
    }

    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if isBusy {
                    ProgressView()
                        .frame(width: SettingsRowIcon.size, height: SettingsRowIcon.size)
                } else if let symbol {
                    SettingsRowIcon(symbol: symbol)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .themeFont(.bodyStrong)
                        .foregroundStyle(theme.colors.link)
                    if let subtitle {
                        Text(subtitle)
                            .themeFont(.bodySmall)
                            .foregroundStyle(theme.colors.muted)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsRowButtonStyle())
        .accessibilityElement(children: .combine)
    }
}

/// A switch row on a Settings card: optional icon, title and subtitle, and a
/// `ThemeSwitchStyle` switch. The whole row height is the tap target, and the
/// change gives a selection haptic.
///
/// Every switch in Settings looks the same, on in `link` and off in
/// `fieldBorder`: with ten tracker switches in a column, the tracker colours'
/// pale off state read too close to on, so trackers show their colour as the
/// dot only.
struct SettingsToggleRow: View {
    let title: String
    var subtitle: String?
    var symbol: AppSymbol?
    /// A tracker's colours: its dot before the title.
    var family: ColorFamily?
    let isOn: Bool
    let onChange: (Bool) -> Void

    init(_ title: String, subtitle: String? = nil, symbol: AppSymbol? = nil, family: ColorFamily? = nil,
         isOn: Bool, onChange: @escaping (Bool) -> Void) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.family = family
        self.isOn = isOn
        self.onChange = onChange
    }

    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .body) private var dotSize: CGFloat = 12

    var body: some View {
        Toggle(isOn: Binding(get: { isOn }, set: { onChange($0) })) {
            label
                .padding(.vertical, 6)
                .frame(minHeight: 56)
        }
        .toggleStyle(ThemeSwitchStyle())
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sensoryFeedback(.selection, trigger: isOn)
    }

    private var label: some View {
        HStack(spacing: 14) {
            if let family {
                Circle()
                    .fill(Color(theme.fixed[family].strong))
                    .frame(width: dotSize, height: dotSize)
                    .frame(width: SettingsRowIcon.size)
                    .accessibilityHidden(true)
            } else if let symbol {
                SettingsRowIcon(symbol: symbol)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .themeFont(.bodyStrong)
                    .foregroundStyle(theme.colors.ink)
                if let subtitle {
                    Text(subtitle)
                        .themeFont(.bodySmall)
                        .foregroundStyle(theme.colors.muted)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A row icon in `ink`, in a column that grows with the text size so titles
/// line up.
struct SettingsRowIcon: View {
    /// The column width at the default text size.
    static let size: CGFloat = 26

    let symbol: AppSymbol
    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = SettingsRowIcon.size

    var body: some View {
        Image(symbol: symbol)
            .font(.body)
            .foregroundStyle(theme.colors.ink)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Dims a row while pressed, at once (Req 11.8), and fills it with `soft`.
struct SettingsRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SettingsRowButtonBody(configuration: configuration)
    }
}

private struct SettingsRowButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .background(configuration.isPressed ? theme.colors.soft : Color.clear)
            .opacity(isEnabled ? 1 : 0.45)
    }
}

/// A page pushed inside Settings: the title in the display face, optional
/// intro text, then the content, on `ground`, scrolling at any text size.
/// The system bar above it shows only the back button, named "Settings".
struct SettingsPageLayout<Content: View>: View {
    let title: String
    var intro: String?
    var savedTitle: String?
    var savedCount: Int
    var scrolls: Bool
    let content: Content

    init(title: String, intro: String? = nil, savedTitle: String? = nil, savedCount: Int = 0, scrolls: Bool = true,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.intro = intro
        self.savedTitle = savedTitle
        self.savedCount = savedCount
        self.scrolls = scrolls
        self.content = content()
    }

    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        container {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                    layout {
                        titleText
                            .frame(maxWidth: .infinity, alignment: .leading)
                        saved
                    }
                    if let intro {
                        Text(intro)
                            .themeFont(.bodySmall)
                            .foregroundStyle(theme.colors.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                content
            }
            .padding(.horizontal, theme.shapes.screenPadding)
            .padding(.top, 4)
            .padding(.bottom, 32)
        }
        .background(theme.colors.ground.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(theme.colors.ground, for: .navigationBar)
    }

    private var titleText: some View {
        Text(title)
            .themeFont(.screenTitle)
            .foregroundStyle(theme.colors.ink)
            .accessibilityAddTraits(.isHeader)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var saved: some View {
        if let savedTitle {
            SavedIndicator(savedTitle, trigger: savedCount)
        }
    }

    @ViewBuilder
    private func container<Inner: View>(@ViewBuilder _ inner: () -> Inner) -> some View {
        if scrolls {
            ScrollView { inner() }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
        } else {
            inner().frame(maxHeight: .infinity, alignment: .top)
        }
    }
}
