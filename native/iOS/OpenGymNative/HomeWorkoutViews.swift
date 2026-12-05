// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import Charts
import OpenGymCore

struct HomeDashboardView: View {
    @Environment(TrainingStore.self) private var store
    @Binding var showSettings: Bool
    @Binding var showStartWorkout: Bool
    @Binding var showActiveWorkout: Bool
    @State private var selectedDay = Date()

    init(showSettings: Binding<Bool>,
         showStartWorkout: Binding<Bool>,
         showActiveWorkout: Binding<Bool>) {
        self._showSettings = showSettings
        self._showStartWorkout = showStartWorkout
        self._showActiveWorkout = showActiveWorkout
    }

    private var workouts: [Workout] { store.backup?.workouts ?? [] }
    private var day: String { Self.dayString(selectedDay) }
    static func dayString(_ date: Date) -> String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"; return formatter.string(from: date)
    }

    private var latestValidWeight: HomeVisualData.WeightPoint? {
        HomeVisualData.weights(store.backup?.raw["bodyweight"]?.array ?? [], unit: store.backup?.unit ?? "kg").points.last
    }

    private func highlight(_ title: LocalizedStringKey, value: String, symbol: String, tone: NativeHealthTone) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            NativeHealthIcon(systemName: symbol, tone: tone)
            Text(value).font(.title2.bold()).monospacedDigit().foregroundStyle(.primary)
            Text(title).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(minWidth: 108, maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .nativeHealthCard(tone)
    }

    private var quickHighlights: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
                NavigationLink { NativeHistoryView() } label: {
                    highlight("home.highlights.workouts", value: workouts.count.formatted(), symbol: "figure.strengthtraining.traditional", tone: .training)
                }.accessibilityIdentifier("home.highlight.history")
                NavigationLink { PlansView() } label: {
                    highlight("app.tab.plans", value: HomeSchedule.routines(store.backup).count.formatted(), symbol: "list.bullet.clipboard.fill", tone: .plans)
                }.accessibilityIdentifier("home.highlight.plans")
                NavigationLink { NativeBodyweightView(store: store) } label: {
                    highlight("Body weight", value: latestValidWeight.map { $0.weight.formatted(.number.precision(.fractionLength(0...1))) + " " + (store.backup?.unit ?? "kg") } ?? "—", symbol: "scalemass.fill", tone: .body)
                }.accessibilityIdentifier("home.highlight.weight")
            }
            .buttonStyle(.plain)
        }
        .scrollIndicators(.hidden)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text(Date(), format: .dateTime.weekday(.wide).month(.wide).day())
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                quickHighlights

                // Keep the primary workout action ahead of the calendar.
                HomeWeekStripCard(
                    selectedDay: $selectedDay,
                    showStartSheet: $showStartWorkout,
                    showActiveWorkout: $showActiveWorkout
                )

                HomeRecentWorkoutsCard()

                HomeGymCheckInCard()

                HomeWeightCard(store: store)

                HomeStreakCard(selectedDay: $selectedDay)

            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
        }
        .background(.background.secondary, ignoresSafeAreaEdges: .all)
        .nativeNavigationTitle("app.tab.today")
        .navigationBarTitleDisplayMode(.large)
        .accessibilityIdentifier("home.dashboardScrollView")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("app.tab.settings", systemImage: "gearshape") { showSettings = true }
                    .frame(minWidth: 44, minHeight: 44)
            }
        }
    }
}

struct HomeWeekStripCard: View {
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var dayDiameter: CGFloat = 32
    @ScaledMetric(relativeTo: .caption2) private var weekdayMinimumWidth: CGFloat = 60
    @Environment(TrainingStore.self) private var store
    @Binding var selectedDay: Date
    @Binding var showStartSheet: Bool
    @Binding var showActiveWorkout: Bool
    @State private var weekOffset: Int = 0
    @State private var weighing = false
    @State private var openingWorkout = false

