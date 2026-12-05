// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import OpenGymCore

/// Upstream MuscleMap artwork. Highlights indicate involvement, not fatigue or load.
struct MiniBodyMap:View {
    let muscles:Set<String>
    var compact=true
    var bodyStyle = "male"
    var body:some View {
        HStack(spacing:compact ? 2 : 6) {
            BodyMapDiagram(bodyStyle:bodyStyle,back:false,muscles:muscles,compact:compact)
            BodyMapDiagram(bodyStyle:bodyStyle,back:true,muscles:muscles,compact:compact)
        }.frame(width:compact ? 54 : 220,height:compact ? 54 : 210)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(Text("动作涉及肌群：\(muscles.sorted().map { NativeLocalization.taxonomy($0) }.formatted(.list(type: .and).locale(NativeLocalization.currentLocale)))"))
        .accessibilityIdentifier("bodymap.summary")
    }
}

/// Decorative routine thumbnail; row remains the sole navigation/selection control.
struct MiniRoutineBodyMap:View {
    let routines:[[String:JSONValue]]
    let backup:OpenGymBackup?
    private var muscles:Set<String> {
        let metadata=Dictionary(ExerciseCatalogue.exercises(backup:backup).compactMap{item in item["id"]?.string.map{($0,item)}},uniquingKeysWith:{first,_ in first})
        let ids=routines.flatMap{$0["ex"]?.array ?? []}.compactMap{$0.object?["id"]?.string ?? $0.string}
        return Set(ids.flatMap{NativeMusclesView.muscleIDs(metadata[$0] ?? [:])})
    }
    var body:some View {
        if !muscles.isEmpty {MiniBodyMap(muscles:muscles,bodyStyle:backup?.raw["body"]?.string ?? "male").accessibilityHidden(true).allowsHitTesting(false)}
    }
}
