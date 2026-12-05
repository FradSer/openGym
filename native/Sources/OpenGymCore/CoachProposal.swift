// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

// Pure port of the Coach change-set apply / resolve / rollback engine. Sources:
//   api/coach/core/validate.js  - the closed list, per-type `after` checks, target resolution
//   frontend/src/lib/coach.js   - CHANGE_APPLY, pushSnapshot / revertLast, applyChangeSet
//   CoachChat.jsx, api/coach/jobs.js - accept / reject / dismiss, the remote resolve body
//
// Works on one state dictionary `[String: JSONValue]`. Every entry point is a value-in /
// value-out transform: it never mutates the caller's state. A malformed proposal, or a change
// that fails part-way through, throws and returns no new state, so no partial write escapes.
// Consent, provider and unknown fields are never written.

private typealias CPObj = [String: JSONValue]

// The 18 server-validated change types, in the order of validate.js CHANGE_TYPES.
private let kChangeTypes: [String] = [
    "add-exercise", "remove-exercise", "swap-exercise",
    "sets", "reps", "repsMin", "repsMax", "sec", "cardio",
    "reorder", "superset",
    "routine-prog", "exercise-prog", "inc",
    "add-routine", "remove-routine", "rename-routine",
    "week",
]
private let kPolicies: Set<String> = ["off", "linear", "greyskull", "double", "triple", "time"]
private let kModes: Set<String> = ["reps", "time", "cardio"]

// Exercises that any change touching one exercise must resolve against.
private let kNeedsEx: Set<String> = [
    "remove-exercise", "swap-exercise", "sets", "reps", "repsMin", "repsMax",
    "sec", "cardio", "exercise-prog", "inc", "superset",
]

// The exact state field path each type writes. Mirrors CHANGE_APPLY in lib/coach.js.
private let kFieldPaths: [String: String] = [
    "add-exercise": "routines[].ex[]+",
    "remove-exercise": "routines[].ex[]-",
    "swap-exercise": "routines[].ex[].id",
    "sets": "routines[].ex[].sets",
    "reps": "routines[].ex[].reps",
    "repsMin": "routines[].ex[].repsMin",
    "repsMax": "routines[].ex[].repsMax",
    "sec": "routines[].ex[].sec",
    "cardio": "routines[].ex[].min|speed",
    "inc": "routines[].ex[].inc",
    "exercise-prog": "routines[].ex[].prog",
    "routine-prog": "routines[].prog",
    "reorder": "routines[].ex[]",
    "superset": "routines[].ex[].sg",
    "add-routine": "routines[]+",
    "remove-routine": "routines[]-,week[],dayPlan[]-",
    "rename-routine": "routines[].name",
    "week": "week[]",
]

// The state keys the engine may write (and therefore snapshots for undo).
private let kWritableKeys = ["routines", "week", "queue", "settings", "dayPlan", "coach"]

// The result of one atomic apply.
public struct CoachProposalOutcome: Sendable, Equatable {
    public let state: [String: JSONValue]
    public let applied: [String]
    public let rejected: [String]
    public let stale: [String]
    public let undo: [String: JSONValue]
    public let resolve: [String: JSONValue]
}

// Undo data: the exact prior values of everything the engine may write.
public struct CoachUndo: Sendable {
    public let data: [String: JSONValue]
    /// Put the plan back to its pre-apply values. The `coach` namespace is restored field by
    /// field from the snapshot so consent and provider fields are never overwritten, and the
    /// apply ledger is dropped so the same proposal can be applied again after a revert.
    public func restore(_ state: [String: JSONValue]) -> [String: JSONValue] {
        var next = state
        // The plan keys go back to their exact pre-apply values. Consent, provider, chat and any
        // unknown coach / top-level fields are never written by a revert: they stay as they are.
        for key in kWritableKeys where key != "coach" {
            if let prior = data[key] { next[key] = prior }
            else { next.removeValue(forKey: key) }
        }
        var coach = next["coach"]?.object ?? [:]
        coach.removeValue(forKey: "appliedProposals")   // so the proposal can be applied again
        if let prior = data["coach"]?.object?["snapshots"] { coach["snapshots"] = prior }
        else { coach.removeValue(forKey: "snapshots") }
        if coach.isEmpty { next.removeValue(forKey: "coach") } else { next["coach"] = .object(coach) }
        return next
    }
}

