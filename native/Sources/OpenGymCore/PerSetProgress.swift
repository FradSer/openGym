import Foundation

/// Per-set trends for supported ordinary repetition sets. Unsupported set types are omitted.
public enum PerSetProgress {
    public enum Metric: String, Sendable { case weight, reps, oneRM }
    public struct Point: Equatable, Sendable {
        public let workoutID: String
        public let date: String
        public let number: Int
        public let value: Double
    }

    public static func points(workouts: [Workout], exerciseID: String, metric: Metric, formula: String = "epley") -> [Point] {
        guard !exerciseID.isEmpty else { return [] }
        var result: [Point] = []
        for workout in workouts {
            var number = 0
            for entry in workout.entries where entry.id == exerciseID {
                let target = entry.raw["target"]?.object ?? [:]
                guard (target["mode"]?.string ?? "reps") == "reps", target["side"]?.bool != true,
                      target["speed"] == nil, (target["unit"] == nil || target["unit"]?.string == "reps") else { continue }
                for set in entry.sets where !set.isWarmup {
                    guard set.isEditable else { continue }
                    number += 1
                    guard number <= 5, set.done else { continue }
                    let value: Double?
                    switch metric {
                    case .weight: value = set.weight
                    case .reps: value = set.reps.map(Double.init)
                    case .oneRM:
                        if let weight = set.weight, let reps = set.reps {
                            value = LoadCalculators.oneRM(weight: weight, reps: Double(reps), formula: formula, rir: set.raw["rir"]?.number)
                        } else { value = nil }
                    }
                    if let value, value.isFinite, value > 0 {
                        result.append(Point(workoutID: workout.id, date: workout.date, number: number, value: value))
                    }
                }
            }
        }
        return result
    }
}
