import Foundation
import OpenGymCore

extension TrainingStore {
    func seedSampleData() {
        guard let repository else { return }
        var backup = repository.state.backup
        guard backup.workouts.isEmpty, backup.raw["bodyweight"]?.array?.isEmpty ?? true else { return }
        
        backup.raw["unit"] = .string("kg")
        backup.raw["targetW"] = .number(77.0)
        backup.raw["checkIn"] = .bool(true)
        backup.raw["showWeightCard"] = .bool(true)
        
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
        
        let routines: [[String: JSONValue]] = [
            [
                "id": .string("pull-day"),
                "name": .string("Pull Day"),
                "emoji": .string("pullup"),
                "ex": .array([
                    .object(["id": .string("2330"), "sets": .number(4), "reps": .number(10)]),
                    .object(["id": .string("0027"), "sets": .number(4), "reps": .number(8)]),
                    .object(["id": .string("1323"), "sets": .number(3), "reps": .number(10)])
                ])
            ],
            [
                "id": .string("push-day"),
                "name": .string("Push Day"),
                "emoji": .string("barbell"),
                "ex": .array([
                    .object(["id": .string("0025"), "sets": .number(4), "reps": .number(8)]),
                    .object(["id": .string("0047"), "sets": .number(3), "reps": .number(10)])
                ])
            ]
        ]
        backup.raw["routines"] = .array(routines.map(JSONValue.object))
        
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
        let todayStr = formatter.string(from: Date())
        var dayPlan = backup.raw["dayPlan"]?.object ?? [:]
        dayPlan[todayStr] = .string("pull-day")
        backup.raw["dayPlan"] = .object(dayPlan)
        
        var workouts: [Workout] = []
        let calendar = Calendar(identifier: .gregorian)
        for week in 0..<15 {
            if let date = calendar.date(byAdding: .day, value: -(week * 7), to: Date()) {
                let dateStr = formatter.string(from: date)
                let w = Workout(raw: [
                    "id": .string("streak-\(week)"),
                    "name": .string("Pull Day"),
                    "d": .string(dateStr),
                    "start": .number(1000),
                    "end": .number(3600000),
                    "routineIds": .array([.string("pull-day")]),
                    "entries": .array([
                        .object([
                            "id": .string("2330"),
                            "sets": .array([
                                .object(["w": .number(0), "r": .number(10), "done": .bool(true)])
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