public enum CoachProposal {
    // MARK: - public API

    /// The closed list of change types this engine can apply, and their exact field paths.
    public static var changeTypes: [String] { kChangeTypes }
    public static var fieldPaths: [String: String] { kFieldPaths }

    /// Apply a proposal to `state`. `accepted` / `rejected` decide each change by id;
    /// `dismissed` turns the whole card down and writes nothing to the plan. Stale changes
    /// are never applied. Throws on any malformed or unsupported proposal, leaving `state`
    /// untouched (value semantics make the apply atomic).
    public static func apply(
        _ proposal: [String: JSONValue],
        accepted: Set<String>,
        rejected: Set<String> = [],
        dismissed: Bool = false,
        state: [String: JSONValue],
        now: Date = Date()
    ) throws -> CoachProposalOutcome {
        let validated = try validate(proposal, state: state)
        let allIds = Set(validated.map(\.id))

        // Decisions may only name ids that exist in the proposal, and cannot overlap.
        guard accepted.isSubset(of: allIds), rejected.isSubset(of: allIds),
              accepted.isDisjoint(with: rejected) else {
            throw GymError.invalidInput(GymLocalization.string("提案决定包含未知或冲突的建议 ID"))
        }

        let staleIds = Set(validated.filter { $0.status == "stale" }.map(\.id))
        let appliedIds: Set<String> = dismissed ? [] : accepted.subtracting(staleIds)
        let rejectedIds = dismissed ? allIds : rejected.union(allIds.subtracting(appliedIds))

        // Snapshot the exact prior values of every key the engine can write.
        var prior = CPObj()
        for key in kWritableKeys {
            if let value = state[key] { prior[key] = value }
        }

        // Idempotence: a proposal already applied is a pure no-op (see notes in the tests).
        let key = proposalKey(proposal)
        let ledger = Set((state["coach"]?.object?["appliedProposals"]?.array ?? []).compactMap(\.string))
        if ledger.contains(key), !appliedIds.isEmpty {
            return CoachProposalOutcome(
                state: state, applied: [], rejected: validated.map(\.id), stale: Array(staleIds).sorted(),
                undo: prior,
                resolve: resolveBody(accepted: [], rejected: allIds, dismissed: false)
            )
        }

        var next = state
        var appliedOrder: [String] = []
        if !appliedIds.isEmpty {
            // Atomic: build a draft and only commit it after every change succeeds.
            var draft = next
            var coach = draft["coach"]?.object ?? [:]
            var snapshots = coach["snapshots"]?.array ?? []
            snapshots.append(snapshot(prior, proposalId: proposal["id"]?.string, now: now))
            coach["snapshots"] = .array(Array(snapshots.suffix(3)))
            var ledgerSet = ledger; ledgerSet.insert(key)
            coach["appliedProposals"] = .array(ledgerSet.sorted().map { .string($0) })
            draft["coach"] = .object(coach)   // consent / provider / unknown coach keys survive

            for change in validated where appliedIds.contains(change.id) {
                draft = try applyChange(change, to: draft)
                appliedOrder.append(change.id)
            }
            next = draft
        }

        return CoachProposalOutcome(
            state: next,
            applied: appliedOrder,
            rejected: validated.filter { rejectedIds.contains($0.id) }.map(\.id),
            stale: validated.filter { staleIds.contains($0.id) }.map(\.id),
            undo: prior,
            resolve: resolveBody(accepted: appliedOrder, rejected: rejectedIds, dismissed: dismissed)
        )
    }

    /// The exact `POST /api/coach/pending/resolve` body: {accepted:[ids], rejected:[ids], dismissed:bool}.
    public static func resolveBody(accepted: [String], rejected: Set<String>, dismissed: Bool) -> [String: JSONValue] {
        [
            "accepted": .array(accepted.map { .string($0) }),
            "rejected": .array(rejected.sorted().map { .string($0) }),
            "dismissed": .bool(dismissed),
        ]
    }

    /// Roll an apply back to the exact prior state. Workouts / history are untouched.
    public static func rollback(_ undo: [String: JSONValue], state: [String: JSONValue]) -> [String: JSONValue] {
        CoachUndo(data: undo).restore(state)
    }
}