    private var heroLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
    }

    private var today: Date { Date() }
    private var workouts: [Workout] { store.backup?.workouts ?? [] }
    private var doneDays: Set<String> { Set(workouts.map(\.date)) }

    private var currentWeekDays: [Date] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = (store.backup?.raw["weekStart"]?.number == 0) ? 1 : 2
        let baseDate = calendar.date(byAdding: .weekOfYear, value: weekOffset, to: today) ?? today
        let startOfWeek = calendar.dateInterval(of: .weekOfYear, for: baseDate)?.start ?? baseDate
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: startOfWeek) }
    }

    private var weekLabel: String {
        guard let first = currentWeekDays.first, let last = currentWeekDays.last else { return "" }
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated).locale(locale)
        return "\(first.formatted(style)) – \(last.formatted(style))"
    }

    private func dayAbbrev(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).locale(locale))
    }

    private var effectiveRoutineIDs: [String] {
        HomeSchedule.effective(store.backup, date: Date())
    }

    private var todayRoutine: [String: JSONValue]? {
        guard let first = effectiveRoutineIDs.first else { return nil }
        return HomeSchedule.routines(store.backup).first { $0["id"]?.string == first }
    }

    private func startRoutine(_ routine: [String: JSONValue], weight: Double?) -> Bool {
        guard routine["id"]?.string != nil,
              store.perform({ try $0.startRoutines(ids: effectiveRoutineIDs, bodyweight: weight) }) else { return false }
        if !weighing { openingWorkout = true }
        return true
    }

    private var weekdayButtons: some View {
        ForEach(currentWeekDays, id: \.self) { d in
            let iso = HomeDashboardView.dayString(d)
            let isToday = Calendar.current.isDateInToday(d)
            let isSelected = Calendar.current.isDate(d, inSameDayAs: selectedDay)
            let isDone = doneDays.contains(iso)
            let isPlanned = !HomeSchedule.effective(store.backup, date: d).isEmpty

            Button {
                selectedDay = d
            } label: {
                VStack(spacing: 6) {
                    Text(dayAbbrev(d))
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)

                    ZStack {
                        if isToday {
                            Circle()
                                .fill(Color.accentColor.opacity(0.18))
                                .frame(width: dayDiameter, height: dayDiameter)
                            Text("\(Calendar.current.component(.day, from: d))")
                                .font(.subheadline.bold())
                                .foregroundStyle(.primary)
                        } else if isSelected {
                            Circle()
                                .strokeBorder(Color.primary, lineWidth: 2)
                                .frame(width: dayDiameter, height: dayDiameter)
                            Text("\(Calendar.current.component(.day, from: d))")
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                        } else {
                            Text("\(Calendar.current.component(.day, from: d))")
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .frame(width: dayDiameter, height: dayDiameter)
                        }
                    }

                    // Dot indicator
                    Circle()
                        .fill(isDone ? NativeHealthTone.training.color : (isPlanned ? NativeHealthTone.plans.color : Color.clear))
                        .frame(width: 5, height: 5)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .nativeActionTarget()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.weekday." + iso)
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 16) {
                if let active = store.backup?.active {
                    heroLayout {
                        NativeHealthHero(systemName: "figure.strengthtraining.traditional", tone: .training, size: 76)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(active.name).font(.headline).fixedSize(horizontal: false, vertical: true)
                            Text("home.workout.completedSets \(active.completedSetCount)").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    Button { showActiveWorkout = true } label: {
                        Label("home.action.resume", systemImage: "play.fill")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("home.resumeWorkout")
                } else if let routine = todayRoutine {
                    heroLayout {
                        NativeHealthHero(systemName: "figure.strengthtraining.traditional", tone: .training, size: 76)
                        Text(HomeSchedule.routines(store.backup)
                            .filter { effectiveRoutineIDs.contains($0["id"]?.string ?? "") }
                            .compactMap { $0["name"]?.string }.joined(separator: " + "))
                            .font(.headline).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        MiniRoutineBodyMap(routines: HomeSchedule.routines(store.backup)
                            .filter { effectiveRoutineIDs.contains($0["id"]?.string ?? "") }, backup: store.backup)
                    }
                    Button {
                        if store.backup?.raw["weighIn"]?.bool == false { _ = startRoutine(routine, weight: nil) }
                        else { weighing = true }
                    } label: {
                        Label("home.action.start", systemImage: "play.fill")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("home.startPlannedWorkout")
                } else {
                    heroLayout {
                        NativeHealthHero(systemName: "moon.zzz.fill", tone: .training, size: 76)
                        Text("Rest day").font(.title3.bold()).foregroundStyle(.primary)
                        Spacer(minLength: 0)
                    }
                    Button { showStartSheet = true } label: {
                        Label("home.action.start", systemImage: "play.fill")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("home.startWorkout")
                }

                if store.backup?.active == nil, todayRoutine != nil {
                    Button { showStartSheet = true } label: {
                        Label("home.action.choose", systemImage: "arrow.triangle.2.circlepath")
                            .frame(maxWidth: .infinity)
                            .nativeActionTarget()
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("home.chooseWorkout")
                }
            }
            .padding(16)
            .nativeHealthCard(.training)

            VStack(alignment: .leading, spacing: 12) {
                // Week navigation header
                HStack {
                    Button { weekOffset -= 1 } label: {
                        Label("home.calendar.previousWeek", systemImage: "chevron.left")
                            .labelStyle(.iconOnly)
                            .nativeActionTarget()
                    }
                    .accessibilityIdentifier("home.calendar.previousWeek")
                    Spacer()
                    Group {
                        if weekOffset == 0 { Text("home.calendar.thisWeek") }
                        else { Text(weekLabel) }
                    }.font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        .accessibilityIdentifier("home.calendar.weekLabel")
                    Spacer()
                    Button { weekOffset += 1 } label: {
                        Label("home.calendar.nextWeek", systemImage: "chevron.right")
                            .labelStyle(.iconOnly)
                            .nativeActionTarget()
                    }
                    .accessibilityIdentifier("home.calendar.nextWeek")
                }
                .buttonStyle(.plain)

                // Reflow only at accessibility sizes; keep the familiar week strip
                // at standard sizes without shrinking the user's preferred text.
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: max(weekdayMinimumWidth, dayDiameter)), spacing: 12)], spacing: 16) {
                            weekdayButtons
                        }
                    } else {
                        HStack(spacing: 0) { weekdayButtons }
                    }
                }
                .accessibilityIdentifier("home.weekstrip")

            }
            .padding(16)
            .nativeHealthCard(.plans)
        }
        .navigationDestination(isPresented: $openingWorkout) { ActiveWorkoutView() }
        .sheet(isPresented: $weighing, onDismiss: {
            if store.backup?.active != nil { openingWorkout = true }
        }) {
            NativeSessionWeighIn { weight in
                guard let routine = todayRoutine else { return false }
                return startRoutine(routine, weight: weight)
            }
        }
    }
}

