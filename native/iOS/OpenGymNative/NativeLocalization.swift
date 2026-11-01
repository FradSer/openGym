// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import OpenGymCore

enum NativeLocalization {
    static func locale(_ language:String?)->Locale {
        Locale(identifier:language=="zh" ? "zh-Hans":language=="zh-TW" ? "zh-Hant":language ?? "en")
    }
    static let exerciseNames:[String:[String:String]] = {
        guard let url=Bundle.main.url(forResource:"ExerciseNames",withExtension:"json"),
              let data=try? Data(contentsOf:url),data.count<=12*1024*1024,
              let values=try? JSONDecoder().decode([String:[String:String]].self,from:data) else{return [:]}
        return values
    }()
    static func exerciseName(_ id:String,language:String?)->String? {
        let key=language ?? "en"
        return exerciseNames[key]?[id] ?? exerciseNames[key.replacingOccurrences(of:"-",with:"")]?[id]
    }
}