// A validated change: the raw JSON plus its resolved id, type, target, after and status.
private struct Change {
    let id: String
    let type: String
    let target: CPObj
    let after: JSONValue
    let status: String
}

// MARK: - validation (mirror of api/coach/core/validate.js validateReview)

extension CoachProposal {
    fileprivate static func validate(_ proposal: CPObj, state: CPObj) throws -> [Change] {
        guard let list = proposal["changes"]?.array, list.count <= 25 else {
            throw GymError.invalidInput(GymLocalization.string("提案的 changes 必须是数组且不超过 25 条"))
        }
        let routines = routinesOf(state)
        var seen = Set<String>()
        var out: [Change] = []
        for (i, raw) in list.enumerated() {
            guard let c = raw.object else { throw GymError.invalidInput(GymLocalization.string("第 \(String(describing: i + 1)) 条建议不是对象")) }
            guard let type = c["type"]?.string, kChangeTypes.contains(type) else {
                throw GymError.invalidInput(GymLocalization.string("第 \(String(describing: i + 1)) 条建议的类型不受支持"))
            }
            guard let why = c["why"]?.string, !why.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw GymError.invalidInput(GymLocalization.string("第 \(String(describing: i + 1)) 条建议缺少依据 why"))
            }
            let id = c["id"]?.string ?? "c\(i)"
            guard seen.insert(id).inserted else { throw GymError.invalidInput(GymLocalization.string("建议 ID 重复")) }
            var target = c["target"]?.object ?? [:]
            var routine: CPObj? = nil
            if !["add-routine", "week"].contains(type) {
                guard let rid = target["routineId"]?.string,
                      let r = routines.first(where: { $0["id"]?.string == rid }) else {
                    throw GymError.invalidInput(GymLocalization.string("\(String(describing: id)): routineId 不在当前计划中"))
                }
                routine = r
            }
            if kNeedsEx.contains(type) {
                guard let eid = target["exId"]?.string, let r = routine,
                      exOf(r).contains(where: { $0["id"]?.string == eid }) else {
                    throw GymError.invalidInput(GymLocalization.string("\(String(describing: id)): exId 不在该训练中"))
                }
            }
            let after: JSONValue = c["after"] ?? .null
            try validateAfter(type: type, id: id, after: after, target: &target, routine: routine, routines: routines)
            let status = staleStatus(c, type: type, target: target, state: state)
            out.append(Change(id: id, type: type, target: target, after: after, status: status))
        }
        return out
    }
}

extension CoachProposal {
    // Per-type `after` checks. Bounds copied verbatim from validate.js (MAX_INC 50,
    // MAX_WEIGHT 1000, MAX_SPEED 60, sets 1-10, reps 1-100, sec 5-3600, min 1-180).
    fileprivate static func validateAfter(
        type: String, id: String, after: JSONValue, target: inout CPObj, routine: CPObj?, routines: [CPObj]
    ) throws {
        let bad = { (msg: String) in GymError.invalidInput(GymLocalization.string("\(String(describing: id)): \(String(describing: msg))")) }
        func intIn(_ v: JSONValue?, _ lo: Int, _ hi: Int) -> Bool {
            guard let n = v?.number, n.rounded() == n, Int(n) >= lo, Int(n) <= hi else { return false }
            return true
        }
        func numIn(_ v: JSONValue?, _ hi: Double) -> Bool {
            guard let n = v?.number, n > 0, n <= hi else { return false }
            return true
        }
        func str(_ v: JSONValue?) -> String? { v?.string }
        switch type {
        case "remove-exercise", "remove-routine": break
        case "sets": if !intIn(after, 1, 10) { throw bad(GymLocalization.string("after 必须是 1-10 的整数")) }
        case "reps": if !intIn(after, 1, 100) { throw bad(GymLocalization.string("after 必须是 1-100 的整数")) }
        case "repsMin", "repsMax": if !intIn(after, 1, 100) { throw bad(GymLocalization.string("after 必须是 1-100 的整数")) }
        case "sec": if !intIn(after, 5, 3600) { throw bad(GymLocalization.string("after 必须是 5-3600 秒")) }
        case "inc": if !numIn(after, 50) { throw bad(GymLocalization.string("after 必须是 0-50 的正数")) }
        case "routine-prog", "exercise-prog":
            guard let v = after.string, kPolicies.contains(v) else { throw bad(GymLocalization.string("after 必须是进阶策略")) }
        case "rename-routine":
            guard let v = after.string, !v.isEmpty else { throw bad(GymLocalization.string("after 必须是新名称")) }
        case "cardio":
            guard let a = after.object else { throw bad(GymLocalization.string("after 必须是含 min/speed 的对象")) }
            guard intIn(a["min"], 1, 180) || numIn(a["speed"], 60) else { throw bad(GymLocalization.string("after 必须带 min 或 speed")) }
        default: try validateStructuralAfter(type: type, id: id, after: after, target: target, routine: routine, routines: routines, bad: bad, intIn: intIn, numIn: numIn, str: str)
        }
    }
}

