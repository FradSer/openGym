// SPDX-License-Identifier: AGPL-3.0-or-later
// A deliberately minimal, Apple-default SwiftUI app for iPhone Duo.
// It uses only stock system views, styles and SF Symbols: no custom chrome,
// no posture overlay, no reserved-region padding, no custom sidebar. The
// system alone decides how the tab bar, toolbar and split arrangement appear.
import SwiftUI

@main
struct DuoReferenceApp: App {
    var body: some Scene {
        WindowGroup {
            ReferenceRootView()
        }
    }
}

/// A plain `TabView` with seven system tabs. This mirrors the tab count of the
/// openGym app so the two screenshots can be compared directly.
struct ReferenceRootView: View {
    @State private var selection = 0

    var body: some View {
        TabView(selection: $selection) {
            ForEach(ReferenceSection.allCases) { section in
                NavigationStack {
                    ReferenceListView(section: section)
                }
                .tabItem {
                    Label(section.title, systemImage: section.symbol)
                }
                .tag(section.tag)
            }
        }
    }
}

enum ReferenceSection: Int, CaseIterable, Identifiable {
    case home = 0, plan, start, stats, exercises, history, settings

    var id: Int { rawValue }
    var tag: Int { rawValue }

    var title: String {
        switch self {
        case .home: "Home"
        case .plan: "Plan"
        case .start: "Start"
        case .stats: "Stats"
        case .exercises: "Exercises"
        case .history: "History"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house"
        case .plan: "calendar"
        case .start: "play.circle.fill"
        case .stats: "chart.bar"
        case .exercises: "dumbbell"
        case .history: "clock.arrow.circlepath"
        case .settings: "gearshape"
        }
    }

    /// Plain rows so the screenshot shows genuine system List rendering.
    var rows: [String] {
        switch self {
        case .home: ["This week", "Today · Pull Day", "Start", "Choose a different workout", "Check in", "Body weight"]
        case .plan: ["Pull Day", "Push Day", "Leg Day", "New routine"]
        case .start: ["Free workout", "From a routine", "From history"]
        case .stats: ["Volume", "Estimated 1RM", "Frequency", "Body weight"]
        case .exercises: ["Barbell", "Dumbbell", "Bodyweight", "Machine", "Cable"]
        case .history: ["November", "October", "September"]
        case .settings: ["Profile", "Units", "Appearance", "Data & backup", "About"]
        }
    }
}

struct ReferenceListView: View {
    let section: ReferenceSection

    var body: some View {
        List {
            Section {
                ForEach(section.rows, id: \.self) { row in
                    Label(row, systemImage: section.symbol)
                }
            } header: {
                Text(section.title)
            } footer: {
                Text("Standard SwiftUI List, Label and NavigationStack. No custom styling.")
            }
        }
        .navigationTitle(section.title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add", systemImage: "plus") {}
            }
        }
    }
}
