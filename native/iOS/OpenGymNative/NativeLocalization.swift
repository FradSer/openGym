// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import SwiftUI
import OpenGymCore

/// An error raised by the app's own render layer. The protocol is declared here so this file
/// never names a type from the SwiftUI render kit, which the command-line model checks
/// (scripts/verify-native-models.sh) compile without it.
protocol NativeRenderFailure: LocalizedError {}

enum NativeLocalization {
    static let supportedLanguages = ["en", "zh"]

    static func language(_ value: String?) -> String {
        let value = value ?? Locale.preferredLanguages.first ?? "en"
        return value.lowercased().hasPrefix("zh") ? "zh" : "en"
    }

    static func configure(language value: String?) {
        let locale = Locale(identifier: language(value) == "zh" ? "zh-Hans" : "en")
        GymLocalization.configure(bundle: bundle(locale), locale: locale)
    }

    static var currentLocale: Locale { GymLocalization.locale }

    static func locale(_ language:String?)->Locale {
        guard let language else { return currentLocale }
        return Locale(identifier: self.language(language) == "zh" ? "zh-Hans" : "en")
    }

    private static func bundle(_ locale: Locale) -> Bundle {
        let identifier = locale.identifier.hasPrefix("zh") ? "zh-Hans" : "en"
        guard let path = Bundle.main.path(forResource: identifier, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return .main }
        return bundle
    }

    static func string(_ value: String.LocalizationValue, language: String? = nil) -> String {
        guard let language else { return GymLocalization.string(value) }
        let locale = locale(language)
        return String(localized: value, bundle: bundle(locale), locale: locale)
    }

    /// Only use for known presentation keys, never for user or server content.
    static func lookup(_ key: String, language: String? = nil) -> String {
        bundle(locale(language)).localizedString(forKey: key, value: key, table: nil)
    }

    static func error(_ error: Error, language: String? = nil) -> String {
        if let error = error as? GymError {
            switch error {
            case .invalidInput(let reason):
                return string("输入无效：\(lookup(reason, language: language))", language: language)
            case .invalidBackup(let reason):
                return string("备份无效：\(lookup(reason, language: language))", language: language)
            default: return error.errorDescription.map { lookup($0, language: language) } ?? string("操作未完成", language: language)
            }
        }
        if let error = error as? OpenGymServiceError {
            return error.errorDescription ?? string("操作未完成", language: language)
        }
        if error is CSVTransferError || error is DeviceLinkRouteError || error is PasskeyContractError || error is ServerSyncError || error is NativeRenderFailure {
            return (error as? LocalizedError)?.errorDescription ?? string("操作未完成", language: language)
        }
        let value = error as NSError
        if value.domain == NSURLErrorDomain {
            switch value.code {
            case NSURLErrorCancelled: return string("请求已取消。", language: language)
            case NSURLErrorTimedOut: return string("连接超时，请稍后重试。", language: language)
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
                return string("网络不可用，请检查连接后重试。", language: language)
            default: return string("连接失败，请检查服务器地址和网络。（错误代码：\(String(value.code))）", language: language)
            }
        }
        if value.domain == NSCocoaErrorDomain {
            return string("无法读取或保存文件，请检查文件格式、权限和可用空间。（错误代码：\(String(value.code))）", language: language)
        }
        return string("操作未完成，请重试。（错误代码：\(String(value.code))）", language: language)
    }
    private static let taxonomyTerms: Set<String> = [
        "abdominals",
        "abductors",
        "abs",
        "adductors",
        "ankle stabilizers",
        "ankles",
        "assisted",
        "back",
        "band",
        "barbell",
        "biceps",
        "body weight",
        "bosu ball",
        "brachialis",
        "cable",
        "calisthenics",
        "calves",
        "cardio",
        "cardiovascular system",
        "chest",
        "combat",
        "core",
        "deltoids",
        "delts",
        "dumbbell",
        "elliptical machine",
        "ez barbell",
        "feet",
        "forearms",
        "full body",
        "glutes",
        "grip muscles",
        "groin",
        "hammer",
        "hamstrings",
        "hands",
        "hip flexors",
        "inner thighs",
        "isometric",
        "kettlebell",
        "landmine",
        "latissimus dorsi",
        "lats",
        "levator scapulae",
        "leverage machine",
        "lower abs",
        "lower arms",
        "lower back",
        "lower legs",
        "macebell",
        "massage ball",
        "medicine ball",
        "mobility",
        "neck",
        "obliques",
        "olympic",
        "olympic barbell",
        "pectorals",
        "pilates",
        "plyometrics",
        "quadriceps",
        "quads",
        "rear deltoids",
        "rehab",
        "resistance band",
        "rhomboids",
        "roller",
        "rope",
        "rotator cuff",
        "sandbag",
        "serratus anterior",
        "shins",
        "shoulders",
        "skierg machine",
        "sled machine",
        "smith machine",
        "soleus",
        "spine",
        "stability ball",
        "stationary bike",
        "stepmill machine",
        "sternocleidomastoid",
        "strength",
        "stretching",
        "suspension trainer",
        "tire",
        "trap bar",
        "trapezius",
        "traps",
        "triceps",
        "upper arms",
        "upper back",
        "upper body ergometer",
        "upper chest",
        "upper legs",
        "waist",
        "weight plate",
        "weighted",
        "wheel roller",
        "wrist extensors",
        "wrist flexors",
        "wrists",
        "yoga",
    ]