extension CoachProposal {
    // Structural types carry an object/array `after`; each field is checked against the closed
    // bounds and the live routine so a malformed proposal never reaches the plan.
    fileprivate static func validateStructuralAfter(
        type: String, id: String, after: JSONValue, target: CPObj, routine: CPObj?, routines: [CPObj],
        bad: (String) -> GymError,
        intIn: (JSONValue?, Int, Int) -> Bool,
        numIn: (JSONValue?, Double) -> Bool,
        str: (JSONValue?) -> String?
    ) throws {
        switch type {
        case "add-exercise":
            guard let a = after.object, let newId = str(a["id"]), !newId.isEmpty else { throw bad(GymLocalization.string("after.id 必须是动作库 ID")) }
            if let r = routine, exOf(r).contains(where: { $0["id"]?.string == newId }) { throw bad(GymLocalization.string("after.id 已在该训练中")) }
            if let mode = a["mode"]?.string, !kModes.contains(mode) { throw bad(GymLocalization.string("after.mode 不受支持")) }
            if let v = a["sets"], !intIn(v, 1, 10) { throw bad(GymLocalization.string("after.sets 超出 1-10")) }
            if let v = a["reps"], !intIn(v, 1, 100) { throw bad(GymLocalization.string("after.reps 超出 1-100")) }
            if let v = a["sec"], !intIn(v, 5, 3600) { throw bad(GymLocalization.string("after.sec 超出 5-3600")) }
            if let v = a["min"], !intIn(v, 1, 180) { throw bad(GymLocalization.string("after.min 超出 1-180")) }
            if let v = a["speed"], !numIn(v, 60) { throw bad(GymLocalization.string("after.speed 无效")) }
            if let v = a["weight"], !numIn(v, 1000) { throw bad(GymLocalization.string("after.weight 无效")) }
            if let v = a["prog"]?.string, !kPolicies.contains(v) { throw bad(GymLocalization.string("after.prog 不受支持")) }
            for key in ["repsMin", "repsMax"] { if let v = a[key], !intIn(v, 1, 100) { throw bad(GymLocalization.string("after.\(String(describing: key)) 超出 1-100")) } }
            if let v = a["setsMax"], !intIn(v, 1, 10) { throw bad(GymLocalization.string("after.setsMax 超出 1-10")) }
            if let v = a["position"], !intIn(v, 0, 20) { throw bad(GymLocalization.string("after.position 超出 0-20")) }
        case "swap-exercise":
            guard let a = after.object, let newId = str(a["id"]), !newId.isEmpty,
                  newId != target["exId"]?.string else { throw bad(GymLocalization.string("after.id 必须是不同动作 ID")) }
            if let v = a["sets"], !intIn(v, 1, 10) { throw bad(GymLocalization.string("after.sets 超出 1-10")) }
            if let v = a["reps"], !intIn(v, 1, 100) { throw bad(GymLocalization.string("after.reps 超出 1-100")) }
            if let v = a["weight"], !numIn(v, 1000) { throw bad(GymLocalization.string("after.weight 无效")) }
        case "reorder":
            guard let order = after.array, let r = routine else { throw bad(GymLocalization.string("after 必须是动作 ID 数组")) }
            let have = exOf(r).compactMap { $0["id"]?.string }
            let ids = order.compactMap(\.string)
            guard ids.count == have.count, Set(ids).count == have.count, Set(ids) == Set(have) else {
                throw bad(GymLocalization.string("after 必须恰好重排该训练已有动作"))
            }
        case "superset":
            guard let a = after.object else { throw bad(GymLocalization.string("after 必须是对象")) }
            if a["link"]?.bool ?? false {
                guard let with = a["with"]?.string, with != target["exId"]?.string,
                      let r = routine, exOf(r).contains(where: { $0["id"]?.string == with }) else {
                    throw bad(GymLocalization.string("after.with 必须是该训练中另一个动作"))
                }
            }
        case "add-routine":
            guard let a = after.object, let name = str(a["name"]), !name.isEmpty else { throw bad(GymLocalization.string("after.name 必填")) }
            guard let ex = a["ex"]?.array, !ex.isEmpty, ex.count <= 20 else { throw bad(GymLocalization.string("after.ex 必须是非空动作列表")) }
            for e in ex {
                guard let o = e.object, let eid = str(o["id"]), !eid.isEmpty else { throw bad(GymLocalization.string("after.ex 含无效动作")) }
                if let v = o["sets"], !intIn(v, 1, 10) { throw bad(GymLocalization.string("after.ex.sets 超出 1-10")) }
                if let v = o["reps"], !intIn(v, 1, 100) { throw bad(GymLocalization.string("after.ex.reps 超出 1-100")) }
                if let v = o["sec"], !intIn(v, 5, 3600) { throw bad(GymLocalization.string("after.ex.sec 超出 5-3600")) }
            }
            if let v = a["prog"]?.string, !kPolicies.contains(v) { throw bad(GymLocalization.string("after.prog 不受支持")) }
        case "week":
            guard let d = target["weekday"]?.number, d.rounded() == d, Int(d) >= 0, Int(d) <= 6 else {
                throw bad(GymLocalization.string("target.weekday 必须是 0-6"))
            }
            switch after {
            case .null, .string("rest"): break
            case .string(let rid):
                guard routines.contains(where: { $0["id"]?.string == rid }) else { throw bad(GymLocalization.string("after 必须是已有训练 ID")) }
            default: throw bad(GymLocalization.string("after 必须是训练 ID、rest 或 null"))
            }
        default: throw bad(GymLocalization.string("类型不受支持"))
        }
    }
}

