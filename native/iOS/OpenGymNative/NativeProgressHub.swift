// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI

struct NativeProgressHub: View {
    private enum Page: Hashable { case history, statistics }
    let store: TrainingStore
    @State private var page = Page.history

    var body: some View {
        VStack(spacing: 0) {
            Picker("app.tab.progress", selection: $page) {
                Text("progress.section.history").tag(Page.history)
                Text("progress.section.statistics").tag(Page.statistics)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .accessibilityIdentifier("progress.sections")

            TabView(selection: $page) {
                NativeHistoryView().tag(Page.history)
                NativeStatsView(store: store).tag(Page.statistics)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
        .nativeNavigationTitle("app.tab.progress")
    }
}
