import CycleFeatures
import SwiftUI

/// Insights connected to its view model. It has no controls and no
/// navigation, so it takes no closures.
///
/// The app root (task 10.1) builds the `InsightsViewModel` inside the
/// unlocked scope and passes it in, usually over the same `LogViewModel` as
/// Today and the Calendar so all three show one state. This view calls
/// `run()` while it is shown, which follows the store only when the view
/// model owns its `LogViewModel` (`InsightsViewModel(store:)`); a shared one
/// is run by its owner.
struct InsightsScreen: View {
    let model: InsightsViewModel

    var body: some View {
        InsightsView(content: model.content)
            .task { await model.run() }
    }
}