// MARK: - state access helpers

private func routinesOf(_ state: CPObj) -> [CPObj] {
    (state["routines"]?.array ?? []).compactMap(\.object)
}
private func exOf(_ routine: CPObj) -> [CPObj] {
    (routine["ex"]?.array ?? []).compactMap(\.object)
}

// Stable 32-bit FNV-1a hash. Keeps generated ids / superset tags pure and deterministic.
private func fnv(_ s: String) -> String {
    var h: UInt32 = 0x811c9dc5
    for b in s.utf8 { h = (h ^ UInt32(b)) &* 0x01000193 }
    return String(format: "%08x", h)
}

// A proposal identity for the idempotence ledger: its id, or a hash of its canonical content.
private func proposalKey(_ proposal: CPObj) -> String {
    if let id = proposal["id"]?.string, !id.isEmpty { return "id:" + id }
    var parts: [String] = []
    for c in (proposal["changes"]?.array ?? []) {
        guard let o = c.object else { continue }
        parts.append([o["id"]?.string, o["type"]?.string, o["target"]?.object?["routineId"]?.string].compactMap { $0 }.joined(separator: ":"))
    }
    return "h:" + fnv(parts.joined(separator: "|"))
}

// The snapshot stored on the state before an apply, for Undo (lib/coach.js pushSnapshot).
private func snapshot(_ prior: CPObj, proposalId: String?, now: Date) -> JSONValue {
    .object([
        "at": .number(now.timeIntervalSince1970 * 1000),
        "proposalId": proposalId.map(JSONValue.string) ?? .null,
        "routines": prior["routines"] ?? .array([]),
        "week": prior["week"] ?? .object([:]),
    ])
}

// MARK: - staleness (mirror of markStale / currentValue in lib/coach.js)

