import Foundation

/// Pure port of frontend/src/lib/day-pick.ts: what a date was given by hand (the day sheet's
/// per-date override), one routine or several.
///
///   S.dayPlan[iso]:    string     a routine id (or a pinned queue session), or 'rest'. Every app
///                                 version reads this, so its shape never changes: with several
///                                 routines picked it holds the first one.
///   S.dayPlanIds[iso]: string[]   optional, 1.4.7 on: the whole pick, written only when it holds
///                                 two or more routines. Its first id is always dayPlan[iso].
///
/// The list counts only while its first id is still the date's dayPlan value. An older app knows
/// nothing of the list and rewrites dayPlan[iso] alone (or clears it): the first id no longer
/// matches, so the list is stale and ignored, and the next write here drops it.
public enum DayPlan {
    public typealias Doc = [String: JSONValue]

    /// The date's combined list when it still holds (its first id is dayPlan[iso]), else nil.
    public static func pickList(_ state: Doc, _ iso: String) -> [String]? {
        guard let override = state["dayPlan"]?.object?[iso]?.string, !override.isEmpty, override != "rest" else { return nil }
        guard let raw = state["dayPlanIds"]?.object?[iso]?.array, raw.first?.string == override else { return nil }
        var seen = Set<String>()
        let ids = raw.compactMap(\.string).filter { !$0.isEmpty && $0 != "rest" && seen.insert($0).inserted }
        return ids.count > 1 ? ids : nil
    }

    /// The routine ids picked by hand for a date, in pick order: the combined list when it holds,
    /// else the one dayPlan id. `[]` for no override and for 'rest'.
    public static func pick(_ state: Doc, _ iso: String) -> [String] {
        if let list = pickList(state, iso) { return list }
        guard let override = state["dayPlan"]?.object?[iso]?.string, !override.isEmpty, override != "rest" else { return [] }
        return [override]
    }

    /// Every dated pick in the plan, rest days and empty dates left out, in date order.
    public static func picks(_ state: Doc) -> [(iso: String, ids: [String])] {
        (state["dayPlan"]?.object ?? [:]).keys.sorted().compactMap { iso in
            let ids = pick(state, iso)
            return ids.isEmpty ? nil : (iso, ids)
        }
    }

    /// Drops every list that no longer holds. Mutates `state`.
    public static func tidy(_ state: inout Doc) {
        guard var lists = state["dayPlanIds"]?.object else { state.removeValue(forKey: "dayPlanIds"); return }
        for iso in lists.keys where pickList(state, iso) == nil { lists.removeValue(forKey: iso) }
        if lists.isEmpty { state.removeValue(forKey: "dayPlanIds") } else { state["dayPlanIds"] = .object(lists) }
    }

    /// Writes a date's pick: a list of routine ids (the first goes in dayPlan, the whole list in
    /// dayPlanIds when there are two or more), or an empty list to go back to the weekly plan
    /// (both cleared). Stale lists are dropped on the way. Mutates `state`.
    public static func set(_ state: inout Doc, iso: String, pick ids: [String]) {
        var seen = Set<String>()
        let ids = ids.filter { !$0.isEmpty && $0 != "rest" && seen.insert($0).inserted }
        var plan = state["dayPlan"]?.object ?? [:]
        if ids.isEmpty { plan.removeValue(forKey: iso) } else { plan[iso] = .string(ids[0]) }
        state["dayPlan"] = .object(plan)
        if ids.count > 1 {
            var lists = state["dayPlanIds"]?.object ?? [:]
            lists[iso] = .array(ids.map(JSONValue.string))
            state["dayPlanIds"] = .object(lists)
        } else if var lists = state["dayPlanIds"]?.object {
            lists.removeValue(forKey: iso)
            state["dayPlanIds"] = .object(lists)
        }
        tidy(&state)
    }
}
