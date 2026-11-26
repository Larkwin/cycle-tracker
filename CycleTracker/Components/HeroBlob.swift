import CycleTheme
import SwiftUI

/// The organic hero shape: an `accent` blob over a `soft` blob rotated −8°
/// (design.md, "Shape and spacing"), with content centred on it in
/// `onAccentPrimary`. VoiceOver reads the whole hero as one element.
///
/// Use `onAccentPrimary` and `onAccent` for text inside, and `Pill` styles
/// made for `accent`. The shape grows with its content, so it follows
/// Dynamic Type.
///
/// When `pulse` changes, the blob scales from 0.96 to 1 with the
/// `.logConfirmation` motion token, or not at all with Reduce Motion
/// (design.md, "Motion").
///
///     HeroBlob(pulse: isTodayLogged) { Text("Day 1") }
struct HeroBlob<Content: View, Pulse: Equatable>: View {
    let pulse: Pulse
    var minHeight: CGFloat
    /// Space above and below the content at the default text size. The blob
    /// narrows towards its top and bottom, so this keeps text on the shape.
    var verticalPadding: CGFloat
    let content: Content

    init(pulse: Pulse, minHeight: CGFloat = 250, verticalPadding: CGFloat = 40,
         @ViewBuilder content: () -> Content) {
        self.pulse = pulse
        self.minHeight = minHeight
        self.verticalPadding = verticalPadding
        self.content = content()
    }

    @Environment(\.theme) private var theme
    @Environment(\.motionPolicy) private var motion
    /// A start-up animation playing over Today hands over to the hero frame by
    /// frame (StartUpPlayer.swift). Only Today's hero follows it.
    @Environment(StartUpPlayback.self) private var playback: StartUpPlayback?
    @Environment(\.publishesTodayAnchors) private var isToday
    @State private var scale: CGFloat = 1
    /// 1 at the default text size, growing with Dynamic Type, so larger text
    /// moves further in from the blob's curved edge.
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1

    var body: some View {
        let handover = isToday && playback?.isFinished == false ? playback?.heroOverride : nil
        content
            .opacity(handover?.contentOpacity ?? 1)
            .offset(y: handover?.contentOffsetY ?? 0)
            .foregroundStyle(theme.colors.onAccentPrimary)
            .multilineTextAlignment(.center)
            .todayAnchor(.heroContent)
            .padding(.horizontal, 36 * min(textScale, 1.6))
            .padding(.vertical, verticalPadding * min(textScale, 2.2))
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .todayAnchor(.hero)
            .background {
                ZStack {
                    OrganicBlobShape.heroBack
                        .fill(theme.colors.soft)
                        .scaleEffect(x: 1.0, y: 0.97)
                        .rotationEffect(.degrees(-8))
                        .opacity(handover?.backOpacity ?? 1)
                    (handover?.front ?? .heroFront)
                        .fill(theme.colors.accent)
                        .scaleEffect(x: handover?.frontScale.width ?? 1, y: handover?.frontScale.height ?? 1)
                        .opacity(handover?.frontOpacity ?? 1)
                }
                .scaleEffect(scale)
                .accessibilityHidden(true)
            }
            .accessibilityElement(children: .combine)
            .onChange(of: pulse) {
                guard motion.duration(.logConfirmation) > 0 else { return }
                var instant = Transaction()
                instant.disablesAnimations = true
                withTransaction(instant) { scale = 0.96 }
                Task { @MainActor in
                    motion.perform(.logConfirmation) { scale = 1 }
                }
            }
    }
}

extension HeroBlob where Pulse == Bool {
    /// A hero that never pulses.
    init(minHeight: CGFloat = 250, verticalPadding: CGFloat = 40, @ViewBuilder content: () -> Content) {
        self.init(pulse: false, minHeight: minHeight, verticalPadding: verticalPadding, content: content)
    }
}
