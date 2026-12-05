// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
public enum PlateInventory {
    public struct Resolved:Sendable {public let plates:[LoadCalculators.Plate];public let isCustom:Bool}
    public static func resolve(_ raw:JSONValue?,unit:String)throws->Resolved {
        guard ["kg","lb"].contains(unit) else{throw GymError.invalidInput(GymLocalization.string("未知库存单位"))}
        let object:[String:JSONValue]
        if let raw,raw != .null {guard let value=raw.object else{throw GymError.invalidInput(GymLocalization.string("库存格式不受支持，未计算"))};object=value}else{object=[:]}
        let keys=object.keys.filter{if let n=Double($0),n.isFinite,n>0{return true};return false}
        if keys.isEmpty {
            let sizes:[Double]=unit=="kg" ? [25,20,15,10,5,2.5,1.25]:[45,35,25,10,5,2.5]
            return Resolved(plates:sizes.map{.init(weight:$0,pairs:6)},isCustom:false)
        }
        let plates=try keys.map {key->LoadCalculators.Plate in
            guard let size=Double(key),size<=1000,let count=object[key]?.number,count.isFinite,count>=0,count<=1000,count.rounded()==count else{throw GymError.invalidInput(GymLocalization.string("库存含非法规格/对数，保留原值且不计算"))}
            return .init(weight:size,pairs:Int(count))
        }.filter{$0.pairs>0}.sorted{$0.weight>$1.weight}
        return Resolved(plates:plates,isCustom:true)
    }
}
