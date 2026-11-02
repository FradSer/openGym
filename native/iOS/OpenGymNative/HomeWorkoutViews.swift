// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import Charts
import OpenGymCore

struct HomeDashboardView: View {
    @EnvironmentObject private var store: TrainingStore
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

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                // Header: openGym + date
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("openGym")
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(.primary)
                        Text(Date().formatted(date: .complete, time: .omitted))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 4)
                .padding(.top, 4)

                // 1. Week strip & Today's Workout Card
                HomeWeekStripCard(
                    selectedDay: $selectedDay,
                    showStartSheet: $showStartWorkout,
                    showActiveWorkout: $showActiveWorkout
                )

                // 2. At the gym (Check in) Card
                HomeGymCheckInCard()

                // 3. Body weight Card
                HomeWeightCard(store: store)

                // 4. Streak & 12-Week Heatmap Card
                HomeStreakCard(selectedDay: $selectedDay)

                // 5. Recent Workouts Card
                HomeRecentWorkoutsCard()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 36, height: 36)
                        .background(Color.secondary.opacity(0.12), in: Circle())
                }
            }
        }
    }
}

struct HomeWeekStripCard: View {
    @EnvironmentObject private var store: TrainingStore
    @Binding var selectedDay: Date
    @Binding var showStartSheet: Bool
    @Binding var showActiveWorkout: Bool
    @State private var weekOffset: Int = 0
    @State private var weighing = false
    @State private var openingWorkout = false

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
        if weekOffset == 0 { return "This week" }
        guard let first = currentWeekDays.first, let last = currentWeekDays.last else { return "This week" }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "d MMM"
        return "\(f.string(from: first)) – \(f.string(from: last))"
    }

    private func dayAbbrev(_ date: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EE"
        let s = f.string(from: date).uppercased()
        return String(s.prefix(2))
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

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Week navigation header
            HStack {
                Button { weekOffset -= 1 } label: {
                    Image(systemName: "chevron.left")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                Spacer()
                Text(weekLabel)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button { weekOffset += 1 } label: {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
            }
            .buttonStyle(.plain)

            // 7 Weekday columns
            HStack(spacing: 0) {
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
                                        .fill(Color.green)
                                        .frame(width: 32, height: 32)
                                    Text("\(Calendar.current.component(.day, from: d))")
                                        .font(.subheadline.bold())
                                        .foregroundStyle(.white)
                                } else if isSelected {
                                    Circle()
                                        .strokeBorder(Color.primary, lineWidth: 2)
                                        .frame(width: 32, height: 32)
                                    Text("\(Calendar.current.component(.day, from: d))")
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                } else {
                                    Text("\(Calendar.current.component(.day, from: d))")
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                        .frame(width: 32, height: 32)
                                }
                            }

                            // Dot indicator
                            Circle()
                                .fill(isDone ? Color.green : (isPlanned ? Color.orange : Color.clear))
                                .frame(width: 5, height: 5)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().padding(.vertical, 2)

            // Today's workout row
            if let active = store.backup?.active {
                HStack(spacing: 12) {
                    Image(systemName: "play.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.orange, in: RoundedRectangle(cornerRadius: 10))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("TODAY").font(.caption2.bold()).foregroundStyle(.orange)
                        Text(active.name).font(.headline).lineLimit(1)
                        Text("\(active.completedSetCount) 组已完成").font(.caption).foregroundStyle(.secondary)
                    }

                    Spacer()

                    NavigationLink {
                        ActiveWorkoutView()
                    } label: {
                        Text("Resume")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.orange, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            } else if let routine = todayRoutine {
                HStack(spacing: 12) {
                    Image(systemName: "dumbbell.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.green, in: RoundedRectangle(cornerRadius: 10))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("TODAY").font(.caption2.bold()).foregroundStyle(.secondary)
                        Text(HomeSchedule.routines(store.backup).filter { effectiveRoutineIDs.contains($0["id"]?.string ?? "") }.compactMap { $0["name"]?.string }.joined(separator: " + ")).font(.headline).lineLimit(1)
                    }

                    Spacer()

                    MiniRoutineBodyMap(routines: HomeSchedule.routines(store.backup).filter { effectiveRoutineIDs.contains($0["id"]?.string ?? "") }, backup: store.backup)

                    Button {
                        if store.backup?.raw["weighIn"]?.bool == false {
                            _ = startRoutine(routine, weight: nil)
                        } else {
                            weighing = true
                        }
                    } label: {
                        Text("Start")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Color.green, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home.startPlannedWorkout")
                }
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "moon.fill")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("TODAY").font(.caption2.bold()).foregroundStyle(.secondary)
                        Text("Rest day").font(.headline)
                    }
                    Spacer()
                }
            }

            // Choose a different workout button
            if store.backup?.active == nil {
                HStack {
                    Spacer()
                    Button {
                        showStartSheet = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                            Text("Choose a different workout")
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.green)
                    }
                    Spacer()
                }
                .padding(.top, 4)
            }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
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
    @EnvironmentObject private var store: TrainingStore
    var body: some View {
        if store.backup?.raw["checkIn"]?.bool != false {
            NavigationLink {
                NativeCheckInView(store: store)
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "qrcode")
                        .font(.title2)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.blue, in: RoundedRectangle(cornerRadius: 10))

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
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
        }
    }
}

