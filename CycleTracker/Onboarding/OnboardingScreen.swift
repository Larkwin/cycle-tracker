import CycleTheme
import SwiftUI

/// The layout every onboarding screen shares: its content from the top, and
/// its buttons at the bottom.
///
/// - Up to the largest standard text size, the buttons are pinned to the
///   bottom of the screen (above the keyboard when it is up) and the content
///   scrolls behind them, so Continue and Skip are always in reach.
/// - At accessibility text sizes the pinned buttons would take too much of
///   the screen, so they follow the content and everything scrolls together.
struct OnboardingScreen<Content: View, Actions: View>: View {
    let content: Content
    let actions: Actions

    init(@ViewBuilder content: () -> Content, @ViewBuilder actions: () -> Actions) {
        self.content = content()
        self.actions = actions()
    }

    @Environment(\.theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                inline
            } else {
                pinned
            }
        }
        .foregroundStyle(theme.colors.ink)
        .background(theme.colors.ground.ignoresSafeArea())
    }

    private var pinned: some View {
        ScrollView {
            content
                .padding(.horizontal, theme.shapes.screenPadding)
                .padding(.top, 8)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 6) {
                actions
            }
            .padding(.horizontal, theme.shapes.screenPadding)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .background(theme.colors.ground)
            .background(alignment: .top) {
                // Content scrolling under the buttons fades out rather than
                // stopping at a hard edge.
                LinearGradient(colors: [theme.colors.ground.opacity(0), theme.colors.ground],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 20)
                    .offset(y: -20)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private var inline: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    content
                    Spacer(minLength: 28)
                    VStack(spacing: 6) {
                        actions
                    }
                }
                .padding(.horizontal, theme.shapes.screenPadding)
                .padding(.top, 8)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
    }
}

/// A screen's heading in the display face, and its body in `muted`. The
/// heading is a heading for VoiceOver.
struct OnboardingHeading: View {
    let title: String
    let message: String

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .themeFont(.screenTitle)
                .foregroundStyle(theme.colors.ink)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .themeFont(.body)
                .foregroundStyle(theme.colors.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
