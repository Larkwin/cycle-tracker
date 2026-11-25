#if DEBUG
import CycleTheme
import SwiftUI

/// The start-up preview (DEBUG `-StartUpPreview`): a sample Today in a costume
/// with a start-up sequence held at one drawing, a sequence and theme picker,
/// and a frame slider. With `-StartUpFrame <n>` it opens on that drawing with
/// the controls hidden, for screenshots. A tap on the scene skips to the end,
/// as in the app.
struct StartUpPreviewScreen: View {
    @State private var themeID: ThemeID = .costumeElevator
    @State private var sequenceName = "Test"
    @State private var frame = Double(DebugLaunchOptions.startUpFrame ?? 0)
    @State private var showsControls = DebugLaunchOptions.startUpFrame == nil

    private var theme: Theme { themeID.theme }

    /// The test sequence, and each costume's own once it has one.
    private var sequences: [(name: String, startUp: StartUp)] {
        [("Test", StartUp(StartUpTestSequence(variant: CostumeVariant(themeID: themeID))))]
            + Theme.costumes.compactMap { theme in theme.startUp.map { (theme.name, $0) } }
    }

    private var startUp: StartUp {
        (sequences.first { $0.name == sequenceName } ?? sequences[0]).startUp
    }

    var body: some View {
        let startUp = self.startUp
        let playback = StartUpPlayback(startUp, frozenFrame: Int(frame))
        TodayView(content: TodayPreviewFixture.estimate)
            .modifier(TodayPreviewChrome(theme: theme))
            .environment(playback)
            .pinnedAppearance(theme)
            .id("\(themeID.rawValue)-\(sequenceName)-\(Int(frame))")
            .overlay(alignment: .top) {
                if showsControls {
                    controls(lastFrame: startUp.sequence.lastFrame)
                } else {
                    Button("Controls") { showsControls = true }
                        .font(.caption)
                        .opacity(0.02)
                }
            }
    }

    private func controls(lastFrame: Int) -> some View {
        VStack(spacing: 8) {
            Picker("Theme", selection: $themeID) {
                ForEach(Theme.costumes) { Text($0.name).tag($0.id) }
            }
            .pickerStyle(.segmented)
            Picker("Sequence", selection: $sequenceName) {
                ForEach(sequences, id: \.name) { Text($0.name).tag($0.name) }
            }
            .pickerStyle(.segmented)
            HStack {
                Text("Frame \(Int(frame)) · \(String(format: "%.2f", frame / 12)) s")
                    .font(.caption.monospacedDigit())
                Slider(value: $frame, in: 0...Double(lastFrame), step: 1)
                Button("Hide") { showsControls = false }
                    .font(.caption)
            }
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 12)
    }
}
#endif