struct HomeWeightCard: View {
    @ObservedObject var store: TrainingStore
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
                // Header
                HStack {
                    Text("Body weight").font(.headline).foregroundStyle(.primary)
                    Spacer()
                    if let target = targetWeight {
                        Button { showGoalSheet = true } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "target")
                                Text("\(target.formatted())")
                            }
                            .font(.caption.bold())
                            .foregroundStyle(.yellow)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.yellow.opacity(0.15), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Button { showWeighIn = true } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "plus")
                            Text("Log")
                        }
                        .font(.caption.bold())
                        .foregroundStyle(Color.green)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.green.opacity(0.15), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                // Big number & delta
                if let latest = latestWeight, let w = latest["w"]?.number {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(w.formatted())")
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(.primary)
                        Text(unit)
                            .font(.title3)
                            .foregroundStyle(.secondary)

                        if let d = delta, abs(d) >= 0.05 {
                            HStack(spacing: 2) {
                                Image(systemName: d > 0 ? "arrow.up" : "arrow.down")
                                Text(String(format: "%.1f", abs(d)))
                            }
                            .font(.subheadline.bold())
                            .foregroundStyle(d < 0 ? Color.green : Color.orange)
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
                            Text("Goal \(target.formatted()) \(unit) · \(String(format: "%.1f", abs(diff))) \(unit) to \(diff > 0 ? "lose" : "gain")")
                        }
                        .font(.caption)
                        .foregroundStyle(.yellow)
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
                            .foregroundStyle(Color.green)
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
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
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
    @ObservedObject var store: TrainingStore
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
                        .foregroundStyle(Color.green)
                    AreaMark(x: .value("Date", point.date), y: .value(unit, point.weight))
                        .foregroundStyle(LinearGradient(colors: [Color.green.opacity(0.2), Color.clear], startPoint: .top, endPoint: .bottom))
                    PointMark(x: .value("Date", point.date), y: .value(unit, point.weight))
                        .foregroundStyle(Color.green)
                        .symbolSize(14)
                }
                if let goal {
                    RuleMark(y: .value("Goal", goal))
                        .foregroundStyle(.yellow)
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
    @EnvironmentObject private var store: TrainingStore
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
                Image(systemName: "flame.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                Text("\(streak) week streak")
                    .font(.title3.bold())
                Spacer()
            }

            TrainingActivityHeatmap(workouts: workouts, selectedDay: $selectedDay)
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

struct HomeRecentWorkoutsCard: View {
    @EnvironmentObject private var store: TrainingStore
    private var workouts: [Workout] { store.backup?.workouts ?? [] }
    var body: some View {
        if !workouts.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Recent workouts").font(.headline)
                    Spacer()
                    NavigationLink {
                        NativeHistoryView()
                    } label: {
                        Text("All history >").font(.subheadline).foregroundStyle(Color.green)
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
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

struct WorkoutListLabel: View {
    let workout: Workout
    var body: some View {
        HStack {
            NativeWorkoutMediaThumbnail(workoutID:workout.id).frame(width:52,height:52).clipped().accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(workout.name).font(.headline)
                Text("\(workout.date) · \(workout.entries.count) 个动作 · \(workout.completedSetCount) 组")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 3)
    }
}

struct NativeHistoryView: View {
    @EnvironmentObject private var store: TrainingStore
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
            Section("筛选") {
                Toggle("限定日期", isOn: $dateFilter)
                if dateFilter {
                    DatePicker("从", selection: $start, in: ...end, displayedComponents: .date)
                    DatePicker("至", selection: $end, in: start..., displayedComponents: .date)
                }
                Toggle("最早优先", isOn: $ascending)
            }
            Section("\(workouts.count) 次训练") {
                if workouts.isEmpty { ContentUnavailableView.search(text: query) }
                ForEach(workouts) { workout in
                    NavigationLink { WorkoutReadView(workout: workout) } label: { WorkoutListLabel(workout: workout) }
                }
            }
            if !notes.isEmpty {
                Section("休息日备注") {
                    ForEach(notes, id: \.0) { date, note in VStack(alignment: .leading) { Text(date).font(.caption); Text(note) } }
                }
            }
        }.navigationTitle("历史").searchable(text: $query, prompt: "训练名称或动作 ID")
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
                        Text("\(key == "L" ? "左" : "右")：\(side["w"]?.number?.formatted() ?? "—") \(unit) × \(side["r"]?.number?.formatted() ?? "—") 次")
                    }
                }
            }
            if let drops = raw["drops"]?.array, !drops.isEmpty {
                Text("递减：" + drops.compactMap { item in
                    guard let d = item.object else { return nil }; return "\(d["w"]?.number?.formatted() ?? "—") × \(d["r"]?.number?.formatted() ?? "—")"
                }.joined(separator: " / ")).font(.caption)
            }
            if let clusters = raw["clusters"]?.array, !clusters.isEmpty {
                Text("休息暂停：" + clusters.compactMap { item in
                    guard let c = item.object else { return nil }; return "\(c["r"]?.number?.formatted() ?? "—") 次（休息 \(c["restSec"]?.number?.formatted() ?? "—") 秒）"
                }.joined(separator: " / ")).font(.caption)
            }
            if let note = raw["note"]?.string, !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct SetEditorView: View {
    @EnvironmentObject private var store: TrainingStore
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
            if let error = store.error { Section("未保存") { Text(error).foregroundStyle(.red) } }
            Section {
                SetFieldsView(raw: $draft, allowShape: setIndex == nil)
            }
            if let sides = draft["sides"]?.object {
                ForEach(["L", "R"], id: \.self) { side in
                    Section(side == "L" ? "左侧" : "右侧") {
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
        }.navigationTitle(setIndex == nil ? "添加组" : "编辑组")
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
        Button(key == "drops" ? "添加递减段" : "添加短休息段") {
            raw[key] = .array(rows + [.object(key == "drops" ? ["w": .number(0), "r": .number(5)] : ["r": .number(3), "restSec": .number(15)])])
        }
    }
}

struct ActiveSessionEditor: View {
    @EnvironmentObject private var store: TrainingStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var note = ""
    var body: some View {
        NavigationStack {
            Form {
                TextField("训练名称", text: $name)
                TextField("备注", text: $note, axis: .vertical)
                Button("保存") { if store.perform({ try $0.updateActive(name: name, notes: note) }) { dismiss() } }
            }.navigationTitle("训练信息")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .onAppear { name = store.backup?.active?.name ?? ""; note = store.backup?.active?.raw["note"]?.string ?? "" }
        }
    }
}

struct ActiveEntryEditor: View {
    @EnvironmentObject private var store: TrainingStore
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
        }.navigationTitle("动作信息")
        .onAppear { if let entries = store.backup?.active?.entries, entries.indices.contains(entryIndex) { note = entries[entryIndex].raw["note"]?.string ?? "" } }
        .confirmationDialog("移除动作及所有组？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("移除", role: .destructive) { if store.perform({ try $0.removeActiveEntry(entryIndex: entryIndex) }) { dismiss() } }
        }
    }
}

struct HistorySessionEditor: View {
    @EnvironmentObject private var store: TrainingStore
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
                if let error = store.error { Text(error).foregroundStyle(.red) }
                Section("训练") {
                    TextField("名称", text: $name)
                    DatePicker("开始", selection: $date, in: ...Date.now, displayedComponents: [.date, .hourAndMinute])
                    Stepper("时长 \(minutes) 分钟", value: $minutes, in: 1...1440, step: 5)
                    if workout == nil {
                        Picker("同日已有记录时", selection: $replacingID) {
                            Text("追加一条，不替换").tag("")
                            ForEach((store.backup?.workouts ?? []).filter { $0.date == HomeDashboardView.dayString(date) }) { item in Text("替换："+item.name).tag(item.id) }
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
                    Text(workout == nil ? "默认追加；仅明确选择并确认时替换同日记录。" : "仅保存到原记录，不新增训练；取消将丢弃草稿。修改会清除过期 PR/最高重量标记，不运行进阶。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.navigationTitle(workout == nil ? "补录训练" : "编辑历史")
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
