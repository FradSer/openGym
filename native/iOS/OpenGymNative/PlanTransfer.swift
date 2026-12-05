// SPDX-License-Identifier: AGPL-3.0-or-later
// Source semantics: upstream lib/plan-share.js, starter.js, queue.js and rotation.js at pinned commit.
import Foundation
import OpenGymCore

struct NativePlanBundle: Identifiable {
    let id = UUID()
    let name: String
    let routines: [[String: JSONValue]]
    let customs: [[String: JSONValue]]
    let week: [String: JSONValue]
    let sourceUnit: String?
    let destinationUnit: String
    let warnings: [String]
    var starterKey: String? = nil
}

enum NativePlanTransfer {
    static func objects(_ value: JSONValue?) -> [[String: JSONValue]] { (value?.array ?? []).compactMap(\.object) }
    static func id(_ value: [String: JSONValue]) -> String { value["id"]?.string ?? "" }
    static func strings(_ value: JSONValue?) -> [String] { value?.array?.compactMap(\.string) ?? value?.string.map { [$0] } ?? [] }
    static func iso(_ date: Date = Date()) -> String {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
    static func weight(_ number: Double, from: String, to: String) -> Double {
        if from == to { return number }
        return to == "lb" ? (number * 2.2046226218 * 2).rounded() / 2 : (number / 2.2046226218 * 4).rounded() / 4
    }
    static func parse(_ data: Data, destinationUnit: String) throws -> NativePlanBundle {
        guard data.count <= 10 * 1024 * 1024, ["kg", "lb"].contains(destinationUnit),
              let raw = try JSONDecoder().decode(JSONValue.self, from: data).object,
              raw["opengym_plan"]?.number == 1, let list = raw["routines"]?.array, list.count <= 500 else {
            throw GymError.invalidInput("不是受支持的 openGym plan v1 文件")
        }
        var source: String?
        for key in ["unit", "weightUnit"] {
            if let declared = raw[key], declared != .null {
                let value = declared.string == "lbs" ? "lb" : declared.string
                guard let value, ["kg", "lb"].contains(value), source == nil || source == value else { throw GymError.invalidInput("计划单位无效或冲突") }
                source = value
            }
        }
        if let customValue = raw["customEx"], customValue.array == nil { throw GymError.invalidInput("customEx 必须为数组") }
        let customValues = raw["customEx"]?.array ?? []
        guard customValues.allSatisfy({ $0.object != nil }) else { throw GymError.invalidInput("customEx 包含非对象；未部分导入") }
        if let week = raw["week"], week.object == nil { throw GymError.invalidInput("week 必须为对象") }
        let customs = objects(raw["customEx"])
        guard customs.count <= 5000, customs.allSatisfy({ !id($0).isEmpty && $0["n"]?.string?.isEmpty == false }),
              Set(customs.map(id)).count == customs.count else { throw GymError.invalidInput("自定义动作无效或 ID 重复") }
        let customIDs = Set(customs.map(id))
        var seen = Set<String>(); var routines: [[String: JSONValue]] = []; var warnings: [String] = []
        for item in list {
            guard var routine = item.object, !id(routine).isEmpty, seen.insert(id(routine)).inserted,
                  let entries = routine["ex"]?.array, entries.count <= 500 else { throw GymError.invalidInput("例程无效、过大或 ID 重复") }
            var result: [JSONValue] = []
            for rawEntry in entries {
                guard var entry = rawEntry.object, let eid = entry["id"]?.string else { throw GymError.invalidInput("动作 ID 无效") }
                let canonical = customIDs.contains(eid) ? eid : aliases[eid] ?? eid
                guard customIDs.contains(canonical) || ExerciseCatalogue.index[canonical] != nil else {
                    // Unlike upstream dropping, fail closed so a missing exercise is never hidden.
                    throw GymError.invalidInput(NativeLocalization.string("error.planExercise \(eid)"))
                }
                entry["id"] = .string(canonical)
                try SetSemantics.validateModes(entry)
                for key in ["sets", "reps", "weight", "sec", "min", "speed", "inc", "restSec", "warmupSets"] {
                    if let value = entry[key], value != .null {
                        guard let n = value.number, n.isFinite, n >= 0, n <= 100_000 else { throw GymError.invalidInput(NativeLocalization.string("error.planExerciseField \(NativeLocalization.lookup(["sets":"组数", "reps":"次数", "weight":"重量", "sec":"秒数", "min":"分钟", "speed":"速度", "inc":"递增值", "restSec":"组间休息", "warmupSets":"热身组数", "repsMin":"次数下限", "repsMax":"次数上限", "setsMax":"组数上限", "warmupRestSec":"热身组间", "sideRestSec":"左右侧之间", "sgRest":"每轮休息"][key] ?? key))")) }
                    }
                }
                if let source, source != destinationUnit {
                    if let n = entry["weight"]?.number { entry["weight"] = .number(weight(n, from: source, to: destinationUnit)) }
                    if SetSemantics.mode(entry) == "reps", let n = entry["inc"]?.number, n > 0 { entry["inc"] = .number(weight(n, from: source, to: destinationUnit)) }
                    if let warmup = entry["warmup"] {
                        guard let values = warmup.array else { throw GymError.invalidInput("热身处方格式无效") }
                        entry["warmup"] = .array(try values.map { value in
                            guard var row = value.object else { throw GymError.invalidInput("热身行不是对象") }
                            if let rawWeight = row["weight"] {
                                guard let n = rawWeight.number, n >= 0, n <= 100_000 else { throw GymError.invalidInput("热身重量无效") }
                                row["weight"] = .number(weight(n, from: source, to: destinationUnit))
                            }
                            return .object(row)
                        })
                    }
                    if let values = entry["pyramidWeight"]?.array {
                        entry["pyramidWeight"] = .array(try values.map { value in
                            guard let n = value.number, n >= 0, n <= 100_000 else { throw GymError.invalidInput("金字塔重量无效") }
                            return .number(weight(n, from: source, to: destinationUnit))
                        })
                    }
                }
                if let rawSubs = entry["subs"] {
                    guard let substitutes = rawSubs.array, substitutes.count <= 100 else { throw GymError.invalidInput("备选动作格式无效") }
                    entry["subs"] = .array(try substitutes.map { value in
                        guard let old = value.string else { throw GymError.invalidInput("备选动作 ID 无效") }
                        let next = customIDs.contains(old) ? old : aliases[old] ?? old
                        guard customIDs.contains(next) || ExerciseCatalogue.index[next] != nil else { throw GymError.invalidInput(NativeLocalization.string("error.planAlternative \(old)")) }
                        return .string(next)
                    })
                }
                result.append(.object(entry))
            }
            routine["ex"] = .array(result)
            routines.append(routine)
        }
        if source == nil { warnings.append(NativeLocalization.string("plan.warning.legacyUnit \(destinationUnit)")) }
        if let source, source != destinationUnit { warnings.append(NativeLocalization.string("plan.warning.converted \(source) \(destinationUnit)")) }
        if routines.contains(where: { objects($0["ex"]).contains(where: { $0["pyramid"] != nil || $0["intensifier"] != nil || ($0["warmupSets"]?.number ?? 0) > 0 }) }) {
            warnings.append(NativeLocalization.lookup("包含复杂处方：会保留配置，但本阶段不能自动生成这些训练目标。"))
        }
        return NativePlanBundle(name: raw["name"]?.string ?? NativeLocalization.lookup("共享计划"), routines: routines, customs: customs, week: raw["week"]?.object ?? [:], sourceUnit: source, destinationUnit: destinationUnit, warnings: warnings)
    }
    /// Returns fields for one atomic profile write. Never modifies history, active or credentials.
    static func merged(_ bundle: NativePlanBundle, backup: OpenGymBackup, selected: Set<String>, applySchedule: Bool) throws -> [String: JSONValue] {
        guard bundle.destinationUnit == backup.unit else { throw GymError.invalidInput("预览后单位发生变化，请重新导入") }
        let selectedRoutines = bundle.routines.filter { selected.contains(id($0)) }
        guard !selectedRoutines.isEmpty else { throw GymError.invalidInput("请选择至少一个例程") }
        var routines = objects(backup.raw["routines"]); var customs = objects(backup.raw["customEx"])
        var exMap: [String: String] = [:]
        let used = Set(selectedRoutines.flatMap { objects($0["ex"]).flatMap { entry in [id(entry)] + strings(entry["subs"]) } })
        for source in bundle.customs where used.contains(id(source)) {
            if let existing = customs.first(where: { ($0["n"]?.string ?? "").lowercased() == (source["n"]?.string ?? "").lowercased() && $0["bp"] == source["bp"] }) { exMap[id(source)] = id(existing); continue }
            let newID = "c" + UUID().uuidString; exMap[id(source)] = newID
            var value = source.filter { ["id","n","bp","aliases","desc","eq","tg","primaries","secondaries","muscleGroups","url"].contains($0.key) }
            value["id"] = .string(newID); value["custom"] = .bool(true); value["sm"] = value["secondaries"] ?? .array([])
            customs.append(value)
        }
        var routineMap: [String: String] = [:]
        for source in selectedRoutines {
            if bundle.starterKey != nil, let same = routines.first(where: {
                ($0["name"]?.string.map { starterNameAliases(source["name"]?.string ?? "").contains($0) } ?? false) && objects($0["ex"]).map(id) == objects(source["ex"]).map(id)
            }) { routineMap[id(source)] = id(same); continue }
            let newID = UUID().uuidString; routineMap[id(source)] = newID
            var value = source; value["id"] = .string(newID)
            value["ex"] = .array(objects(source["ex"]).map { entry in
                var result = entry; result["id"] = .string(exMap[id(entry)] ?? id(entry))
                if entry["subs"] != nil { result["subs"] = .array(strings(entry["subs"]).map { .string(exMap[$0] ?? $0) }) }
                return .object(result)
            })
            routines.append(value)
        }
        var fields: [String: JSONValue] = ["routines": .array(routines.map(JSONValue.object)), "customEx": .array(customs.map(JSONValue.object))]
        if applySchedule {
            var week: [String: JSONValue] = bundle.starterKey == nil ? [:] : (backup.raw["week"]?.object ?? [:])
            for d in 0...6 {
                let ids = strings(bundle.week[String(d)]).compactMap { routineMap[$0] }
                if !ids.isEmpty { week[String(d)] = .array(ids.map(JSONValue.string)) }
            }
            fields["week"] = .object(week)
        }
        return fields
    }
    static func export(_ backup: OpenGymBackup) throws -> Data {
        let allowed = Set(["id","sets","mode","reps","sec","min","speed","incline","weight","bodyweight","side","prog","inc","backoff","lastToFailure","deloadFactor","dbLoad","repsMin","repsMax","setsMax","restSec","restOff","warmupRestSec","warmupRestOff","sideRestSec","sideRestOff","sg","sgName","sgRest","note","warmupSets","intensifier","pyramid","pyramidRest","pyramidWeight","subs"])
        let routines = try objects(backup.raw["routines"]).map { source -> JSONValue in
            var r = source.filter { ["id","name","emoji","prog","excludeFromProgression"].contains($0.key) }
            r["ex"] = .array(try objects(source["ex"]).map { entry in
                try SetSemantics.validateModes(entry)
                if let warmup = entry["warmup"], warmup != .null, warmup != .array([]) {
                    throw GymError.invalidInput("含旧版逐组热身处方，计划包导出尚不支持；请用完整备份导出，避免丢失")
                }
                var normalized = entry; let mode = SetSemantics.mode(entry); normalized["mode"] = .string(mode)
                if mode == "time" { normalized["sec"] = entry["sec"] ?? entry["seconds"] ?? entry["durationSec"] ?? .number(0) }
                return .object(normalized.filter { allowed.contains($0.key) })
            }); return .object(r)
        }
        let used = Set(routines.flatMap { objects($0.object?["ex"]).flatMap { entry in [id(entry)] + strings(entry["subs"]) } })
        let customs = objects(backup.raw["customEx"]).filter { used.contains(id($0)) }.map { source in JSONValue.object(source.filter { ["id","n","bp","aliases","desc","eq","tg","primaries","secondaries","muscleGroups","url"].contains($0.key) }) }
        let payload: JSONValue = .object(["opengym_plan": .number(1), "exported": .string(iso()), "name": .string(NativeLocalization.lookup("openGym 计划")), "unit": .string(backup.unit), "routines": .array(routines), "customEx": .array(customs), "week": backup.raw["week"] ?? .object([:])])
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; return try encoder.encode(payload)
    }
    static func starter(_ key: String, unit: String, equipment: [String]? = nil) throws -> NativePlanBundle {
        guard let plan = starterData[key]?.object, let definitions = plan["routines"]?.array else { throw GymError.invalidInput("未知模板") }
        var routines: [[String: JSONValue]] = []
        var swapped = 0; var dropped = 0
        for value in definitions {
            guard let row = value.array, row.count == 4, let key = row[0].string, let name = row[1].string, let exercises = row[3].array else { throw GymError.invalidInput("模板损坏") }
            var taken = Set(exercises.compactMap { $0.array?.first?.string })
            let entries = try exercises.compactMap { value -> JSONValue? in
                guard let values = value.array, values.count == 3, let id = values[0].string else { throw GymError.invalidInput("模板动作损坏") }
                var selectedID = id
                if let equipment, let exercise = ExerciseCatalogue.index[id], !NativeEquipmentFilter.available(exercise, equipment: equipment) {
                    guard let substitute = substitute(exercise, equipment: equipment, taken: taken) else { dropped += 1; return nil }
                    selectedID = self.id(substitute); taken.insert(selectedID); swapped += 1
                }
                return .object(["id": .string(selectedID), "sets": values[1], "reps": values[2], "weight": .number(0)])
            }
            if !entries.isEmpty { routines.append(["id": .string(key), "name": .string(NativeLocalization.lookup(name)), "emoji": row[2], "ex": .array(entries)]) }
        }
        var week: [String: JSONValue] = [:]
        for value in plan["schedule"]?.array ?? [] {
            if let row = value.array, row.count == 2, let day = row[0].number, routines.contains(where: { $0["id"] == row[1] }) { week[String(Int(day))] = .array([row[1]]) }
        }
        return NativePlanBundle(name: NativeLocalization.lookup(starterNames[key] ?? key), routines: routines, customs: [], week: week, sourceUnit: unit, destinationUnit: unit, warnings: [equipment == nil ? NativeLocalization.lookup("按上游原始模板载入。目标重量为 0，请训练前确认。") : NativeLocalization.string("plan.warning.equipment \(String(swapped)) \(String(dropped))")], starterKey: key)
    }
    /// Match only known app-authored template names; never rename a saved routine.
    private static func starterNameAliases(_ name: String) -> Set<String> {
        let names = starterData.values.flatMap { $0.object?["routines"]?.array ?? [] }.compactMap { $0.array?.dropFirst().first?.string }
        for original in names {
            let aliases = Set([original, NativeLocalization.lookup(original, language: "en"), NativeLocalization.lookup(original, language: "zh")])
            if aliases.contains(name) { return aliases }
        }
        return [name]
    }
    private static let equipmentWords = Set((Array(NativeEquipmentFilter.knownEquipment) + ["bench","pull-up bar","clubbell","macebell","lever","leverage","machine","sled"]).flatMap { $0.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted) })
    private static func words(_ item: [String: JSONValue]) -> Set<String> {
        Set((item["n"]?.string ?? "").lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty && !equipmentWords.contains($0) })
    }
    private static func similarity(_ a: Set<String>, _ b: Set<String>) -> Double {
        let intersection = a.intersection(b).count
        return intersection == 0 ? 0 : Double(intersection) / Double(a.union(b).count)
    }
    private static func substitute(_ original: [String: JSONValue], equipment: [String], taken: Set<String>) -> [String: JSONValue]? {
        let haveBall = equipment.contains("stability ball") || equipment.contains("bosu ball")
        let originalWords = words(original)
        let helpers = Set(strings(original["sm"]) + [original["mg"]?.string ?? ""])
        var best: [String: JSONValue]?; var bestScore = -Double.infinity
        for candidate in ExerciseCatalogue.all {
            guard candidate["bp"] == original["bp"], !taken.contains(id(candidate)),
                  NativeEquipmentFilter.available(candidate, equipment: equipment) else { continue }
            let name = candidate["n"]?.string ?? ""
            if name.contains(#/stretch|isometric|squeeze|yoga|\bpose\b|toe touch|\broll(er)?\b|mobility|circles|warm-?up|boxing|against wall/#.wordBoundaryKind(.simple).ignoresCase()) { continue }
            if !haveBall && name.contains(#/exercise ball|stability ball|swiss ball|bosu/#.ignoresCase()) { continue }
            let sm = similarity(helpers, Set(strings(candidate["sm"]) + [candidate["mg"]?.string ?? ""]))
            guard candidate["tg"] == original["tg"] || candidate["mg"] == original["mg"] || sm > 0 else { continue }
            let score = (candidate["tg"] == original["tg"] ? 2.0 : 0) + (candidate["mg"] == original["mg"] ? 1.0 : 0) +
                3 * similarity(originalWords, words(candidate)) + 2 * sm -
                (original["eq"]?.string != "body weight" && candidate["eq"]?.string == "body weight" ? 3.0 : 0)
            if score > bestScore || (score == bestScore && id(candidate) < best.map(id) ?? "") { best = candidate; bestScore = score }
        }
        return best
    }
    static let starterNames = ["ppl": "推 / 拉 / 腿（3 天）", "upper-lower": "上肢 / 下肢（4 天）", "full-body": "全身（3 天）", "5x5": "5 × 5（3 天）"]

    static func queueIDs(_ backup: OpenGymBackup) -> [String] {
        let valid = Set(objects(backup.raw["routines"]).map(id)); var seen = Set<String>()
        return strings(backup.raw["queue"]?.object?["ids"]).filter { valid.contains($0) && seen.insert($0).inserted }
    }
    static func queueDone(_ backup: OpenGymBackup) -> Set<String> {
        guard let queue = backup.raw["queue"]?.object, let since = queue["since"]?.number else { return [] }
        let starts = queue["startsOn"]?.string ?? iso(Date(timeIntervalSince1970: since / 1000))
        let routines = objects(backup.raw["routines"])
        return Set(queueIDs(backup).filter { rid in
            backup.workouts.contains { workout in
                let ids = strings(workout.raw["routineIds"] ?? workout.raw["routineId"])
                guard ids.contains(rid) else { return false }
                let name = routines.first { id($0) == rid }?["name"]?.string ?? ""
                return (workout.start ?? 0) >= since ||
                    (queue["strict"]?.bool != true && workout.date >= starts && workout.name.components(separatedBy: " + ").contains(name))
            }
        })
    }
    static func startNewPass(_ backup: OpenGymBackup, now: Date = Date()) throws -> [String: JSONValue] {
        guard backup.active == nil else { throw GymError.invalidInput("请先结束进行中的训练，再重开轮次") }
        guard var rotation = backup.raw["rotation"]?.object, let rid = rotation["id"]?.string else { throw GymError.invalidInput("请先建立轮换") }
        let valid = Set(objects(backup.raw["routines"]).map(id))
        let sequence = strings(rotation["sequence"]).filter { $0 == "rest" || valid.contains($0) }
        guard let first = sequence.firstIndex(where: { $0 != "rest" }) else { throw GymError.invalidInput("轮换没有有效例程") }
        var ids: [String] = []
        for value in sequence[first...] {
            if value == "rest" || ids.contains(value) { break }; ids.append(value)
        }
        var since = now.timeIntervalSince1970 * 1000
        let oldIDs = queueIDs(backup)
        let oldStart = backup.raw["queue"]?.object?["startsOn"]?.string ?? ""
        // Past pass future-clock records must not instantly credit a freshly reset pass.
        for workout in backup.workouts where workout.date >= oldStart {
            if !Set(strings(workout.raw["routineIds"] ?? workout.raw["routineId"])).isDisjoint(with: Set(oldIDs)) {
                since = max(since, (workout.start ?? 0) + 1)
            }
        }
        let today = iso(now); var days = backup.raw["dayPlan"]?.object ?? [:]
        for (date, value) in days where date >= today && oldIDs.contains(value.string ?? "") { days.removeValue(forKey: date) }
        rotation["at"] = .number(Double(first))
        let queue: [String: JSONValue] = ["ids": .array(ids.map(JSONValue.string)), "since": .number(since), "startsOn": .string(today), "label": rotation["label"] ?? .string("我的轮换"), "strict": .bool(true), "rotationId": .string(rid)]
        return ["rotation": .object(rotation), "queue": .object(queue), "dayPlan": .object(days), "scheduleMode": .string("rotation")]
    }
    private static let starterData: [String: JSONValue] = (try? JSONDecoder().decode(JSONValue.self, from: Data(starterSource.utf8)))?.object ?? [:]
    static let aliases: [String: String] = (try? JSONDecoder().decode([String: String].self, from: Data(aliasSource.utf8))) ?? [:]
    private static let starterSource = #"""
{"ppl":{"routines":[["push","Push Day","barbell",[["0025",4,8],["0047",3,10],["0426",3,10],["0334",3,12],["0241",3,12],["0251",3,10]]],["pull","Pull Day","pullup",[["2330",4,10],["0027",4,8],["1323",3,10],["0031",3,10],["0313",3,12]]],["legs","Leg Day","legs",[["0043",4,8],["0085",3,10],["0739",3,12],["0585",3,12],["0586",3,12],["0605",4,15]]]],"schedule":[[1,"push"],[3,"pull"],[5,"legs"]]},"upper-lower":{"routines":[["upper-a","Upper A","barbell",[["0025",3,8],["2330",3,10],["0047",2,10],["1323",2,10],["0334",2,12],["0241",2,12],["0031",2,12]]],["lower-a","Lower A","legs",[["0043",3,8],["0085",3,8],["0739",2,10],["0586",2,12],["0605",3,15]]],["upper-b","Upper B","barbell",[["0047",3,8],["0027",3,8],["0426",2,10],["2330",2,10],["0334",2,12],["0241",2,12],["0313",2,12]]],["lower-b","Lower B","legs",[["0739",3,10],["0085",2,10],["0585",2,12],["0586",3,12],["0605",3,15]]]],"schedule":[[1,"upper-a"],[2,"lower-a"],[4,"upper-b"],[5,"lower-b"]]},"full-body":{"routines":[["fb-a","Full Body A","figureStrength",[["0043",3,8],["0025",3,8],["2330",3,10],["0586",3,12],["0334",2,12],["0031",2,12]]],["fb-b","Full Body B","figureStrength",[["0085",3,8],["0047",3,10],["1323",3,10],["0585",3,12],["0334",2,12],["0241",2,12]]],["fb-c","Full Body C","figureStrength",[["0739",3,10],["0025",2,10],["0027",3,10],["0426",2,10],["0586",3,12],["0605",3,15]]]],"schedule":[[1,"fb-a"],[3,"fb-b"],[5,"fb-c"]]},"5x5":{"routines":[["5x5-a","5×5 A","barbell",[["0043",5,5],["0025",5,5],["0027",5,5]]],["5x5-b","5×5 B","barbell",[["0085",5,5],["0426",5,5],["2330",5,5]]],["5x5-c","5×5 C","barbell",[["0739",5,5],["0047",5,5],["1323",5,5]]]],"schedule":[[1,"5x5-a"],[3,"5x5-b"],[5,"5x5-c"]]}}
"""#
    private static let aliasSource = #"""
{"1019":"3841","1055":"1168","1057":"1169","1066":"3359","1085":"7274","1089":"9503","1092":"6220","1114":"7275","1118":"7278","1142":"7279","1185":"5265","1474":"3034","1475":"3035","1477":"3114","1613":"4826","1846":"4516","1847":"4286","1849":"11383","1853":"11010","1945":"3472","1950":"3396","2145":"2072","2156":"7281","2160":"3903","2196":"0685","2201":"3567","2210":"0417","2211":"0605","2212":"1391","2213":"0085","2214":"0032","2215":"0044","2216":"1060","2217":"0291","2218":"0336","2219":"0381","2220":"0413","2221":"0431","2222":"1459","2223":"0586","2225":"0026","2226":"0078","2227":"0099","2228":"1410","2229":"0120","2230":"0162","2231":"0192","2232":"0246","2233":"0310","2235":"0392","2236":"0395","2237":"0405","2238":"0447","2239":"0313","2240":"0391","2241":"0433","2242":"0027","2243":"0198","2244":"0167","2245":"0861","2246":"1350","2247":"0150","2248":"0194","2250":"1451","2251":"0351","2252":"0179","2253":"0308","2254":"0289","2255":"0596","2256":"0585","2257":"0599","2260":"2259","2261":"2258","2262":"1161","2263":"2192","2264":"2138","2280":"1943","2281":"1760","2295":"7019","2299":"0499","2313":"0168","2316":"5631","2320":"0112","2322":"5121","2332":"0857","2356":"0534","2366":"5632","2369":"0175","2370":"3030","2372":"0297","2373":"0354","2374":"0514","2376":"0129","2377":"2951","2378":"1490","2379":"1326","2380":"0426","2382":"1327","2383":"0471","2384":"0743","2385":"0372","2386":"2137","2387":"1269","2388":"0047","2389":"0063","2390":"0430","2391":"0030","2392":"0378","2416":"7282","2421":"10899","2422":"4036","2426":"0185","2427":"1030","2428":"2193","2430":"4030","2433":"2432","2435":"5699","2436":"0138","2437":"0333","2438":"0200","2439":"0188","2440":"0025","2441":"0314","2442":"1270","2443":"1495","2444":"1453","2445":"1452","2446":"1011","2447":"0865","2448":"0826","2449":"0282","2450":"0277","2451":"0243","2452":"0301","2453":"0033","2454":"1300","2455":"1479","2456":"0576","2457":"0577","2460":"6607","2467":"0118","2472":"3523","2476":"0001","2477":"0041","2478":"0054","2479":"0080","2480":"0095","2481":"0104","2482":"0293","2483":"0294","2484":"0300","2486":"0340","2488":"2188","2490":"2311","2491":"5123","2492":"0154","2493":"0315","2494":"0320","2495":"1674","2496":"0374","2497":"0070","2498":"0451","2499":"0446","2501":"0114","2502":"0042","2503":"0049","2504":"0321","2505":"0324","2506":"0072","2507":"0330","2508":"0081","2510":"0327","2512":"0158","2513":"0191","2514":"0319","2516":"0325","2517":"0117","2518":"0124","2519":"1719","2520":"0207","2521":"0322","2522":"2429","2524":"4428","2528":"0009","2529":"0017","2530":"0475","2531":"0489","2532":"0519","2533":"0521","2534":"0528","2535":"0532","2536":"0536","2537":"0549","2538":"0687","2539":"0689","2540":"0832","2541":"0981","2542":"1209","2543":"1222","2545":"1354","2546":"1399","2547":"1529","2548":"1600","2549":"1658","2550":"1717","2551":"1764","2552":"1867","2553":"1869","2554":"1992","2556":"2159","2557":"2162","2558":"2335","2559":"0846","2565":"0128","2568":"4674","2573":"3502","2574":"4630","2575":"0019","2576":"0222","2577":"0223","2578":"0226","2579":"0220","2580":"0229","2581":"0190","2582":"0260","2583":"0311","2584":"0285","2585":"0307","2586":"0337","2587":"0346","2588":"0344","2590":"0353","2591":"0355","2592":"0286","2593":"0404","2594":"0388","2595":"0387","2596":"0406","2597":"0407","2598":"0420","2599":"0427","2600":"0363","2601":"0362","2602":"0090","2603":"0086","2604":"0091","2605":"0109","2606":"0092","2607":"0056","2608":"2267","2609":"1425","2610":"1385","2613":"2398","2614":"0659","2615":"0259","2617":"0750","2618":"1328","2619":"1348","2620":"1277","2621":"1295","2622":"1329","2623":"1330","2624":"0409","2625":"1387","2626":"1278","2627":"1283","2628":"0365","2629":"0366","2630":"0368","2631":"0369","2632":"0397","2633":"0401","2634":"1756","2635":"1757","2636":"0432","2637":"0075","2638":"0046","2639":"0533","2640":"0860","2641":"1646","2642":"1647","2643":"1648","2644":"1654","2645":"0296","2646":"1657","2647":"1659","2648":"1736","2649":"0971","2650":"0873","2651":"0467","2652":"0473","2653":"0484","2654":"0524","2655":"0773","2657":"2656","2667":"0763","2668":"1372","2669":"0339","2670":"0768","2672":"1393","2673":"0306","2674":"0874","2675":"0235","2676":"0088","2677":"0284","2678":"0151","2679":"0655","2680":"0343","2681":"1411","2682":"1412","2684":"0358","2685":"1415","2686":"0364","2687":"0367","2688":"0107","2691":"0359","2692":"0061","2693":"0106","2694":"0139","2695":"1413","2696":"0231","2697":"0283","2698":"1650","2699":"0084","2700":"0212","2701":"0271","2702":"0476","2703":"0491","2704":"0678","2739":"3337","2759":"1034","2794":"1160","2813":"2812","2816":"2815","2817":"0100","2818":"0323","2819":"1614","2820":"2198","2821":"1334","2822":"0602","2823":"1274","2824":"1433","2825":"1417","2826":"0103","2827":"2828","2829":"2830","2832":"2831","2833":"2834","2847":"6103","2865":"2307","2867":"4310","2881":"0662","2882":"0233","2883":"1454","2884":"0448","2885":"0606","2886":"2887","2888":"3813","2893":"3586","2896":"5466","2898":"3501","2923":"3822","2953":"2954","2955":"2956","2958":"2957","2959":"2960","2965":"2964","2967":"2966","2971":"2970","2973":"2972","2975":"2974","2977":"2976","2979":"2978","2981":"2980","2983":"2982","2985":"2984","2995":"2996","3003":"3004","3005":"3006","3008":"3007","3014":"3013","3015":"3016","3020":"3019","3022":"0982","3024":"0991","3025":"0024","3026":"0035","3027":"0038","3028":"0052","3029":"0082","3031":"1456","3032":"1457","3033":"0126","3036":"1771","3038":"0148","3039":"0149","3041":"1630","3042":"1631","3043":"0152","3044":"0153","3045":"0157","3046":"1261","3047":"1722","3049":"0169","3050":"0171","3051":"0172","3052":"0173","3053":"0174","3054":"0178","3055":"1634","3056":"0184","3057":"1638","3058":"0202","3059":"0204","3060":"0211","3061":"2144","3062":"1641","3063":"0213","3064":"1642","3065":"1643","3066":"0219","3067":"1644","3069":"0239","3070":"1728","3071":"0276","3072":"1845","3073":"3972","3074":"2401","3076":"1437","3077":"2402","3078":"1733","3079":"0863","3080":"1735","3081":"1293","3082":"1379","3085":"0422","3087":"2404","3089":"0469","3090":"1761","3093":"0508","3097":"0574","3098":"0575","3099":"0578","3100":"0581","3101":"0587","3103":"1872","3104":"1349","3105":"2315","3106":"0594","3107":"0604","3111":"0769","3112":"1396","3115":"0814","3118":"3119","3131":"3132","3133":"3122","3134":"3123","3135":"3124","3136":"3657","3137":"3658","3138":"3659","3139":"3660","3140":"3661","3143":"3144","3146":"3145","3148":"3147","3151":"3149","3152":"3150","3155":"3156","3157":"3158","3159":"3162","3160":"3161","3163":"3166","3164":"3165","3169":"3167","3170":"3168","3177":"0593","3179":"3870","3205":"3225","3206":"3226","3207":"3227","3208":"3228","3209":"3229","3210":"3230","3246":"4283","3247":"4282","3252":"4287","3255":"3997","3261":"3201","3262":"1163","3267":"10913","3285":"1419","3406":"1364","3421":"0394","3423":"3422","3424":"3234","3425":"3319","3426":"0856","3427":"3335","3429":"2292","3430":"2397","3431":"0437","3432":"0438","3434":"3433","3437":"0778","3445":"3368","3446":"3336","3447":"3448","3450":"3449","3451":"1624","3453":"3452","3455":"3454","3456":"3457","3519":"3518","3520":"3388","3521":"0411","3549":"7384","3592":"0031","3594":"0116","3595":"0123","3596":"1204","3597":"1205","3598":"0218","3599":"0251","3600":"0253","3601":"0332","3602":"0350","3603":"0445","3604":"0474","3605":"0562","3607":"0573","3608":"1195","3609":"0582","3610":"1041","3611":"0597","3612":"0598","3613":"1037","3614":"0607","3615":"0673","3618":"0752","3619":"0760","3620":"0765","3624":"2141","3625":"2140","3626":"0853","3627":"1429","3628":"1367","3629":"0584","3646":"5873","3647":"0600","3648":"0028","3649":"1031","3753":"0595","3754":"1047","3755":"0377","3756":"1611","3762":"1673","3763":"1672","3766":"3767","3800":"1243","3801":"0006","3802":"3531","3803":"3535","3807":"3581","3811":"1460","3817":"3556","3837":"0641","3839":"1005","3840":"1498","3842":"0983","3843":"0990","3844":"2997","3846":"0777","3884":"0507","3895":"0674","3897":"0498","3898":"1865","3900":"1763","3901":"3320","3902":"3322","3931":"1368","3932":"0257","3936":"3503","3937":"3012","3938":"0329","3940":"1729","3941":"0373","3949":"3908","3953":"6092","3957":"4435","3974":"1369","3975":"0977","3976":"1022","4005":"3142","4032":"0851","4037":"1311","4265":"4009","4267":"1482","4268":"2110","4269":"3640","4270":"4006","4271":"4003","4274":"3509","4275":"3999","4277":"1378","4281":"1564","4284":"0457","4285":"1511","4289":"1403","4297":"1812","4298":"1346","4301":"0669","4302":"0672","4303":"1585","4304":"1390","4305":"0690","4306":"1587","4308":"0721","4311":"1805","4313":"1363","4316":"1813","4317":"1599","4319":"1398","4320":"0794","4321":"1796","4323":"1428","4324":"0796","4325":"1388","4337":"5921","4427":"1590","4460":"4459","4461":"5047","4508":"1494","4513":"1512","4514":"1777","4517":"0550","4519":"0554","4520":"0530","4522":"1187","4525":"3574","4526":"4098","4529":"5099","4537":"6156","4614":"2963","4642":"3930","4643":"1244","4645":"0630","4655":"4882","4656":"5170","4657":"3667","4659":"5635","4660":"3699","4661":"4506","4664":"5172","4666":"5080","4668":"4692","4670":"4690","4676":"3564","4759":"8192","4774":"7385","4813":"4691","4814":"4693","4915":"8189","4925":"4883","4943":"3826","4946":"5078","4947":"5081","4996":"3238","5000":"4008","5082":"4616","5085":"5126","5112":"4824","5114":"4615","5177":"3769","5184":"2266","5209":"3666","5215":"5214","5251":"3469","5252":"4580","5262":"5243","5263":"5241","5264":"4982","5267":"0248","5268":"4688","5269":"4921","5270":"4726","5410":"5371","5411":"5372","5412":"5373","5413":"5374","5414":"5375","5415":"5376","5416":"5377","5417":"5378","5418":"5379","5419":"5380","5420":"5381","5421":"5382","5422":"5383","5423":"5384","5424":"5385","5425":"5386","5426":"5387","5427":"5389","5428":"5390","5429":"5391","5430":"5392","5431":"2203","5432":"5393","5433":"5388","5434":"2202","5435":"2204","5436":"5394","5437":"5395","5438":"2206","5439":"2209","5440":"5396","5441":"5397","5442":"5398","5494":"3552","5602":"6094","5690":"4420","5722":"1063","5734":"1179","5755":"4291","5761":"3110","5766":"6017","5775":"3731","5777":"4456","5778":"4951","5780":"2150","5782":"5035","5786":"3888","5788":"1875","5893":"6007","5937":"6006","5956":"6010","5964":"0180","5999":"5998","6003":"6002","6004":"6005","6009":"6008","6012":"6011","6015":"6014","6018":"6019","6022":"6024","6023":"6025","6028":"6027","6029":"5997","6030":"0650","6062":"7276","6091":"5050","6093":"6026","6095":"5537","6096":"6097","6099":"6098","6101":"6100","6102":"3196","6212":"6211","6213":"6214","6484":"5330","6556":"4397","6557":"7374","6614":"6913","6615":"6914","6694":"5302","6695":"6545","6696":"0734","6697":"5854","6736":"8085","6784":"6785","7002":"0748","7003":"0757","7004":"0866","7028":"3484","7069":"0122","7071":"0579","7118":"1245","7157":"1246","7172":"4800","7197":"4398","7253":"1053","7399":"5033","7428":"3668","7430":"3913","7824":"5195","8000":"5067","8043":"1202","8062":"1811","8097":"0653","8111":"4988","8186":"5153","8190":"3723","8370":"3677","8372":"1059","8373":"1705","8508":"4056","8839":"2775","8893":"4059","9161":"8195","9212":"11374","9600":"1781","9724":"4567","9736":"0812","9739":"0201","9760":"4117","10441":"4193","10585":"1755","10713":"4756","10766":"5094","10767":"9695","10768":"3525","10776":"4838","10872":"10871","10874":"10873","10876":"10875","10878":"10877","10880":"10879","10984":"1530","11009":"2127","11217":"1597","11280":"0747","11301":"0224","11302":"2736","11304":"11303","11305":"3281","11306":"0767","11307":"1194","11308":"11309","11318":"11317","11319":"4958","11320":"3692","11435":"11436","11437":"0130","11438":"5261","11439":"0663","11440":"1301","11441":"1316","11442":"0830","11539":"10294","11658":"1032","11881":"0125","0004":"5266","0008":"3590","0132":"3639","0135":"1241","0141":"2466","0144":"4881","0146":"3037","0156":"0868","0217":"3233","0249":"1051","0252":"4509","0254":"3996","0265":"4296","0266":"3821","0270":"3838","0280":"0279","0440":"4671","0441":"1167","0442":"3086","0444":"4672","0460":"3088","0465":"0463","0477":"3091","0478":"3092","0483":"4673","0506":"4438","0509":"3650","0511":"2612","0512":"1166","0515":"3765","0516":"3094","0557":"5810","0563":"3095","0566":"5154","0618":"1065","0626":"4288","0644":"4004","0645":"3108","0646":"4675","0671":"0872","0682":"0664","0695":"4307","0704":"1774","0729":"3435","0732":"1759","0737":"3109","0745":"4312","0779":"4314","0780":"3113","0787":"1197","0797":"3223","0802":"1064","0804":"3436","0819":"5514","0824":"4620","0825":"3622","0877":"5813","0879":"3048","0883":"2611","0887":"5825","0895":"4618","0896":"5607","0898":"3757","0899":"4031","0900":"4029","0904":"4080","0914":"3939","0916":"1502","0918":"3896","0920":"3780","0922":"4034","0925":"4033","0929":"3845","0932":"3847","0933":"3591","0936":"4512","0937":"4510","0939":"4299","0940":"4300","0941":"4511"}
"""#
}

enum NativeEquipmentFilter {
    static let knownEquipment = Set(ExerciseCatalogue.all.compactMap { $0["eq"]?.string })
    static func equipment(_ profile: [String: JSONValue]) -> [String] {
        var have = Set(NativePlanTransfer.strings(profile["equipment"]))
        let version = profile["accV"]?.number ?? 0
        if version < 1 { have.formUnion(["bench", "pull-up bar"]) }
        if version < 2 && have.contains("roller") { have.insert("massage ball") }
        return Array(have)
    }
    static func available(_ item: [String: JSONValue], equipment: [String]) -> Bool {
        let backup = try? OpenGymBackup(raw: ["workouts": .array([]), "equipFilterOn": .bool(true), "activeEquipId": .string("filter"), "equipProfiles": .array([.object(["id": .string("filter"), "equipment": .array(equipment.map(JSONValue.string)), "accV": .number(2)])])])
        return available(item, backup: backup)
    }
    static func activeProfile(_ backup: OpenGymBackup?) -> [String: JSONValue]? {
        guard backup?.raw["equipFilterOn"]?.bool == true else { return nil }
        return NativePlanTransfer.objects(backup?.raw["equipProfiles"]).first { $0["id"]?.string == backup?.raw["activeEquipId"]?.string }
    }
    static func available(_ item: [String: JSONValue], backup: OpenGymBackup?) -> Bool {
        let eq = item["eq"]?.string ?? ""
        if backup?.raw["dumbbells"]?.object?["none"]?.object?["on"]?.bool == true && eq == "dumbbell" { return false }
        guard let profile = activeProfile(backup) else { return true }
        var have = Set(NativePlanTransfer.strings(profile["equipment"]))
        let version = profile["accV"]?.number ?? 0
        if version < 1 { have.formUnion(["bench", "pull-up bar"]) }
        if version < 2 && have.contains("roller") { have.insert("massage ball") }
        let known = knownEquipment
        if !eq.isEmpty && eq != "body weight" && known.contains(eq) && !have.contains(eq) { return false }
        // Upstream lets custom equipment unknown to the catalogue through.
        if !eq.isEmpty && !known.contains(eq) { return true }
        if ["leverage machine", "sled machine", "assisted"].contains(eq) { return true }
        let name = (item["n"]?.string ?? "").lowercased()
        var required = Set(NativePlanTransfer.strings(item["nd"]).filter { ["bench", "pull-up bar"].contains($0) })
        if name.contains(#/\bbench\b|\bincline\b|\bdecline\b/#.wordBoundaryKind(.simple)) { required.insert("bench") }
        if name.contains(#/pull-up|pull up|chin-up|\bchin\b|hanging|muscle-up|muscle up/#.wordBoundaryKind(.simple)) { required.insert("pull-up bar") }
        return required.isSubset(of: have)
    }
}