private func currentValue(_ c: CPObj, type: String, state: CPObj) -> JSONValue? {
    let rid = c["target"]?.object?["routineId"]?.string
    let eid = c["target"]?.object?["exId"]?.string
    let r = routinesOf(state).first { $0["id"]?.string == rid }
    let e = eid.flatMap { id in exOf(r ?? [:]).first { $0["id"]?.string == id } }
    switch type {
    case "sets": return e?["sets"]
    case "reps": return e?["reps"]
    case "repsMin": return e?["repsMin"]
    case "repsMax": return e?["repsMax"]
    case "sec": return e?["sec"]
    case "inc": return e?["inc"]
    case "exercise-prog": return e?["prog"]
    case "routine-prog": return r?["prog"]
    case "rename-routine": return r?["name"]
    case "week":
        guard let d = c["target"]?.object?["weekday"] else { return nil }
        let key = weekdayKey(d)
        return state["week"]?.object?[key] ?? .array([])
    default: return nil  // structural changes have no single scalar to compare
    }
}

private func weekdayKey(_ v: JSONValue?) -> String {
    guard let n = v?.number else { return "" }
    return String(Int(n))
}

// Join a weekday value (a routine-id list or a legacy bare string) for the stale check.
private func weekJoin(_ v: JSONValue?) -> String {
    guard let v else { return "" }
    if let s = v.string { return s }
    if let a = v.array { return a.compactMap(\.string).joined(separator: "+") }
    return ""
}

private func staleStatus(_ c: CPObj, type: String, target: CPObj, state: CPObj) -> String {
    // An already-marked status wins; otherwise compare `before` with the live plan.
    if c["status"]?.string == "stale" { return "stale" }
    guard let before = c["before"] else { return c["status"]?.string ?? "proposed" }
    if before == .null { return c["status"]?.string ?? "proposed" }
    let cur = currentValue(c, type: type, state: state)
    if cur == nil { return c["status"]?.string ?? "proposed" }
    if cur == .null { return c["status"]?.string ?? "proposed" }
    if type == "week" {
        return weekJoin(cur) == weekJoin(before) ? (c["status"]?.string ?? "proposed") : "stale"
    }
    // Scalar equality mirrors the JS reference/value check, including numbers and strings.
    return cur == before ? (c["status"]?.string ?? "proposed") : "stale"
}

// MARK: - applying one change (mirror of CHANGE_APPLY in lib/coach.js)

private func applyChange(_ c: Change, to state: CPObj) throws -> CPObj {
    switch c.type {
    case "add-exercise", "remove-exercise", "swap-exercise", "reorder", "superset",
         "add-routine", "remove-routine":
        return try applyStructural(c, to: state)
    default:
        return try applyScalar(c, to: state)
    }
}

// Scalar changes write exactly one field path. `need(target)` throws on a missing target,
// which discards the whole draft rather than leaving a half-applied set.
private func applyScalar(_ c: Change, to state: CPObj) throws -> CPObj {
    var out = state
    switch c.type {
    case "week":
        let key = weekdayKey(c.target["weekday"])
        var week = out["week"]?.object ?? [:]
        switch c.after {
        case .null, .string("rest"): week.removeValue(forKey: key)
        case .string(let rid): week[key] = .array([.string(rid)])
        default: throw GymError.invalidInput(GymLocalization.string("week.after 格式无效"))
        }
        out["week"] = .object(week)
    case "add-routine":
        throw GymError.invalidInput(GymLocalization.string("add-routine 必须走结构路径"))
    default:
        guard let rid = c.target["routineId"]?.string else { throw GymError.invalidInput(GymLocalization.string("缺少 routineId")) }
        var routines = routinesOf(out)
        guard let ri = routines.firstIndex(where: { $0["id"]?.string == rid }) else {
            throw GymError.invalidInput(GymLocalization.string("missing target: routine"))
        }
        if c.type == "routine-prog" || c.type == "rename-routine" {
            let field = c.type == "routine-prog" ? "prog" : "name"
            routines[ri][field] = c.after
        } else {
            guard let eid = c.target["exId"]?.string else { throw GymError.invalidInput(GymLocalization.string("缺少 exId")) }
            var ex = exOf(routines[ri])
            guard let ei = ex.firstIndex(where: { $0["id"]?.string == eid }) else {
                throw GymError.invalidInput(GymLocalization.string("missing target: exercise"))
            }
            switch c.type {
            case "cardio":
                guard let a = c.after.object else { throw GymError.invalidInput(GymLocalization.string("cardio.after 无效")) }
                if let v = a["min"] { ex[ei]["min"] = v }
                if let v = a["speed"] { ex[ei]["speed"] = v }
            case "sets": ex[ei]["sets"] = c.after
            case "reps": ex[ei]["reps"] = c.after
            case "repsMin": ex[ei]["repsMin"] = c.after
            case "repsMax": ex[ei]["repsMax"] = c.after
            case "sec": ex[ei]["sec"] = c.after
            case "inc": ex[ei]["inc"] = c.after
            case "exercise-prog": ex[ei]["prog"] = c.after
            default: throw GymError.invalidInput(GymLocalization.string("未知字段路径"))
            }
            routines[ri]["ex"] = .array(ex.map { .object($0) })
        }
        out["routines"] = .array(routines.map { .object($0) })
    }
    return out
}

