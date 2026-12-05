import Foundation

public enum LoadCalculators {
    public static let formulas = ["epley","brzycki","lombardi","oconner","mayhew","wathan","lander","weighted"]
    /// Port of onerm.js single-set estimate (not a tested max or exercise-aware PR).
    public static func oneRM(weight: Double, reps: Double, formula: String = "epley", rir: Double? = nil) -> Double? {
        guard weight.isFinite, reps.isFinite, weight > 0, reps >= 1 else { return nil }
        if reps == 1 && (rir == nil || rir == 0) { return (weight * 10).rounded() / 10 }
        func value(_ f: String, _ r: Double) -> Double {
            switch f {
            case "brzycki": return weight * 36 / (37-r)
            case "lombardi": return weight * pow(r, 0.1)
            case "oconner": return weight * (1+r/40)
            case "mayhew": return weight * 100 / (52.2+41.9*exp(-0.055*r))
            case "wathan": return weight * 100 / (48.8+53.8*exp(-0.075*r))
            case "lander": return weight * 100 / (101.3-2.67123*r)
            default: return weight*(1+r/30)
            }
        }
        let result: Double
        if formula == "weighted" {
            let r = reps + ((rir?.isFinite == true && rir! >= 0) ? rir! : 0)
            guard r <= 15 else { return nil }
            let parameters: [(String,Double,Double,Double,Double)] = [
                ("epley",0.95,6,0.4,0.12),("brzycki",1.10,8,0.3,0.18),("lombardi",0.85,5,0.4,0.10),
                ("oconner",0.90,6,0.4,0.12),("mayhew",0.95,8,0.5,0.10),("wathan",0.90,7,0.4,0.12),("lander",0.85,7,0.35,0.15)]
            var total=0.0, sum=0.0
            for (f,a,limit,floor,decay) in parameters {
                let w = a * (r <= limit ? 1 : max(floor,1-(r-limit)*decay)); total += value(f,r)*w; sum += w
            }
            let percentages=[100.0,95.5,92.2,89.2,86.3,83.7,81.1,78.6,76.2,73.9,71.7,69.5,67.5,65.5,63.6]
            let w = r <= 10 ? 1 : max(0.4,1-(r-10)*0.15)
            total += weight*100/percentages[min(14,max(0,Int(r.rounded())-1))]*w; sum += w
            result=total/sum
        } else {
            guard reps <= 12 else { return nil }; result = reps == 1 ? weight : value(formula,reps.rounded())
        }
        return result.isFinite && result > 0 ? (result*10).rounded()/10 : nil
    }
    public struct Plate: Equatable, Sendable { public var weight:Double; public var pairs:Int; public init(weight:Double,pairs:Int){self.weight=weight;self.pairs=pairs} }
    /// Conservative heaviest-first pair allocation. Reports leftover instead of claiming exact fit.
    public static func plates(target:Double,bar:Double,inventory:[Plate]) throws -> (plates:[Plate], remainder:Double) {
        guard target.isFinite,bar.isFinite,target>=bar,bar>=0,target<=100_000 else {throw GymError.invalidInput(GymLocalization.string("目标重量不得低于杆重"))}
        var remaining=(target-bar)/2;var result:[Plate]=[]
        for plate in inventory.sorted(by:{$0.weight>$1.weight}) where plate.weight.isFinite && plate.weight>0 && plate.pairs>0 {
            let count=Int(min(Double(min(1000,plate.pairs)),max(0,floor((remaining+0.000001)/plate.weight))))
            if count>0 {result.append(Plate(weight:plate.weight,pairs:count));remaining-=Double(count)*plate.weight}
        }
        return (result,max(0,remaining*2))
    }
}
