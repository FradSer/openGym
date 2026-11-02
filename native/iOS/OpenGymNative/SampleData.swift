import Foundation
import OpenGymCore

extension TrainingStore {
    func seedSampleData() {
        guard let repository else { return }
        var backup = repository.state.backup
        
        // Force seed or seed if empty / missing rich routines
        let existingRoutines = backup.raw["routines"]?.array ?? []
        guard existingRoutines.count < 3 else { return }
        
        backup.raw["unit"] = .string("kg")
        backup.raw["targetW"] = .number(77.0)
        backup.raw["checkIn"] = .bool(true)
        backup.raw["showWeightCard"] = .bool(true)
        
        // Bodyweight history (showing downward trend to 78.0 kg)
        let bwEntries: [[String: JSONValue]] = [
            ["d": .string("2026-09-01"), "w": .number(81.5), "t": .number(1788297600000)],
            ["d": .string("2026-09-08"), "w": .number(81.0), "t": .number(1788902400000)],
            ["d": .string("2026-09-15"), "w": .number(80.4), "t": .number(1789507200000)],
            ["d": .string("2026-09-22"), "w": .number(79.8), "t": .number(1790112000000)],
            ["d": .string("2026-10-01"), "w": .number(79.2), "t": .number(1790889600000)],
            ["d": .string("2026-10-10"), "w": .number(78.6), "t": .number(1791667200000)],
            ["d": .string("2026-10-18"), "w": .number(78.2), "t": .number(1792358400000)],
            ["d": .string("2026-10-26"), "w": .number(78.0), "t": .number(1793049600000)]
        ]
        backup.raw["bodyweight"] = .array(bwEntries.map(JSONValue.object))
        
        // Detailed Routines (Push, Pull, Legs)
        let routines: [[String: JSONValue]] = [
            [
                "id": .string("push-day"),
                "name": .string("Push Day (胸肩三头)"),
                "emoji": .string("barbell"),
                "ex": .array([
                    .object(["id": .string("0025"), "sets": .number(4), "reps": .number(8)]), // Barbell Bench Press
                    .object(["id": .string("0047"), "sets": .number(3), "reps": .number(10)]), // Overhead Press
                    .object(["id": .string("0334"), "sets": .number(3), "reps": .number(12)])  // Triceps Pushdown
                ])
            ],
            [
                "id": .string("pull-day"),
                "name": .string("Pull Day (背部二头)"),
                "emoji": .string("pullup"),
                "ex": .array([
                    .object(["id": .string("2330"), "sets": .number(4), "reps": .number(10)]), // Pull-up
                    .object(["id": .string("0027"), "sets": .number(4), "reps": .number(8)]),  // Barbell Row
                    .object(["id": .string("1323"), "sets": .number(3), "reps": .number(12)])  // Bicep Curl
                ])
            ],
            [
                "id": .string("leg-day"),
                "name": .string("Leg Day (下肢核心)"),
                "emoji": .string("legs"),
                "ex": .array([
                    .object(["id": .string("0043"), "sets": .number(4), "reps": .number(8)]),  // Barbell Squat
                    .object(["id": .string("0085"), "sets": .number(3), "reps": .number(10)]), // Romanian Deadlift
                    .object(["id": .string("0586"), "sets": .number(3), "reps": .number(15)])  // Calf Raise
                ])
            ]
        ]
        backup.raw["routines"] = .array(routines.map(JSONValue.object))
        
        // Fixed Weekly Schedule: Mon=Push(1), Tue=Pull(2), Wed=Legs(3), Thu=Push(4), Fri=Pull(5)
        var weekMap: [String: JSONValue] = [:]
        weekMap["1"] = .array([.string("push-day")])
        weekMap["2"] = .array([.string("pull-day")])
        weekMap["3"] = .array([.string("leg-day")])
        weekMap["4"] = .array([.string("push-day")])
        weekMap["5"] = .array([.string("pull-day")])
        weekMap["6"] = .array([])
        weekMap["0"] = .array([])
        backup.raw["week"] = .object(weekMap)
        
        // Today's explicit override or schedule
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
        let todayStr = formatter.string(from: Date())
        var dayPlan = backup.raw["dayPlan"]?.object ?? [:]
        dayPlan[todayStr] = .string("push-day")
        backup.raw["dayPlan"] = .object(dayPlan)
        
        // Past workouts for history & stats & streak heatmap (past 12 weeks)
        var workouts: [Workout] = []
        let calendar = Calendar(identifier: .gregorian)
        for week in 0..<12 {
            if let date = calendar.date(byAdding: .day, value: -(week * 7), to: Date()) {
                let dateStr = formatter.string(from: date)
                let routineID = week % 2 == 0 ? "push-day" : "pull-day"
                let routineName = week % 2 == 0 ? "Push Day (胸肩三头)" : "Pull Day (背部二头)"
                let w = Workout(raw: [
                    "id": .string("workout-\(week)"),
                    "name": .string(routineName),
                    "d": .string(dateStr),
                    "start": .number(1780000000000),
                    "end": .number(1780003600000),
                    "routineIds": .array([.string(routineID)]),
                    "entries": .array([
                        .object([
                            "id": .string(week % 2 == 0 ? "0025" : "2330"),
                            "sets": .array([
                                .object(["w": .number(70.0), "r": .number(8), "done": .bool(true)]),
                                .object(["w": .number(70.0), "r": .number(8), "done": .bool(true)]),
                                .object(["w": .number(65.0), "r": .number(10), "done": .bool(true)])
                            ])
                        ])
                    ]),
                    "prs": .array([])
                ])
                workouts.append(w)
            }
        }
        backup.raw["workouts"] = .array(workouts.map { JSONValue.object($0.raw) })
        
        if let validated = try? OpenGymBackup(raw: backup.raw), let encoded = try? validated.encoded() {
            try? repository.importBackup(encoded)
            reload()
        }
    }
}