// Drop superset ids with no adjacent partner (lib/history.js cleanupSg).
private func cleanupSg(_ ex: inout [CPObj]) {
    for i in ex.indices {
        guard let sg = ex[i]["sg"]?.string, !sg.isEmpty else { continue }
        let prev = i > 0 ? ex[i - 1]["sg"]?.string : nil
        let next = i + 1 < ex.count ? ex[i + 1]["sg"]?.string : nil
        if prev != sg && next != sg { ex[i].removeValue(forKey: "sg") }
    }
}

private func writeRoutines(_ routines: [CPObj], into state: inout CPObj) {
    state["routines"] = .array(routines.map { .object($0) })
}

// Add-exercise defaults from CHANGE_APPLY: sets 3, mode reps, cardio gets min/speed, time gets sec.
private func makeExercise(_ a: CPObj) -> CPObj {
    var e = CPObj()
    e["id"] = a["id"] ?? .null
    e["sets"] = a["sets"] ?? .number(3)
    let mode = a["mode"]?.string ?? "reps"
    e["mode"] = .string(mode)
    if mode == "cardio" {
        e["min"] = a["min"] ?? .number(20)
        e["speed"] = a["speed"] ?? .number(8)
    } else if mode == "time" { e["sec"] = a["sec"] ?? .number(45) }
    else { e["reps"] = a["reps"] ?? .number(10) }
    if let w = a["weight"], (w.number ?? 0) > 0 { e["weight"] = w }
    if let p = a["prog"]?.string, kPolicies.contains(p) { e["prog"] = .string(p) }
    for key in ["repsMin", "repsMax", "setsMax"] {
        if let v = a[key], v.number?.rounded() == v.number { e[key] = v }
    }
    if let bw = a["bodyweight"] { e["bodyweight"] = .bool(bw.bool ?? false) }
    if a["side"]?.bool == true { e["side"] = .bool(true) }
    return e
}

private func applyStructural(_ c: Change, to state: CPObj) throws -> CPObj {
    var out = state
    var routines = routinesOf(out)
    let rid = c.target["routineId"]?.string   // add-routine has no target routine
    switch c.type {
    case "add-routine":
        guard let a = c.after.object else { throw GymError.invalidInput(GymLocalization.string("add-routine.after 无效")) }
        let newId = "r-" + fnv((a["name"]?.string ?? "") + ":" + String(routines.count))
        var r = CPObj()
        r["id"] = .string(newId)
        r["name"] = a["name"] ?? .null
        r["emoji"] = a["emoji"] ?? .string("🏋️")
        if let p = a["prog"]?.string, kPolicies.contains(p) { r["prog"] = .string(p) }
        let list = (a["ex"]?.array ?? []).compactMap(\.object)
        r["ex"] = .array(list.map { .object(makeExercise($0)) })
        routines.append(r)
        writeRoutines(routines, into: &out)
    case "remove-routine":
        guard let rid else { throw GymError.invalidInput(GymLocalization.string("缺少 routineId")) }
        routines.removeAll { $0["id"]?.string == rid }
        // deleteRoutine also clears the id from each weekday and from future dayPlan overrides;
        // those dropped values ride on the snapshot so a revert can put them back.
        var week = out["week"]?.object ?? [:]
        for (d, v) in week {
            let ids = v.array?.compactMap(\.string) ?? [v.string].compactMap { $0 }
            let next = ids.filter { $0 != rid }
            if next.isEmpty { week.removeValue(forKey: d) } else { week[d] = .array(next.map { .string($0) }) }
        }
        out["week"] = .object(week)
        var dayPlan = out["dayPlan"]?.object ?? [:]
        for (iso, v) in dayPlan where v.string == rid { dayPlan.removeValue(forKey: iso) }
        out["dayPlan"] = .object(dayPlan)
        writeRoutines(routines, into: &out)
    default:
        guard let rid, let ri = routines.firstIndex(where: { $0["id"]?.string == rid }) else {
            throw GymError.invalidInput(GymLocalization.string("missing target: routine"))
        }
        var ex = exOf(routines[ri])
        try applyExStructural(c, ex: &ex, routines: &routines, ri: ri)
        writeRoutines(routines, into: &out)
    }
    return out
}

