import CycleCore
import CycleTheme
import SwiftUI

/// The privacy summary (Req 9.9), reachable from Welcome and from Settings
/// (task 8.10). The design has no artboard for it yet, so it is a plain,
/// readable page: an icon, the title "How we look after your data", and
/// `Copy.privacySummary` one paragraph at a time. CopyLintTests keep that
/// text within 200 words and make sure it says data can't be recovered from
/// a lost or replaced phone.
///
/// It scrolls at any text size. Pass `onClose` to show a "Done" button, as
/// a sheet needs; leave it out when the page is pushed in a navigation stack.
///
///     .sheet(isPresented: $showsPrivacy) {
///         PrivacySummaryView { showsPrivacy = false }
///             .presentationDragIndicator(.visible)
///     }
struct PrivacySummaryView: View {
    var onClose: (() -> Void)?

    init(onClose: (() -> Void)? = nil) {
        self.onClose = onClose
    }

    @Environment(\.theme) private var theme
    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 30

    private var paragraphs: [String] {
        render(.privacySummary, lexicon: Lexicon())
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Image(symbol: .privacy)
                    .font(.system(size: iconSize, weight: .regular))
                    .foregroundStyle(theme.colors.link)
                    .frame(width: iconSize * 1.9, height: iconSize * 1.9)
                    .background(Circle().fill(theme.colors.soft))
                    .accessibilityHidden(true)
                Text(render(.welcomePrivacyLink, lexicon: Lexicon()))
                    .themeFont(.screenTitle)
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                    Text(paragraph)
                        .themeFont(.body)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let onClose {
                    PrimaryButton(render(.commonDone, lexicon: Lexicon()), action: onClose)
                        .padding(.top, 8)
                }
            }
            .foregroundStyle(theme.colors.ink)
            .padding(.horizontal, theme.shapes.screenPadding + 4)
            .padding(.top, 32)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(theme.colors.ground.ignoresSafeArea())
    }
}