struct HomeGymCheckInCard: View {
    @Environment(TrainingStore.self) private var store
    var body: some View {
        if store.backup?.raw["checkIn"]?.bool != false {
            NavigationLink {
                NativeCheckInView(store: store)
            } label: {
                HStack(spacing: 14) {
                    NativeHealthIcon(systemName: "qrcode", tone: .library)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("At the gym").font(.caption2.bold()).foregroundStyle(.secondary)
                        Text("Check in").font(.headline).foregroundStyle(.primary)
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.subheadline.bold())
                        .foregroundStyle(.tertiary)
                }
                .padding(16)
                .nativeHealthCard(.library)
            }
            .buttonStyle(.plain)
        }
    }
}

struct HomeWeightCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let store: TrainingStore
    @State private var showWeighIn = false
    @State private var showGoalSheet = false

    private var unit: String { store.backup?.unit ?? "kg" }
    private var rawWeights: [[String: JSONValue]] { (store.backup?.raw["bodyweight"]?.array ?? []).compactMap(\.object) }
    private var latestWeight: [String: JSONValue]? {
        rawWeights.max(by: { ($0["d"]?.string ?? "") < ($1["d"]?.string ?? "") })
    }
    private var prevWeight: [String: JSONValue]? {
        let sorted = rawWeights.sorted(by: { ($0["d"]?.string ?? "") < ($1["d"]?.string ?? "") })
        return sorted.count > 1 ? sorted[sorted.count - 2] : nil
    }
    private var delta: Double? {
        guard let cur = latestWeight?["w"]?.number, let prev = prevWeight?["w"]?.number else { return nil }
        return cur - prev
    }
    private var targetWeight: Double? {
        guard let n = store.backup?.raw["targetW"]?.number, n.isFinite, n > 0 else { return nil }
        return n
    }

    var body: some View {
        if store.backup?.raw["showWeightCard"]?.bool != false {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    NativeHealthIcon(systemName: "scalemass.fill", tone: .body)
                    Text("Body weight").font(.headline).foregroundStyle(.primary)
                    Spacer()
                }
                NativeActionRow {
                    if let target = targetWeight {
                        Button { showGoalSheet = true } label: {
                            Label(target.formatted(), systemImage: "target")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .nativeActionTarget()
                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("目标体重")
                        .accessibilityValue(Text(verbatim: target.formatted() + " " + unit))
                        .accessibilityHint("编辑")
                        .accessibilityIdentifier("home.weight.editGoal")
                    }
                    Button { showWeighIn = true } label: {
                        Label("Log", systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .nativeActionTarget()
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home.weight.log")
                }
                .foregroundStyle(Color.accentColor)

                // Big number & delta
                if let latest = latestWeight, let w = latest["w"]?.number {
                    let numberLayout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                    numberLayout {
                        Text("\(w.formatted())")
                            .font(.largeTitle.bold()).monospacedDigit()
                            .foregroundStyle(.primary)
                        Text(unit)
                            .font(.title3)
                            .foregroundStyle(.secondary)

                        if let d = delta, abs(d) >= 0.05 {
                            HStack(spacing: 2) {
                                Image(systemName: d > 0 ? "arrow.up" : "arrow.down")
                                Text((abs(d)).formatted(.number.precision(.fractionLength(1)).grouping(.never)))
                            }
                            .font(.subheadline.bold())
                            .foregroundStyle(NativeHealthTone.body.color)
                        }

                        Spacer()

                        if let dateStr = latest["d"]?.string {
                            Text(dateStr).font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    if let target = targetWeight {
                        let diff = w - target
                        HStack(spacing: 4) {
                            Image(systemName: "target").font(.caption2)
                            if diff > 0 {
                                Text("home.weight.goalLose \(target.formatted()) \(unit) \((abs(diff)).formatted(.number.precision(.fractionLength(1)).grouping(.never))) \(unit)")
                            } else {
                                Text("home.weight.goalGain \(target.formatted()) \(unit) \((abs(diff)).formatted(.number.precision(.fractionLength(1)).grouping(.never))) \(unit)")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(NativeHealthTone.body.color)
                    }

                    // Chart
                    HomeBodyweightChartContent(store: store)

                    // All weigh-ins link
                    HStack {
                        Spacer()
                        NavigationLink {
                            NativeBodyweightView(store: store)
                        } label: {
                            HStack(spacing: 2) {
                                Text("All weigh-ins")
                                Image(systemName: "chevron.right")
                            }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                        }
                    }
                } else {
                    Text("No weigh-ins yet. Log your weight to start the curve.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
            }
            .padding(16)
            .nativeHealthCard(.body)
            .sheet(isPresented: $showWeighIn) {
                NavigationStack {
                    NativeBodyweightView(store: store)
                }
            }
            .sheet(isPresented: $showGoalSheet) {
                NavigationStack {
                    HomeGoalsSection()
                }
            }
        }
    }
}

struct HomeBodyweightChartContent: View {
    let store: TrainingStore
    @State private var selected: Date?
    private var unit: String { store.backup?.unit ?? "kg" }
    private var values: HomeVisualData.Weights { HomeVisualData.weights(store.backup?.raw["bodyweight"]?.array ?? [], unit: unit) }
    private var points: [HomeVisualData.WeightPoint] { Array(values.points.suffix(30)) }
    private var goal: Double? { guard let n = store.backup?.raw["targetW"]?.number, n.isFinite, n > 0, n <= 10000 else { return nil }; return n }
    private var chartDomain: ClosedRange<Double> {
        let weights = points.map(\.weight) + (goal.map { [$0] } ?? [])
        let low = weights.min() ?? 0, high = weights.max() ?? 1
        let padding = max((high - low) * 0.15, 1)
        return max(0, low - padding)...(high + padding)
    }

    var body: some View {
        if points.isEmpty {
            EmptyView()
        } else {
            Chart {
                ForEach(points) { point in
                    LineMark(x: .value("Date", point.date), y: .value(unit, point.weight))
                        .foregroundStyle(NativeHealthTone.body.color)
                    AreaMark(x: .value("Date", point.date), y: .value(unit, point.weight))
                        .foregroundStyle(LinearGradient(colors: [NativeHealthTone.body.color.opacity(0.2), Color.clear], startPoint: .top, endPoint: .bottom))
                    PointMark(x: .value("Date", point.date), y: .value(unit, point.weight))
                        .foregroundStyle(NativeHealthTone.body.color)
                        .symbolSize(14)
                }
                if let goal {
                    RuleMark(y: .value("Goal", goal))
                        .foregroundStyle(NativeHealthTone.body.color.opacity(0.65))
                        .lineStyle(StrokeStyle(dash: [4, 4]))
                }
            }
            .chartYScale(domain: chartDomain)
            .chartXSelection(value: $selected)
            .frame(height: 120)
        }
    }
}

struct HomeStreakCard: View {
    @Environment(TrainingStore.self) private var store
    @Binding var selectedDay: Date
    private var workouts: [Workout] { store.backup?.workouts ?? [] }
    private var streak: Int {
        let dates = Set(workouts.map(\.date))
        if dates.isEmpty { return 0 }
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        var current = Date()
        var count = 0
        while true {
            guard let interval = calendar.dateInterval(of: .weekOfYear, for: current) else { break }
            let weekDays = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: interval.start) }.map(HomeDashboardView.dayString)
            if weekDays.contains(where: { dates.contains($0) }) {
                count += 1
                guard let prev = calendar.date(byAdding: .weekOfYear, value: -1, to: current) else { break }
                current = prev
            } else {
                break
            }
        }
        return count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                NativeHealthIcon(systemName: "flame.fill", tone: .training)
                Text("home.streak.weeks \(streak)")
                    .font(.title3.bold())
                Spacer()
            }

            TrainingActivityHeatmap(workouts: workouts, selectedDay: $selectedDay)
        }
        .padding(16)
        .nativeHealthCard(.training)
    }
}

struct HomeRecentWorkoutsCard: View {
    @Environment(TrainingStore.self) private var store
    private var workouts: [Workout] { store.backup?.workouts ?? [] }
    var body: some View {
        if !workouts.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    NativeHealthIcon(systemName: "clock.arrow.circlepath", tone: .progress)
                    Text("Recent workouts").font(.headline)
                    Spacer()
                    NavigationLink {
                        NativeHistoryView()
                    } label: {
                        Label("home.history.all", systemImage: "chevron.right")
                            .font(.subheadline).frame(minHeight: 44)
                    }
                }

                ForEach(Array(workouts.sorted { $0.date > $1.date }.prefix(3))) { workout in
                    NavigationLink {
                        WorkoutReadView(workout: workout)
                    } label: {
                        WorkoutListLabel(workout: workout)
                    }
                    .buttonStyle(.plain)
                    if workout.id != workouts.sorted(by: { $0.date > $1.date }).prefix(3).last?.id {
                        Divider()
                    }
                }
            }
            .padding(16)
            .nativeHealthCard(.progress)
        }
    }
}