private func applyExStructural(_ c: Change, ex: inout [CPObj], routines: inout [CPObj], ri: Int) throws {
    switch c.type {
    case "add-exercise":
        guard let a = c.after.object else { throw GymError.invalidInput(GymLocalization.string("add-exercise.after 无效")) }
        var e = makeExercise(a)
        // canonicalExId is a no-op here: ids were validated against the library slice.
        e["id"] = a["id"] ?? .null
        let position: Int
        if let p = a["position"]?.number, p.rounded() == p {
            position = min(Int(p), ex.count)
        } else { position = ex.count }
        ex.insert(e, at: position)
        cleanupSg(&ex)
    case "remove-exercise":
        guard let eid = c.target["exId"]?.string else { throw GymError.invalidInput(GymLocalization.string("缺少 exId")) }
        ex.removeAll { $0["id"]?.string == eid }
        cleanupSg(&ex)
    case "swap-exercise":
        guard let eid = c.target["exId"]?.string,
              let i = ex.firstIndex(where: { $0["id"]?.string == eid }) else {
            throw GymError.invalidInput(GymLocalization.string("missing exercise"))
        }
        guard let a = c.after.object else { throw GymError.invalidInput(GymLocalization.string("swap-exercise.after 无效")) }
        // Keep the old prescription, drop the two movement flags (bodyweight / side) so a
        // per-side flag cannot bleed onto a new exercise, per CHANGE_APPLY.
        var keep = ex[i]
        keep.removeValue(forKey: "bodyweight")
        keep.removeValue(forKey: "side")
        keep["id"] = a["id"] ?? .null
        if let v = a["sets"], (v.number ?? 0) > 0 { keep["sets"] = v }
        if let v = a["reps"], (v.number ?? 0) > 0 { keep["reps"] = v }
        if let v = a["weight"], (v.number ?? 0) > 0 { keep["weight"] = v }
        ex[i] = keep
    case "reorder":
        guard let order = c.after.array?.compactMap(\.string) else { throw GymError.invalidInput(GymLocalization.string("reorder.after 无效")) }
        let byId = Dictionary(ex.compactMap { e in e["id"]?.string.map { ($0, e) } }, uniquingKeysWith: { a, _ in a })
        let next = order.compactMap { byId[$0] }
        guard next.count == ex.count, Set(order).count == ex.count else {
            throw GymError.invalidInput(GymLocalization.string("incomplete reorder"))
        }
        ex = next
        cleanupSg(&ex)
    case "superset":
        guard let a = c.after.object else { throw GymError.invalidInput(GymLocalization.string("superset.after 无效")) }
        guard let eid = c.target["exId"]?.string,
              let i = ex.firstIndex(where: { $0["id"]?.string == eid }) else {
            throw GymError.invalidInput(GymLocalization.string("missing exercise"))
        }
        if a["link"]?.bool != true {
            ex[i].removeValue(forKey: "sg")
            cleanupSg(&ex)
            break
        }
        guard let with = a["with"]?.string, with != eid,
              let j = ex.firstIndex(where: { $0["id"]?.string == with }) else {
            throw GymError.invalidInput(GymLocalization.string("superset with itself / missing partner"))
        }
        // Supersets are a property of adjacency; move the partner next to the anchor first.
        let partner = ex.remove(at: j)
        let at = ex.firstIndex { $0["id"]?.string == eid }!
        ex.insert(partner, at: at + 1)
        let tag = "sg-" + fnv(eid + ":" + with + ":" + String(ex.count)).prefix(6)
        ex[at]["sg"] = .string(String(tag))
        ex[at + 1]["sg"] = .string(String(tag))
    default: throw GymError.invalidInput(GymLocalization.string("未知结构类型"))
    }
    routines[ri]["ex"] = .array(ex.map { .object($0) })
}