    static func taxonomy(_ value: String, language: String? = nil) -> String {
        let term = value.lowercased().replacingOccurrences(of: "_", with: " ")
        guard taxonomyTerms.contains(term) else { return value }
        return lookup("taxonomy." + term.replacingOccurrences(of: " ", with: "_"), language: language)
    }

    static let exerciseInstructions: [String: [String: [String]]] = {
        guard let url = Bundle.main.url(forResource: "ExerciseInstructions", withExtension: "json"),
              let data = try? Data(contentsOf: url), data.count <= 4 * 1024 * 1024,
              let values = try? JSONDecoder().decode([String: [String: [String]]].self, from: data) else { return [:] }
        return values
    }()

    static let exerciseNames:[String:[String:String]] = {
        guard let url=Bundle.main.url(forResource:"ExerciseNames",withExtension:"json"),
              let data=try? Data(contentsOf:url),data.count<=12*1024*1024,
              let values=try? JSONDecoder().decode([String:[String:String]].self,from:data) else{return [:]}
        return values
    }()
    static func exerciseName(_ id:String,language:String?)->String? {
        let key = self.language(language ?? currentLocale.identifier)
        return exerciseNames[key]?[id]
    }
}

/// Native chrome can retain an already-resolved title across a locale change.
/// Resolve app-owned keys again without changing the content's view identity.
private struct NativeLocalizedNavigationTitle: ViewModifier {
    @Environment(\.locale) private var locale
    let key: String
    func body(content: Content) -> some View {
        content.navigationTitle(NativeLocalization.lookup(key, language: locale.identifier))
    }
}

private struct NativeLocalizedSearch: ViewModifier {
    @Environment(\.locale) private var locale
    let text: Binding<String>
    let placement: SearchFieldPlacement
    let prompt: String
    func body(content: Content) -> some View {
        content.searchable(text: text, placement: placement,
                          prompt: Text(NativeLocalization.lookup(prompt, language: locale.identifier)))
    }
}

extension View {
    /// Pass a known presentation key; user-authored navigation titles stay verbatim.
    func nativeNavigationTitle(_ key: String) -> some View {
        modifier(NativeLocalizedNavigationTitle(key: key))
    }

    func nativeSearchable(text: Binding<String>, placement: SearchFieldPlacement = .automatic,
                          prompt: String) -> some View {
        modifier(NativeLocalizedSearch(text: text, placement: placement, prompt: prompt))
    }
}