struct WorkoutListLabel: View {
    let workout: Workout
    var body: some View {
        HStack(spacing: 12) {
            NativeWorkoutMediaThumbnail(workoutID:workout.id)
                .frame(width: 52, height: 52)
                .background(NativeHealthTone.training.color.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(workout.name).font(.headline)
                Text("home.workout.details \(workout.date) \(workout.entries.count) \(workout.completedSetCount)")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 3)
    }
}

struct NativeHistoryView: View {
    @Environment(TrainingStore.self) private var store
    @State private var query = ""
    @State private var dateFilter = false
    @State private var start = Calendar.current.date(byAdding: .month, value: -1, to: .now) ?? .now
    @State private var end = Date()
    @State private var ascending = false
    @State private var showLog = false
    @State private var report = false
    private var workouts: [Workout] {
        (store.backup?.workouts ?? []).filter { workout in
            let matches = query.isEmpty || workout.name.localizedCaseInsensitiveContains(query) || workout.entries.contains { $0.id.localizedCaseInsensitiveContains(query) }
            return matches && (!dateFilter || (workout.date >= HomeDashboardView.dayString(start) && workout.date <= HomeDashboardView.dayString(end)))
        }.sorted { lhs, rhs in
            if lhs.date == rhs.date { return ascending ? (lhs.start ?? 0) < (rhs.start ?? 0) : (lhs.start ?? 0) > (rhs.start ?? 0) }
            return ascending ? lhs.date < rhs.date : lhs.date > rhs.date
        }
    }
    private var notes: [(String, String)] {
        let trained = Set((store.backup?.workouts ?? []).map(\.date))
        return (store.backup?.raw["dayNotes"]?.object ?? [:]).compactMap { key, value in
            guard !trained.contains(key), !dateFilter || (key >= HomeDashboardView.dayString(start) && key <= HomeDashboardView.dayString(end)) else { return nil }
            let text = value.string ?? value.object?["text"]?.string ?? value.object?["note"]?.string ?? ""
            guard !text.isEmpty, query.isEmpty || text.localizedCaseInsensitiveContains(query) else { return nil }
            return (key, text)
        }.sorted { ascending ? $0.0 < $1.0 : $0.0 > $1.0 }
    }
    var body: some View {
        List {
            Section {
                NativeHealthMetric(title: "训练次数", value: String(workouts.count),
                                   systemName: "clock.arrow.circlepath", tone: .progress)
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("history.summary")
                    .listRowBackground(NativeHealthCardBackground(tone: .progress))
                    .listRowSeparator(.hidden)
            }
            Section {
                DisclosureGroup("history.filters") {
                    Toggle("限定日期", isOn: $dateFilter)
                    if dateFilter {
                        DatePicker("从", selection: $start, in: ...end, displayedComponents: .date)
                        DatePicker("至", selection: $end, in: start..., displayedComponents: .date)
                    }
                    Toggle("最早优先", isOn: $ascending)
                    if dateFilter || ascending || !query.isEmpty {
                        Button("history.clearFilters") { dateFilter = false; ascending = false; query = "" }
                    }
                }
                if dateFilter { Label("history.filters.active", systemImage: "line.3.horizontal.decrease").font(.caption).foregroundStyle(.secondary) }
            }
            Section {
                if workouts.isEmpty {
                    if !query.isEmpty || dateFilter { ContentUnavailableView.search(text: query) }
                    else { ContentUnavailableView("history.empty.title", systemImage: "clock.arrow.circlepath", description: Text("history.empty.message")) }
                }
                ForEach(workouts) { workout in
                    NavigationLink { WorkoutReadView(workout: workout) } label: { WorkoutListLabel(workout: workout) }
                }
            } header: {
                NativeHealthSectionLabel(title: "\(workouts.count) 次训练",
                                         systemName: "list.bullet.rectangle", tone: .progress)
            }
            if !notes.isEmpty {
                Section {
                    ForEach(notes, id: \.0) { date, note in VStack(alignment: .leading) { Text(date).font(.caption); Text(note) } }
                } header: {
                    NativeHealthSectionLabel(title: "休息日备注", systemName: "note.text", tone: .neutral)
                }
            }
        }.nativeNavigationTitle("历史").nativeSearchable(text: $query, prompt: "训练名称或动作 ID")
        .listStyle(.insetGrouped)
        .toolbar { Button("图形报告",systemImage:"chart.bar.doc.horizontal"){report=true};Button("补录训练", systemImage: "plus") { showLog = true } }
        .sheet(isPresented:$report){NativeGraphicalReportView(store:store)}
        .sheet(isPresented: $showLog) { HistorySessionEditor(workout: nil) }
    }
}

/// Human-readable summary of supported fields; unknown fields remain preserved in JSON.
struct AdvancedSetSummary: View {
    let raw: [String: JSONValue]
    let unit: String
    var target: [String: JSONValue] = [:]
    private func numeric(_ key: String) -> String {
        let value = key == "sec" ? (raw["sec"] ?? raw["seconds"] ?? raw["durationSec"]) : raw[key]
        return value?.number?.formatted() ?? "—"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            let mode = SetSemantics.mode(raw, target: target)
            if mode == "time" { Text("\(numeric("w")) \(unit) · \(numeric("sec")) 秒") }
            else if mode == "cardio" { Text("\(numeric("min")) 分钟 · \(numeric("speed")) km/h（原始记录单位）") }
            else { Text("\(numeric("w")) \(unit) × \(numeric("r")) 次") }
            if raw["phase"]?.string == "warmup" || raw["warmup"]?.bool == true { Label("热身", systemImage: "flame").font(.caption) }
            if raw["failure"]?.bool == true { Text("力竭").font(.caption) }
            if let sides = raw["sides"]?.object {
                ForEach(["L", "R"], id: \.self) { key in
                    if let side = sides[key]?.object {
                        Text("\(NativeLocalization.lookup(key == "L" ? "set.side.left" : "set.side.right"))：\(side["w"]?.number?.formatted() ?? "—") \(unit) × \(side["r"]?.number?.formatted() ?? "—") 次")
                    }
                }
            }
            if let drops = raw["drops"]?.array, !drops.isEmpty {
                let summary = drops.compactMap { item -> String? in
                    guard let d = item.object else { return nil }; return "\(d["w"]?.number?.formatted() ?? "—") × \(d["r"]?.number?.formatted() ?? "—")"
                }.joined(separator: " / ")
                Text("set.drops \(summary)").font(.caption)
            }
            if let clusters = raw["clusters"]?.array, !clusters.isEmpty {
                let summary = clusters.compactMap { item -> String? in
                    guard let c = item.object else { return nil }; return NativeLocalization.string("set.cluster \(c["r"]?.number?.formatted() ?? "—") \(c["restSec"]?.number?.formatted() ?? "—")")
                }.joined(separator: " / ")
                Text("set.clusters \(summary)").font(.caption)
            }
            if let note = raw["note"]?.string, !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct SetEditorView: View {
    @Environment(TrainingStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let entryIndex: Int
    let setIndex: Int?
    @State private var draft: [String: JSONValue]
    @State private var deleteConfirmation = false
    init(entryIndex: Int, setIndex: Int?, initial: [String: JSONValue], target: [String: JSONValue] = [:]) {
        self.entryIndex = entryIndex; self.setIndex = setIndex
        var normalized = initial
        if normalized["mode"] == nil { normalized["mode"] = .string(SetSemantics.mode(initial, target: target)) }
        if normalized["sec"] == nil, let seconds = initial["seconds"] ?? initial["durationSec"] { normalized["sec"] = seconds }
        _draft = State(initialValue: normalized)
    }
    var body: some View {
        Form {
            if let error = store.error { Section("未保存") { Text(NativeLocalization.lookup(error)).foregroundStyle(.red) } }
            Section {
                SetFieldsView(raw: $draft, allowShape: setIndex == nil)
            }
            if let sides = draft["sides"]?.object {
                ForEach(["L", "R"], id: \.self) { side in
                    Section(LocalizedStringKey(side == "L" ? "左侧" : "右侧")) {
                        SetFieldsView(raw: Binding(get: { draft["sides"]?.object?[side]?.object ?? [:] }, set: { value in
                            var updated = draft["sides"]?.object ?? sides; updated[side] = .object(value); draft["sides"] = .object(updated)
                        }), allowShape: false)
                    }
                }
            }
            Section {
                Text("保存保留未修改字段；复杂组按实际数据记录，计时请从组旁按钮启动；不运行自动进阶或超级组流程。单侧完成按钮明确同时完成左右两侧。")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("保存") {
                    var fields = draft; fields.removeValue(forKey: "done"); fields.removeValue(forKey: "at")
                    let success = store.perform { repository in
                        if let setIndex { try repository.updateActiveSet(entryIndex: entryIndex, setIndex: setIndex, fields: fields) }
                        else { try repository.addActiveSet(entryIndex: entryIndex, fields: fields) }
                    }
                    if success { dismiss() }
                }
                if setIndex != nil { Button("删除这组", role: .destructive) { deleteConfirmation = true } }
            }
        }.nativeNavigationTitle(setIndex == nil ? "添加组" : "编辑组")
        .confirmationDialog("删除这组记录？", isPresented: $deleteConfirmation, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let setIndex, store.perform({ try $0.deleteActiveSet(entryIndex: entryIndex, setIndex: setIndex) }) { dismiss() }
            }
        }
    }
}

struct SetFieldsView: View {
    @Binding var raw: [String: JSONValue]
    let allowShape: Bool
    var target: [String: JSONValue] = [:]
    private func text(_ key: String) -> Binding<String> {
        Binding(get: { raw[key]?.string ?? raw[key]?.number.map { String($0) } ?? "" }, set: { value in
            if value.isEmpty { raw.removeValue(forKey: key) }
            else if let n = Double(value.replacingOccurrences(of: ",", with: ".")), n.isFinite { raw[key] = .number(n) }
            else { raw[key] = .string(value) }
        })
    }
    private func choice(_ key: String, fallback: String) -> Binding<String> {
        Binding(get: { raw[key]?.string ?? fallback }, set: { raw[key] = .string($0) })
    }
    var body: some View {
        Group {
            if allowShape {
                Picker("模式", selection: choice("mode", fallback: "reps")) {
                    Text("次数").tag("reps"); Text("计时").tag("time"); Text("有氧").tag("cardio")
                }
                if SetSemantics.mode(raw) == "reps" {
                    Toggle("分别记录左右侧", isOn: Binding(get: { raw["sides"] != nil }, set: { enabled in
                        if enabled { raw["sides"] = .object(["L": .object(["w": .number(0), "r": .number(8)]), "R": .object(["w": .number(0), "r": .number(8)])]) }
                        else { raw.removeValue(forKey: "sides") }
                    }))
                }
            }
            let mode = SetSemantics.mode(raw, target: target)
            if raw["sides"] == nil {
                if mode != "cardio" { TextField("重量", text: text("w")).keyboardType(.decimalPad) }
                if mode == "time" { NativeDurationField(title:"实际秒数",text:text("sec")) }
                else if mode == "cardio" {
                    TextField("实际分钟数", text: text("min")).keyboardType(.decimalPad)
                    TextField("速度（km/h）", text: text("speed")).keyboardType(.decimalPad)
                    TextField("坡度（%）", text: text("incline")).keyboardType(.decimalPad)
                } else { TextField("总次数（休息暂停含各段次数）", text: text("r")).keyboardType(.numberPad) }
                if mode == "reps" {
                    Picker("组类型", selection: choice("type", fallback: "straight")) {
                        Text("普通").tag("straight"); Text("递减").tag("dropset"); Text("休息暂停").tag("restpause")
                    }.disabled(!allowShape)
                    if raw["type"]?.string == "dropset" { ExtraSetFields(raw: $raw, key: "drops") }
                    if raw["type"]?.string == "restpause" { ExtraSetFields(raw: $raw, key: "clusters") }
                }
            }
            Picker("阶段", selection: choice("phase", fallback: raw["warmup"]?.bool == true ? "warmup" : "work")) {
                Text("正式组").tag("work"); Text("热身").tag("warmup")
            }
            NativeEffortFields(raw:$raw,cardio:mode == "cardio")
            NativeDurationField(title:"本组休息秒数（可选）",text:text("restSec"),maximum:3600)
            TextField("组备注", text: Binding(get: { raw["note"]?.string ?? "" }, set: { raw["note"] = .string($0) }), axis: .vertical)
        }
    }
}

struct ExtraSetFields: View {
    @Binding var raw: [String: JSONValue]
    let key: String
    private var rows: [JSONValue] { raw[key]?.array ?? [] }
    private func number(_ index: Int, _ field: String) -> Binding<String> {
        Binding(get: { rows[index].object?[field]?.number.map { String($0) } ?? rows[index].object?[field]?.string ?? "" }, set: { value in
            var values = rows; var item = values[index].object ?? [:]
            if let n = Double(value), n.isFinite { item[field] = .number(n) } else { item[field] = .string(value) }
            values[index] = .object(item); raw[key] = .array(values)
        })
    }
    var body: some View {
        ForEach(Array(rows.enumerated()), id: \.offset) { index, _ in
            VStack(alignment: .leading) {
                Text("追加段 \(index + 1)").font(.caption)
                if key == "drops" { TextField("重量", text: number(index, "w")).keyboardType(.decimalPad) }
                TextField("次数", text: number(index, "r")).keyboardType(.numberPad)
                if key == "clusters" { TextField("短休息秒数", text: number(index, "restSec")).keyboardType(.numberPad) }
                Button("移除追加段", role: .destructive) { var values = rows; values.remove(at: index); raw[key] = .array(values) }
            }
        }
        Button(LocalizedStringKey(key == "drops" ? "添加递减段" : "添加短休息段")) {
            raw[key] = .array(rows + [.object(key == "drops" ? ["w": .number(0), "r": .number(5)] : ["r": .number(3), "restSec": .number(15)])])
        }
    }
}

struct ActiveSessionEditor: View {
    @Environment(TrainingStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var note = ""
    var body: some View {
        NavigationStack {
            Form {
                TextField("训练名称", text: $name)
                TextField("备注", text: $note, axis: .vertical)
                Button("保存") { if store.perform({ try $0.updateActive(name: name, notes: note) }) { dismiss() } }
            }.nativeNavigationTitle("训练信息")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .onAppear { name = store.backup?.active?.name ?? ""; note = store.backup?.active?.raw["note"]?.string ?? "" }
        }
    }
}

struct ActiveEntryEditor: View {
    @Environment(TrainingStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let entryIndex: Int
    @State private var note = ""
    @State private var confirmDelete = false
    var body: some View {
        Form {
            ActiveEntryActions(entryIndex:entryIndex)
            TextField("动作备注", text: $note, axis: .vertical)
            Button("保存备注") { if store.perform({ try $0.updateActiveEntry(entryIndex: entryIndex, fields: ["note": .string(note)]) }) { dismiss() } }
            Button("上移") { if store.perform({ try $0.reorderActiveEntry(from: entryIndex, to: entryIndex - 1) }) { dismiss() } }.disabled(entryIndex == 0)
            Button("下移") { if store.perform({ try $0.reorderActiveEntry(from: entryIndex, to: entryIndex + 1) }) { dismiss() } }
                .disabled(entryIndex >= (store.backup?.active?.entries.count ?? 0) - 1)
            Button("移除此动作及所有组", role: .destructive) { confirmDelete = true }
        }.nativeNavigationTitle("动作信息")
        .onAppear { if let entries = store.backup?.active?.entries, entries.indices.contains(entryIndex) { note = entries[entryIndex].raw["note"]?.string ?? "" } }
        .confirmationDialog("移除动作及所有组？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("移除", role: .destructive) { if store.perform({ try $0.removeActiveEntry(entryIndex: entryIndex) }) { dismiss() } }
        }
    }
}

struct HistorySessionEditor: View {
    @Environment(TrainingStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let workout: Workout?
    @State private var name = ""
    @State private var note = ""
    @State private var date = Date().addingTimeInterval(-3600)
    @State private var minutes = 60
    @State private var initialDate = Date()
    @State private var initialMinutes = 60
    @State private var replacingID = ""
    @State private var confirmReplace = false
    @State private var entries: [[String: JSONValue]] = []
    @State private var picker = false
    @State private var discard = false
    private func sets(_ index: Int) -> [JSONValue] { entries[index]["sets"]?.array ?? [] }
    private func row(_ entry: Int, _ index: Int) -> Binding<[String: JSONValue]> {
        Binding(get: { sets(entry)[index].object ?? [:] }, set: { raw in
            var values = sets(entry); values[index] = .object(raw); entries[entry]["sets"] = .array(values)
        })
    }
    var body: some View {
        NavigationStack {
            Form {
                if let error = store.error { Text(NativeLocalization.lookup(error)).foregroundStyle(.red) }
                Section("训练") {
                    TextField("名称", text: $name)
                    DatePicker("开始", selection: $date, in: ...Date.now, displayedComponents: [.date, .hourAndMinute])
                    Stepper("时长 \(minutes) 分钟", value: $minutes, in: 1...1440, step: 5)
                    if workout == nil {
                        Picker("同日已有记录时", selection: $replacingID) {
                            Text("追加一条，不替换").tag("")
                            ForEach((store.backup?.workouts ?? []).filter { $0.date == HomeDashboardView.dayString(date) }) { item in Text("history.replaceName \(item.name)").tag(item.id) }
                        }
                        Text("替换只影响明确选择的记录，保留其照片索引和备注，其余同日训练不变。").font(.caption)
                    }
                    if workout != nil {
                        TextField("备注", text: $note, axis: .vertical)
                        Text("修改开始时间会平移各组完成时间；结束不能早于最后一组，也不能在未来。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(Array(entries.enumerated()), id: \.offset) { entryIndex, entry in
                    Section(ExerciseCatalogue.name(entry["id"]?.string ?? "", backup: store.backup)) {
                        ForEach(Array(sets(entryIndex).enumerated()), id: \.offset) { setIndex, _ in
                            DisclosureGroup("第 \(setIndex + 1) 组") {
                                SetFieldsView(raw: row(entryIndex, setIndex), allowShape: false, target: entry["target"]?.object ?? [:])
                                if sets(entryIndex)[setIndex].object?["sides"]?.object != nil {
                                    ForEach(["L", "R"], id: \.self) { side in
                                        DisclosureGroup(side == "L" ? "左侧字段" : "右侧字段") {
                                            SetFieldsView(raw: Binding(get: { sets(entryIndex)[setIndex].object?["sides"]?.object?[side]?.object ?? [:] }, set: { value in
                                                var rows = sets(entryIndex); var set = rows[setIndex].object ?? [:]
                                                var sides = set["sides"]?.object ?? [:]; sides[side] = .object(value)
                                                set["sides"] = .object(sides); rows[setIndex] = .object(set); entries[entryIndex]["sets"] = .array(rows)
                                            }), allowShape: false, target: entry["target"]?.object ?? [:])
                                        }
                                    }
                                }
                                Toggle("已完成", isOn: Binding(get: { sets(entryIndex)[setIndex].object?["done"]?.bool == true }, set: { value in
                                    var rows = sets(entryIndex); var set = rows[setIndex].object ?? [:]
                                    set = SetSemantics.settingCompletion(set, done:value); rows[setIndex] = .object(set); entries[entryIndex]["sets"] = .array(rows)
                                }))
                                Button("移除组", role: .destructive) {
                                    var rows = sets(entryIndex); rows.remove(at: setIndex); entries[entryIndex]["sets"] = .array(rows)
                                }
                            }
                        }
                        Button("追加普通组") { entries[entryIndex]["sets"] = .array(sets(entryIndex) + [.object(["w": .number(0), "r": .number(8), "done": .bool(true)])]) }
                        Button("移除此动作", role: .destructive) { entries.remove(at: entryIndex) }
                    }
                }
                Section {
                    Button("添加动作") { picker = true }
                    Text(LocalizedStringKey(workout == nil ? "默认追加；仅明确选择并确认时替换同日记录。" : "仅保存到原记录，不新增训练；取消将丢弃草稿。修改会清除过期 PR/最高重量标记，不运行进阶。"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.nativeNavigationTitle(workout == nil ? "补录训练" : "编辑历史")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { discard = true } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") {
                    if workout == nil && !replacingID.isEmpty { confirmReplace = true } else { saveDraft() }
                }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || entries.isEmpty) }
            }
            .sheet(isPresented: $picker) { WorkoutExercisePickerSheet { exercise in
                if let id = exercise["id"]?.string { entries.append(["id": .string(id), "sets": .array([.object(["w": .number(0), "r": .number(8), "done": .bool(true)])])]) }
                picker = false
            } }
            .confirmationDialog("明确替换所选同日记录？", isPresented: $confirmReplace) { Button("替换", role: .destructive) { saveDraft() } }
            .onChange(of: date) { _, _ in if !(store.backup?.workouts ?? []).contains(where: { $0.id == replacingID && $0.date == HomeDashboardView.dayString(date) }) { replacingID = "" } }
            .confirmationDialog("丢弃未保存的修改？", isPresented: $discard, titleVisibility: .visible) { Button("丢弃", role: .destructive) { dismiss() } }
            .interactiveDismissDisabled()
            .onAppear {
                guard name.isEmpty else { return }
                name = workout?.name ?? "补录训练"; note = workout?.raw["note"]?.string ?? ""
                entries = workout?.entries.map(\.raw) ?? []
                if let start = workout?.start { date = Date(timeIntervalSince1970: start / 1000) }
                else if let day = workout?.date {
                    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
                    date = f.date(from: day) ?? date
                }
                if let start = workout?.start, let end = workout?.end { minutes = max(1, min(1440, Int(min(1440,max(1,(end - start) / 60000))))) }
                initialDate = date; initialMinutes = minutes
            }
        }
    }
    private func saveDraft() {
        let success = store.perform { repository in
            if let workout {
                var fields: [String: JSONValue] = ["name": .string(name), "note": .string(note), "entries": .array(entries.map(JSONValue.object))]
                if date != initialDate || minutes != initialMinutes {
                    let start = date.timeIntervalSince1970 * 1000
                    let duration = minutes == initialMinutes ? max(0,(workout.end ?? start) - (workout.start ?? start)) : Double(minutes * 60_000)
                    fields["d"] = .string(HomeDashboardView.dayString(date));fields["start"] = .number(start);fields["end"] = .number(start + duration)
                }
                try repository.updateWorkout(id: workout.id, fields: fields)
            } else {
                try repository.logWorkout(name:name,date:date,durationMinutes:minutes,entries:entries,replacingID:replacingID.isEmpty ? nil : replacingID)
            }
        }
        if success { dismiss() }
    }

}

struct WorkoutExercisePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onPick: ([String: JSONValue]) -> Void
    var body: some View {
        NavigationStack {
            ExercisePickerView(onPick: onPick)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}

struct NativePrimaryButtonStyle: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content.buttonStyle(.glassProminent) }
        else { content.buttonStyle(.borderedProminent) }
    }
}
