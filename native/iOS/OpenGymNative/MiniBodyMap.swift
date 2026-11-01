// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import OpenGymCore

/// Original geometric illustration, not copied exercise media. Presence, not fatigue/load intensity.
struct MiniBodyMap:View {
    let muscles:Set<String>
    var compact=true
    private struct Region:Identifiable {let id:String;let x:CGFloat;let y:CGFloat;let w:CGFloat;let h:CGFloat;let back:Bool}
    private let regions:[Region]=[
        .init(id:"trapezius",x:0.5,y:0.23,w:0.28,h:0.07,back:true),
        .init(id:"deltoids",x:0.28,y:0.29,w:0.14,h:0.10,back:false),
        .init(id:"chest",x:0.5,y:0.33,w:0.34,h:0.10,back:false),
        .init(id:"upper-back",x:0.5,y:0.35,w:0.30,h:0.13,back:true),
        .init(id:"serratus",x:0.68,y:0.40,w:0.10,h:0.09,back:false),
        .init(id:"biceps",x:0.23,y:0.42,w:0.12,h:0.13,back:false),
        .init(id:"triceps",x:0.23,y:0.42,w:0.12,h:0.13,back:true),
        .init(id:"forearm",x:0.16,y:0.55,w:0.10,h:0.12,back:false),
        .init(id:"abs",x:0.5,y:0.47,w:0.2,h:0.16,back:false),
        .init(id:"obliques",x:0.32,y:0.48,w:0.1,h:0.12,back:false),
        .init(id:"lower-back",x:0.5,y:0.49,w:0.26,h:0.12,back:true),
        .init(id:"gluteal",x:0.5,y:0.60,w:0.34,h:0.1,back:true),
        .init(id:"quadriceps",x:0.37,y:0.71,w:0.17,h:0.17,back:false),
        .init(id:"hamstring",x:0.37,y:0.72,w:0.17,h:0.16,back:true),
        .init(id:"adductors",x:0.45,y:0.68,w:0.09,h:0.12,back:false),
        .init(id:"hip-flexors",x:0.5,y:0.58,w:0.28,h:0.05,back:false),
        .init(id:"calves",x:0.37,y:0.87,w:0.13,h:0.13,back:true),
        .init(id:"tibialis",x:0.37,y:0.87,w:0.12,h:0.13,back:false)
    ]
    var body:some View {
        HStack(spacing:compact ? 2 : 16) {
            diagram(back:false)
            diagram(back:true)
        }.frame(width:compact ? 54 : 220,height:compact ? 54 : 210)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("动作涉及肌群："+muscles.sorted().joined(separator:"、"))
    }
    private func diagram(back:Bool)->some View {
        GeometryReader {geometry in
            ZStack {
                MiniBodySilhouette().fill(Color.secondary.opacity(0.18))
                ForEach(regions.filter{$0.back==back}) {region in
                    if muscles.contains(region.id) {
                        spot(region,in:geometry.size,x:region.x)
                        if region.x != 0.5 {spot(region,in:geometry.size,x:1-region.x)}
                    }
                }
            }
        }
    }
    private func spot(_ region:Region,in size:CGSize,x:CGFloat)->some View {
        Capsule().fill(Color.accentColor.opacity(0.85)).frame(width:size.width*region.w,height:size.height*region.h).position(x:size.width*x,y:size.height*region.y)
    }
}
private struct MiniBodySilhouette:Shape {
    func path(in r:CGRect)->Path {
        var p=Path()
        func box(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat)->CGRect{CGRect(x:r.minX+r.width*x,y:r.minY+r.height*y,width:r.width*w,height:r.height*h)}
        p.addEllipse(in:box(0.40,0.02,0.20,0.15))
        p.addRoundedRect(in:box(0.44,0.16,0.12,0.08),cornerSize:CGSize(width:4,height:4))
        p.addRoundedRect(in:box(0.29,0.23,0.42,0.38),cornerSize:CGSize(width:12,height:12))
        for x:CGFloat in [0.17,0.71]{p.addRoundedRect(in:box(x,0.27,0.12,0.25),cornerSize:CGSize(width:8,height:8))}
        for x:CGFloat in [0.10,0.78]{p.addRoundedRect(in:box(x,0.48,0.12,0.18),cornerSize:CGSize(width:8,height:8))}
        for x:CGFloat in [0.29,0.52]{p.addRoundedRect(in:box(x,0.58,0.19,0.23),cornerSize:CGSize(width:8,height:8))}
        for x:CGFloat in [0.31,0.54]{p.addRoundedRect(in:box(x,0.78,0.15,0.20),cornerSize:CGSize(width:8,height:8))}
        return p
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
        if !muscles.isEmpty {MiniBodyMap(muscles:muscles).accessibilityHidden(true).allowsHitTesting(false)}
    }
}
