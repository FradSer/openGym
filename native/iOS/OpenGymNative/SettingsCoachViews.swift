// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import Observation
import Foundation
import Combine
import UniformTypeIdentifiers
import OpenGymCore
#if canImport(UserNotifications)
import UserNotifications
#endif
#if canImport(HealthKit)
import HealthKit
#endif
#if canImport(WatchConnectivity)
import WatchConnectivity
#endif
#if canImport(CoreLocation)
import CoreLocation
#endif

private struct NativePreference: Identifiable {
    let key: String
    let title: String
    let kind: Kind
    var id: String { key }
    enum Kind { case toggle(Bool), choice([String], String), seconds(Int), text(String) }
}
private struct NativeSettingsPage: Identifiable {
    let id: String
    let title: String
    let icon: String
    let rows: [NativePreference]
}
private let settingsPages: [NativeSettingsPage] = [
    .init(id:"workout",title:"训练",icon:"figure.strengthtraining.traditional",rows:[
        .init(key:"restSec",title:"组间休息（秒）",kind:.seconds(90)),.init(key:"restPauseSec",title:"Rest-pause 休息（秒）",kind:.seconds(15)),.init(key:"warmupRestSec",title:"热身组休息（秒）",kind:.seconds(30)),
        .init(key:"effort",title:"努力程度",kind:.choice(["none","rir","rpe"],"none")),.init(key:"logRef",title:"动作参考记录",kind:.choice(["last","best"],"last")),.init(key:"workoutView",title:"训练布局",kind:.choice(["cards","list","compact"],"cards")),.init(key:"collapseCompleted",title:"折叠已完成动作",kind:.toggle(false)),.init(key:"skipCompleted",title:"跳过已完成动作",kind:.toggle(false)),.init(key:"weighIn",title:"训练前称重",kind:.toggle(true)),.init(key:"keepAwake",title:"保持亮屏",kind:.toggle(true)),.init(key:"gifSize",title:"动作动画",kind:.choice(["full","small","hidden"],"full"))]),
    .init(id:"advanced",title:"训练微调",icon:"slider.horizontal.3",rows:[
        .init(key:"startFrom",title:"计划训练起点",kind:.choice(["plan","last"],"plan")),.init(key:"lastFrom",title:"上次记录范围",kind:.choice(["routine","any"],"routine")),.init(key:"timedSetOvertime",title:"达到目标后继续计时",kind:.toggle(false)),.init(key:"wc.steppers",title:"重量与次数步进按钮",kind:.toggle(false)),.init(key:"wc.setShortcuts",title:"递减组与短休组快捷键",kind:.toggle(false)),.init(key:"wc.swipeSets",title:"滑动操作",kind:.toggle(true)),.init(key:"wc.exerciseChips",title:"顶部动作导航",kind:.toggle(false)),.init(key:"wc.muscleMap",title:"顶部肌群图",kind:.toggle(false)),.init(key:"wc.pairButtons",title:"超级组按钮",kind:.toggle(false)),.init(key:"wc.exerciseButtons",title:"动作移动替换按钮",kind:.toggle(false))]),
    .init(id:"alerts",title:"计时提醒偏好",icon:"speaker.wave.2",rows:[
        .init(key:"sound",title:"声音",kind:.toggle(true)),.init(key:"restSound",title:"声音类型",kind:.choice(["chime","classic","bell","beep","whistle","soft"],"chime")),.init(key:"soundOnSilent",title:"静音时播放",kind:.toggle(false)),.init(key:"vibrate",title:"振动",kind:.toggle(true)),.init(key:"timerFlash",title:"闪烁屏幕",kind:.toggle(false))]),
    .init(id:"reminders",title:"训练提醒偏好",icon:"bell",rows:[
        .init(key:"reminder.on",title:"训练日提醒",kind:.toggle(false)),.init(key:"reminder.time",title:"提醒时间 HH:mm",kind:.text("08:00")),.init(key:"reminder.nudge",title:"错过训练后提醒",kind:.toggle(false)),.init(key:"reminder.tone",title:"提醒语气",kind:.choice(["friendly","guilt","drill"],"friendly"))]),
    .init(id:"units",title:"单位与语言",icon:"ruler",rows:[
        .init(key:"lang",title:"语言",kind:.choice(NativeLocalization.supportedLanguages,"en")),.init(key:"wdec",title:"重量小数位",kind:.seconds(1)),.init(key:"speedUnit",title:"速度单位",kind:.choice(["kmh","mph"],"kmh")),.init(key:"oneRmFormula",title:"1RM 公式偏好",kind:.choice(["epley","brzycki","lombardi","oconner","mayhew","wathan","lander","weighted"],"epley")),.init(key:"volumeWarmups",title:"容量计算包含热身",kind:.toggle(false))]),
    .init(id:"look",title:"外观与首页",icon:"paintpalette",rows:[
        .init(key:"theme",title:"主题",kind:.choice(["dark","light","system"],"dark")),.init(key:"accent",title:"强调色",kind:.choice(["lime","blue","purple","orange","pink","red","teal"],"lime")),.init(key:"body",title:"身体图偏好",kind:.choice(["male","female"],"male")),.init(key:"exFigure",title:"动作示意图偏好",kind:.choice(["male","female"],"male")),.init(key:"checkIn",title:"健身房签到卡",kind:.toggle(true)),.init(key:"showWeightCard",title:"首页体重卡",kind:.toggle(true)),.init(key:"connStatus",title:"连接状态",kind:.toggle(true))]),
    .init(id:"themes",title:"季节主题偏好",icon:"sparkles",rows:[
        .init(key:"seasonal.halloween",title:"万圣节",kind:.choice(["auto","on","off"],"auto")),.init(key:"seasonal.halloweenWorkout",title:"训练时使用",kind:.toggle(true)),.init(key:"seasonal.halloweenColors",title:"节日配色",kind:.toggle(false))])
]

/// Labels describe the user's choice; stored preference tokens stay unchanged.
private enum NativePreferenceLabels {
    static let languages = [
        "en": "English", "zh": "简体中文", "zh-TW": "繁體中文", "de": "Deutsch",
        "de-CH": "Deutsch (Schweiz)", "es": "Español", "fr": "Français", "it": "Italiano",
        "pt": "Português", "pt-BR": "Português (Brasil)", "pl": "Polski", "tr": "Türkçe",
        "ru": "Русский", "uk": "Українська", "ko": "한국어", "hi": "हिन्दी", "bn": "বাংলা",
        "th": "ไทย", "hu": "Magyar", "sv": "Svenska", "ar": "العربية"
    ]
    static let formulaNames = [
        "epley": "Epley", "brzycki": "Brzycki", "lombardi": "Lombardi", "oconner": "O’Conner",
        "mayhew": "Mayhew", "wathan": "Wathan", "lander": "Lander"
    ]
    static let choices = [
        "none": "settings.option.none", "rir": "settings.option.rir", "rpe": "settings.option.rpe",
        "last": "settings.option.last", "best": "settings.option.best",
        "cards": "settings.option.cards", "list": "settings.option.list", "compact": "settings.option.compact",
        "full": "settings.option.full", "small": "settings.option.small", "hidden": "settings.option.hidden",
        "plan": "settings.option.plan", "routine": "settings.option.routine", "any": "settings.option.any",
        "chime": "settings.option.chime", "classic": "settings.option.classic", "bell": "settings.option.bell",
        "beep": "settings.option.beep", "whistle": "settings.option.whistle", "soft": "settings.option.soft",
        "friendly": "settings.option.friendly", "guilt": "settings.option.guilt", "drill": "settings.option.drill",
        "weighted": "settings.option.weighted", "dark": "settings.option.dark", "light": "settings.option.light",
        "system": "settings.option.system", "lime": "settings.option.lime", "blue": "settings.option.blue",
        "purple": "settings.option.purple", "orange": "settings.option.orange", "pink": "settings.option.pink",
        "red": "settings.option.red", "teal": "settings.option.teal", "male": "settings.option.male",
        "female": "settings.option.female", "auto": "settings.option.auto", "on": "settings.option.on",
        "off": "settings.option.off"
    ]

    @ViewBuilder static func choice(_ value: String, for key: String) -> some View {
        if key == "lang", let language = languages[value] {
            Text(verbatim: language)
        } else if key == "oneRmFormula", let formula = formulaNames[value] {
            Text(verbatim: formula)
        } else if key == "speedUnit" {
            Text(verbatim: value == "mph" ? "mph" : "km/h")
        } else {
            Text(LocalizedStringKey(choices[value] ?? value))
        }
    }

    static func title(_ row: NativePreference) -> LocalizedStringKey {
        if row.key == "lang" { return "settings.language" }
        if row.key == "reminder.time" { return "settings.reminderTime" }
        return LocalizedStringKey(row.title)
    }
}

struct NativeSettingsView: View {
    let store: TrainingStore
    @State private var search = ""

    private func pages(_ ids: [String]) -> [NativeSettingsPage] {
        ids.compactMap { id in
            settingsPages.first { page in
                page.id == id && (search.isEmpty || NativeLocalization.lookup(page.title).localizedCaseInsensitiveContains(search) ||
                    page.rows.contains { NativeLocalization.lookup($0.title).localizedCaseInsensitiveContains(search) })
            }
        }
    }

    private func tone(for pageID: String) -> NativeHealthTone {
        switch pageID {
        case "workout", "alerts": .training
        case "advanced": .strength
        case "reminders": .progress
        case "units": .library
        case "themes": .plans
        default: .settings
        }
    }

    var body: some View {
        List {
            Section {
                HStack(alignment: .center, spacing: 16) {
                    NativeHealthHero(systemName: "externaldrive.fill", tone: .saved, size: 56)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("settings.localStorage").font(.headline)
                        Text("settings.localStorage.detail")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 8)
                .listRowBackground(NativeHealthCardBackground(tone: .saved))
            }
            Section {
                preferenceLinks(pages(["workout", "alerts", "reminders", "advanced"]))
            } header: {
                NativeHealthSectionLabel(title: "settings.section.training", systemName: "figure.strengthtraining.traditional", tone: .training)
            }
            Section {
                preferenceLinks(pages(["look", "units", "themes"]))
                NavigationLink { NativeAppIconSettings() } label: {
                    navigationLabel("应用图标", systemName: "app.badge", tone: .settings)
                }
                NativeSeasonDecoration(backup: store.backup)
            } header: {
                NativeHealthSectionLabel(title: "settings.section.personalization", systemName: "paintpalette.fill", tone: .settings)
            }
            Section {
                NavigationLink { NativeEquipmentSettings(store: store) } label: {
                    navigationLabel("装备与器械", systemName: "dumbbell.fill", tone: .strength)
                }
                NavigationLink { NativeCoachHubView(store: store) } label: {
                    navigationLabel("AI 教练", systemName: "sparkles", tone: .body)
                }
                NavigationLink { NativePlatformSettings() } label: {
                    navigationLabel("Apple Watch 与权限", systemName: "applewatch", tone: .progress)
                }
                NavigationLink { NativeGymSettings() } label: {
                    navigationLabel("健身房提醒", systemName: "mappin.and.ellipse", tone: .training)
                }
            } header: {
                NativeHealthSectionLabel(title: "settings.section.resources", systemName: "dumbbell.fill", tone: .strength)
            }
            Section {
                NavigationLink { NativeDataSettings(store: store) } label: {
                    navigationLabel("数据与备份", systemName: "externaldrive.fill", tone: .saved)
                }
                NavigationLink { NativeAccountView(store: store) } label: {
                    navigationLabel("连接服务器 / 登录 / 管理", systemName: "person.crop.circle", tone: .settings)
                }
            } header: {
                NativeHealthSectionLabel(title: "settings.section.data", systemName: "externaldrive.fill", tone: .saved)
            }
            Section {
                NavigationLink { NativeOnboarding() } label: {
                    navigationLabel("入门", systemName: "hand.wave.fill", tone: .body)
                }
                NavigationLink { NativeAboutView() } label: {
                    navigationLabel("settings.about.title", systemName: "info.circle.fill", tone: .neutral)
                }
            } header: {
                NativeHealthSectionLabel(title: "settings.section.help", systemName: "questionmark.circle.fill", tone: .neutral)
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.defaultMinListRowHeight, 44)
        .nativeNavigationTitle("设置")
        .nativeSearchable(text: $search, prompt: "搜索设置")
    }

    private func navigationLabel(_ title: LocalizedStringKey, systemName: String, tone: NativeHealthTone) -> some View {
        HStack(spacing: 12) {
            NativeHealthIcon(systemName: systemName, tone: tone)
            Text(title).font(.body).foregroundStyle(.primary)
        }
        .frame(minHeight: 44, alignment: .leading)
        .padding(.vertical, 2)
    }

    @ViewBuilder private func preferenceLinks(_ pages: [NativeSettingsPage]) -> some View {
        ForEach(pages) { page in
            NavigationLink { NativePreferencePage(store: store, page: page) } label: {
                navigationLabel(LocalizedStringKey(page.title), systemName: page.icon, tone: tone(for: page.id))
            }.accessibilityIdentifier("settings.page.\(page.id)")
        }
    }
}

private struct NativePreferenceGroup: Identifiable {
    let title: String
    let rows: [NativePreference]
    var id: String { title }
}

private struct NativePreferencePage: View {
    let store: TrainingStore
    let page: NativeSettingsPage

    private var groups: [NativePreferenceGroup] {
        let sections: [(String, [String])]
        switch page.id {
        case "workout":
            sections = [
                ("settings.group.rest", ["restSec", "restPauseSec", "warmupRestSec"]),
                ("settings.group.recording", ["effort", "logRef", "weighIn"]),
                ("settings.group.workoutDisplay", ["workoutView", "collapseCompleted", "skipCompleted", "keepAwake", "gifSize"])
            ]
        case "advanced":
            sections = [
                ("settings.group.startValues", ["startFrom", "lastFrom", "timedSetOvertime"]),
                ("settings.group.workoutControls", page.rows.filter { $0.key.hasPrefix("wc.") }.map(\.key))
            ]
        case "units":
            sections = [
                ("settings.group.language", ["lang"]),
                ("settings.group.calculations", ["wdec", "speedUnit", "oneRmFormula", "volumeWarmups"])
            ]
        case "look":
            sections = [
                ("settings.group.appearance", ["theme", "accent", "body", "exFigure"]),
                ("settings.group.today", ["checkIn", "showWeightCard", "connStatus"])
            ]
        default:
            sections = [(page.title, page.rows.map(\.key))]
        }
        return sections.map { title, keys in
            NativePreferenceGroup(title: title, rows: page.rows.filter { keys.contains($0.key) })
        }
    }

    private var tone: NativeHealthTone {
        switch page.id {
        case "workout", "alerts": .training
        case "advanced": .strength
        case "reminders": .progress
        case "units": .library
        case "themes": .plans
        default: .settings
        }
    }

    private func groupIcon(_ title: String) -> String {
        switch title {
        case "settings.group.rest": "timer"
        case "settings.group.recording": "square.and.pencil"
        case "settings.group.workoutDisplay": "rectangle.stack"
        case "settings.group.startValues": "play.circle"
        case "settings.group.workoutControls": "slider.horizontal.3"
        case "settings.group.language": "globe"
        case "settings.group.calculations": "function"
        case "settings.group.appearance": "paintpalette.fill"
        case "settings.group.today": "house.fill"
        default: page.icon
        }
    }

    private func value(_ key: String) -> JSONValue? {
        if key == "restSound", store.backup?.raw["classicChime"]?.bool == true { return .string("classic") }
        if key == "effort", store.backup?.raw["effort"] == nil || store.backup?.raw["effort"] == .null,
           store.backup?.raw["showRir"]?.bool == true { return .string("rir") }
        let parts = key.split(separator: ".").map(String.init)
        let root = store.backup?.raw[parts[0]]
        return parts.count == 1 ? root : root?.object?[parts[1]]
    }

    private func save(_ key: String, _ value: JSONValue) {
        let parts = key.split(separator: ".").map(String.init)
        if parts.count == 1 { store.perform { try $0.setValue(key: key, value: value) } }
        else {
            var object = store.backup?.raw[parts[0]]?.object ?? [:]
            object[parts[1]] = value
            if parts[0] == "reminder" { object["tz"] = .string(TimeZone.current.identifier) }
            store.perform { try $0.setValue(key: parts[0], value: .object(object)) }
        }
    }

    private func integerValue(_ row: NativePreference, fallback: Int) -> Int {
        Int(min(row.key == "wdec" ? 2 : 3600,
                max(row.key == "wdec" ? 1 : 0, value(row.key)?.number ?? Double(fallback))))
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    NativeHealthHero(systemName: page.icon, tone: tone, size: 56)
                    Text(LocalizedStringKey(page.title))
                        .font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 6)
                .listRowBackground(NativeHealthCardBackground(tone: tone))
            }
            if page.id == "units" {
                Section("重量单位") {
                    Picker("重量单位", selection: Binding(get: { store.backup?.unit ?? "kg" }, set: { value in
                        store.perform { try $0.changeUnit(to: value) }
                    })) {
                        Text(verbatim: "kg").tag("kg")
                        Text(verbatim: "lb").tag("lb")
                    }
                    Text("切换通过核心转换支持的重量字段，不直接改标签；复杂覆盖不支持时会拒绝。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            ForEach(groups) { group in
                Section {
                    ForEach(group.rows) { row in
                        preference(row).frame(minHeight: 44)
                            .listRowBackground(NativeHealthCardBackground())
                    }
                } header: {
                    NativeHealthSectionLabel(title: LocalizedStringKey(group.title), systemName: groupIcon(group.title), tone: tone)
                }
            }
            Section {
                if page.id == "alerts" || page.id == "reminders" {
                    Text("settings.alerts.preferenceNote")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                DisclosureGroup("settings.availability.title") {
                    Text("可编辑并保存原项目偏好。主题/强调色、训练布局、首页显示和季节装饰已有原生呈现；训练页保持亮屏已接入。声音、振动及后台通知仍需平台接入/验收；保存偏好不等于系统授权。")
                        .font(.footnote).foregroundStyle(.secondary)
                    if page.id == "units" {
                        Text("settings.language.detail")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .environment(\.defaultMinListRowHeight, 44)
        .nativeNavigationTitle(page.title)
    }

    @ViewBuilder private func preference(_ row: NativePreference) -> some View {
        switch row.kind {
        case .toggle(let fallback):
            Toggle(isOn: Binding(get: { value(row.key)?.bool ?? fallback }, set: { save(row.key, .bool($0)) })) {
                Text(NativePreferenceLabels.title(row))
            }
        case .choice(let options, let fallback):
            Picker(selection: Binding(get: { row.key == "lang" ? NativeLocalization.language(value(row.key)?.string ?? NativeLocalization.currentLocale.identifier) : (value(row.key)?.string ?? fallback) }, set: { save(row.key, .string($0)) })) {
                ForEach(options, id: \.self) { option in
                    NativePreferenceLabels.choice(option, for: row.key).tag(option)
                        .accessibilityIdentifier(row.key == "lang" ? "settings.language.option.\(option)" : "settings.option.\(row.key).\(option)")
                }
            } label: {
                Text(NativePreferenceLabels.title(row))
            }.accessibilityIdentifier("settings.preference.\(row.key)")
        case .seconds(let fallback):
            Stepper(value: Binding(get: { integerValue(row, fallback: fallback) }, set: { save(row.key, .number(Double($0))) }),
                    in: row.key == "wdec" ? 1...2 : 0...3600) {
                HStack {
                    Text(NativePreferenceLabels.title(row))
                    Spacer()
                    Text(integerValue(row, fallback: fallback).formatted())
                        .monospacedDigit().foregroundStyle(.secondary)
                }
            }
        case .text(let fallback):
            DatePicker(selection: Binding(get: {
                let parts = (value(row.key)?.string ?? fallback).split(separator: ":").compactMap { Int($0) }
                return Calendar.current.date(from: DateComponents(hour: parts.count == 2 ? parts[0] : 8,
                                                                   minute: parts.count == 2 ? parts[1] : 0)) ?? Date()
            }, set: { date in
                let components = Calendar.current.dateComponents([.hour, .minute], from: date)
                save(row.key, .string(String(format: "%02d:%02d", components.hour ?? 8, components.minute ?? 0)))
            }), displayedComponents: .hourAndMinute) {
                Text(NativePreferenceLabels.title(row))
            }
        }
    }
}

private struct NativeAboutView: View {
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: "openGym Native").font(.title2.bold())
                    Text("settings.about.preview").foregroundStyle(.secondary)
                }.padding(.vertical, 8)
                Text("settings.about.description")
            }
            Section("settings.about.openSource") {
                LabeledContent("settings.about.upstream", value: "Duarte Santos · openGym")
                LabeledContent("settings.about.license", value: "AGPL-3.0-or-later")
                LabeledContent("settings.about.bodyGeometry", value: "MuscleMap · Melih Colpan (MIT)")
                Text(verbatim: "Upstream b6cfe2b").font(.footnote).foregroundStyle(.secondary)
                Link("查看开源项目", destination: URL(string: "https://github.com/DuarteSantos8/openGym")!)
            }
            Section {
                DisclosureGroup("settings.about.boundaries") {
                    Text("settings.about.boundaries.detail")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.defaultMinListRowHeight, 44)
        .nativeNavigationTitle("settings.about.title")
    }
}

private struct NativeEquipmentSettings: View {
    let store: TrainingStore
    @State private var name=""
    @State private var equipment=""
    private var profiles:[[String:JSONValue]] { (store.backup?.raw["equipProfiles"]?.array ?? []).compactMap(\.object) }
    var body: some View {
        Form {
            Section("装备档案") {
                Toggle("按装备筛选",isOn:Binding(get:{store.backup?.raw["equipFilterOn"]?.bool ?? false},set:{ v in store.perform { try $0.setValue(key:"equipFilterOn",value:.bool(v)) } }))
                ForEach(profiles.indices,id:\.self) { index in
                    let item=profiles[index]
                    HStack { VStack(alignment:.leading) { Text(item["name"]?.string ?? NativeLocalization.lookup("档案")); Text((item["equipment"]?.array ?? []).compactMap(\.string).map { NativeLocalization.taxonomy($0) }.joined(separator:", ")).font(.caption) }
                        Spacer()
                        Button(LocalizedStringKey(store.backup?.raw["activeEquipId"]?.string == item["id"]?.string ? "当前" : "使用")) { store.perform { try $0.setValue(key:"activeEquipId",value:item["id"] ?? .null) } }
                    }.swipeActions { Button("删除",role:.destructive) { if let id=item["id"]?.string { store.perform { try $0.remove(collection:"equipProfiles",id:id) } } } }
                }
                TextField("档案名称",text:$name)
                TextField("器械类别，英文逗号分隔",text:$equipment)
                Button("添加档案") { let types=equipment.split(separator:",").map { JSONValue.string($0.trimmingCharacters(in:.whitespaces)) }; guard !name.trimmingCharacters(in:.whitespaces).isEmpty else {return}; if store.perform({try $0.upsert(collection:"equipProfiles",item:["id":.string(UUID().uuidString),"name":.string(name),"equipment":.array(types),"accV":.number(2)])}) { name="";equipment="" } }
            }
            Section("器械重量与库存") {
                NavigationLink("你的杠铃 · 空杆默认重量"){NativeInventoryEditor(store:store,kind:.bars)}
                NavigationLink("杠铃片 · 每规格数量"){NativeInventoryEditor(store:store,kind:.plates)}
                NavigationLink("哑铃 · 库存与预设"){NativeInventoryEditor(store:store,kind:.dumbbells)}
                Text("编辑仅改变器械偏好，不重写历史重量；配重/进阶算法的接入情况见功能差异说明。").font(.caption)
            }
        }.nativeNavigationTitle("装备")
    }

}

// MARK: - CSVTransfer export bridge
//
// CSVTransfer's four small input structs (CSVExportCustomEx/Bodyweight/CustomMeasurement/Reading)
// have public stored properties but no public memberwise init, and the app is a separate module,
// so an extension init that assigns `self.<prop>` is rejected at codegen. A same-layout mirror
// gives an all-empty baseline (no heap refs), then the public `var`s are assigned from a normal
// function so ARC retains each String correctly. `precondition` guards the layout assumption.
private func csvBaseline<M, T>(_ mirror: M, as type: T.Type) -> T {
    precondition(MemoryLayout<M>.size == MemoryLayout<T>.size && MemoryLayout<M>.stride == MemoryLayout<T>.stride, "CSV export layout mismatch")
    return withUnsafeBytes(of: mirror) { $0.load(as: type) }
}
private struct CSVCustomExMirror { var id: String = ""; var n: String = ""; var bp: String? = nil }
private struct CSVBodyweightMirror { var d: String = ""; var w: Double? = nil }
private struct CSVCustomMeasurementMirror { var id: String = ""; var name: String = ""; var unit: String? = nil }
private struct CSVReadingMirror { var id: String = ""; var name: String? = nil; var value: Double? = nil; var unit: String? = nil }
private func csvCustomEx(_ id: String, _ n: String, _ bp: String?) -> CSVExportCustomEx {
    var v = csvBaseline(CSVCustomExMirror(), as: CSVExportCustomEx.self); v.id = id; v.n = n; v.bp = bp; return v
}
private func csvBodyweight(_ d: String, _ w: Double?) -> CSVExportBodyweight {
    var v = csvBaseline(CSVBodyweightMirror(), as: CSVExportBodyweight.self); v.d = d; v.w = w; return v
}
private func csvCustomMeasurement(_ id: String, _ name: String, _ unit: String?) -> CSVExportCustomMeasurement {
    var v = csvBaseline(CSVCustomMeasurementMirror(), as: CSVExportCustomMeasurement.self); v.id = id; v.name = name; v.unit = unit; return v
}
private func csvReading(_ id: String, _ name: String?, _ value: Double?, _ unit: String?) -> CSVExportReading {
    var v = csvBaseline(CSVReadingMirror(), as: CSVExportReading.self); v.id = id; v.name = name; v.value = value; v.unit = unit; return v
}

/// The generated catalogue is decoded once by `ExerciseCatalogue.all`; project it to the tiny
/// CSVTransfer shape once too, so a settings render does not map 5,632 exercises per export.
private enum CSVExportCatalogue {
    static let all: [CSVCatalogueExercise] = ExerciseCatalogue.all.compactMap { row in
        guard let id = row["id"]?.string, let name = row["n"]?.string else { return nil }
        return CSVCatalogueExercise(id: id, name: name, bp: row["bp"]?.string)
    }
}

/// Builds the exact typed input `CSVTransfer.workoutsCSV/bodyCSV` read from the raw local state.
/// Every field is read defensively: unknown or malformed values are left out, never guessed.
private func csvExportState(from raw: [String: JSONValue]) -> CSVExportState {
    func number(_ value: JSONValue?) -> Double? { value?.number }
    func array(_ key: String) -> [[String: JSONValue]] { (raw[key]?.array ?? []).compactMap(\.object) }

    // Exercises: user-defined ones first (as typed), then the generated catalogue metadata.
    let customEx: [CSVExportCustomEx] = array("customEx").compactMap { row in
        guard let id = row["id"]?.string else { return nil }
        return csvCustomEx(id, row["n"]?.string ?? id, row["bp"]?.string)
    }
    let catalogue = CSVExportCatalogue.all

    // One CSVExportSet per logged set. Sides and drops are mirrored recursively, matching the
    // shape export-csv.js reads (hasCompletedWork, isSideSet, dropsOf).
    func exportSet(_ row: [String: JSONValue]) -> CSVExportSet {
        var s = CSVExportSet()
        s.w = number(row["w"]); s.r = number(row["r"]); s.min = number(row["min"])
        s.speed = number(row["speed"]); s.sec = number(row["sec"]); s.incline = number(row["incline"])
        s.done = row["done"]?.bool == true
        s.phase = row["phase"]?.string; s.failure = row["failure"]?.bool
        s.rpe = number(row["rpe"]); s.rir = number(row["rir"]); s.type = row["type"]?.string
        if let sides = row["sides"]?.object {
            var mirror: [String: CSVExportSide] = [:]
            for (side, raw) in sides {
                let h = raw.object ?? [:]
                mirror[side] = CSVExportSide(w: number(h["w"]), r: number(h["r"]), done: h["done"]?.bool == true,
                    rir: number(h["rir"]), rpe: number(h["rpe"]),
                    drops: (h["drops"]?.array ?? []).compactMap(\.object).map { CSVDrop(number($0["w"]), number($0["r"])) })
            }
            s.sides = mirror
        }
        if row["type"]?.string == "dropset", let drops = row["drops"]?.array {
            s.drops = drops.compactMap(\.object).map { CSVDrop(number($0["w"]), number($0["r"])) }
        }
        return s
    }
    let workouts: [CSVExportWorkout] = array("workouts").compactMap { w in
        guard let id = w["id"]?.string, let day = w["d"]?.string else { return nil }
        let entries: [CSVExportEntry] = (w["entries"]?.array ?? []).compactMap(\.object).compactMap { e in
            guard let eid = e["id"]?.string else { return nil }
            let sets = (e["sets"]?.array ?? []).compactMap(\.object).map(exportSet)
            return CSVExportEntry(id: eid, note: e["note"]?.string, sg: e["sg"]?.string, sets: sets)
        }
        return CSVExportWorkout(id: id, d: day, start: number(w["start"]) ?? 0, end: number(w["end"]) ?? 0,
            name: w["name"]?.string ?? "", note: w["note"]?.string, entries: entries)
    }

    // Body weight, one row per day; builtin measurements and custom readings, exactly as stored.
    let bodyweight: [CSVExportBodyweight] = array("bodyweight").compactMap { row in
        guard let day = row["d"]?.string else { return nil }
        return csvBodyweight(day, number(row["w"]))
    }
    let builtinKeys = Set(CSVTransfer.measurementFields.map(\.key))
    let measurements: [CSVExportMeasurement] = array("measurements").compactMap { row in
        guard let day = row["d"]?.string else { return nil }
        var builtin: [String: Double] = [:]
        for key in builtinKeys { if let n = number(row[key]) { builtin[key] = n } }
        let other: [CSVExportReading] = (row["other"]?.array ?? []).compactMap(\.object).compactMap { item in
            guard let id = item["id"]?.string else { return nil }
            return csvReading(id, item["name"]?.string, number(item["value"]), item["unit"]?.string)
        }
        return CSVExportMeasurement(d: day, builtin: builtin, other: other)
    }
    let customMeasurements: [CSVExportCustomMeasurement] = array("customMeasurements").compactMap { row in
        guard let id = row["id"]?.string else { return nil }
        return csvCustomMeasurement(id, row["name"]?.string ?? id, row["unit"]?.string)
    }
    return CSVExportState(unit: raw["unit"]?.string == "lb" ? "lb" : "kg",
        workouts: workouts, customEx: customEx, catalogue: catalogue, bodyweight: bodyweight,
        measurements: measurements, customMeasurements: customMeasurements)
}

// MARK: - CSVTransfer import bridge (our-own-header files only)
//
// Only a file with openGym's own header reaches a transactional write. Third-party columns
// (Hevy / Strong / FitNotes / GymMane or anything unrecognised) are preview-only and are never
// reinterpreted into training data. CSVTransfer owns parsing, hostile-row rejection and the
// "existing days win" semantic merge; this bridge only serialises the fresh records into the
// raw state document that `replaceState` validates and persists.
private struct CSVCustomExerciseMirror { var id: String = ""; var name: String = ""; var bp: String = "" }
private func csvCustomExercise(_ id: String, _ name: String, _ bp: String) -> CSVCustomExercise {
    precondition(MemoryLayout<CSVCustomExerciseMirror>.size == MemoryLayout<CSVCustomExercise>.size
        && MemoryLayout<CSVCustomExerciseMirror>.stride == MemoryLayout<CSVCustomExercise>.stride)
    var v = withUnsafeBytes(of: CSVCustomExerciseMirror()) { $0.load(as: CSVCustomExercise.self) }
    v.id = id; v.name = name; v.bp = bp; return v
}
private func csvSetJSON(_ s: CSVSet) -> [String: JSONValue] {
    var d: [String: JSONValue] = ["done": .bool(s.done)]
    if let v = s.w { d["w"] = .number(v) }
    if let v = s.r { d["r"] = .number(v) }
    if let v = s.min { d["min"] = .number(v) }
    if let v = s.speed { d["speed"] = .number(v) }
    if let v = s.sec { d["sec"] = .number(v) }
    if let v = s.incline { d["incline"] = .number(v) }
    if let v = s.phase { d["phase"] = .string(v) }
    if let v = s.failure { d["failure"] = .bool(v) }
    if let v = s.rpe { d["rpe"] = .number(v) }
    if let v = s.rir { d["rir"] = .number(v) }
    if let v = s.type { d["type"] = .string(v) }
    if let sides = s.sides {
        var m: [String: JSONValue] = [:]
        for (k, v) in sides { m[k] = .object(csvSetJSON(v)) }
        d["sides"] = .object(m)
    }
    if let drops = s.drops { d["drops"] = .array(drops.map { .object(csvSetJSON($0)) }) }
    return d
}
private func csvWorkoutJSON(_ w: CSVWorkout) -> [String: JSONValue] {
    var d: [String: JSONValue] = [
        "id": .string(w.id), "d": .string(w.day), "start": .number(w.start), "end": .number(w.end),
        "name": .string(w.name), "vol": .number(w.vol),
        "entries": .array(w.entries.map { e -> JSONValue in
            var ed: [String: JSONValue] = ["id": .string(e.id), "sets": .array(e.sets.map { .object(csvSetJSON($0)) })]
            if let n = e.note { ed["note"] = .string(n) }
            if let sg = e.sg { ed["sg"] = .string(sg) }
            if let t = e.topW { ed["topW"] = .number(t) }
            return .object(ed)
        })
    ]
    if let n = w.note { d["note"] = .string(n) }
    return d
}
private func csvRows(_ raw: [String: JSONValue], _ key: String) -> [[String: JSONValue]] {
    (raw[key]?.array ?? []).compactMap(\.object)
}
private func csvDayMillis(_ day: String) -> Double {
    let p = day.split(separator: "-").compactMap { Int($0) }
    guard p.count == 3 else { return Date().timeIntervalSince1970 * 1000 }
    var c = DateComponents(); c.calendar = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(secondsFromGMT: 0); c.year = p[0]; c.month = p[1]; c.day = p[2]
    return (c.date ?? Date()).timeIntervalSince1970 * 1000
}

private struct CSVSemanticMerge {
    let merged: [String: JSONValue]
    let summary: String
}

/// Returns a deterministic, non-destructive merged document only when CSVTransfer can make a
/// valid semantic merge of an openGym-own-header file. Otherwise nil: the caller keeps a
/// read-only preview. Never guesses a third-party column's meaning.
private func csvSemanticMerge(text: String, headers: [String], raw: [String: JSONValue],
                              catalogue: [CSVCatalogueExercise]) -> CSVSemanticMerge? {
    let unit = raw["unit"]?.string == "lb" ? "lb" : "kg"
    let source = CSVTransfer.detectSource(headers)

    if source == "openGym" {
        let customEx: [CSVCustomExercise] = csvRows(raw, "customEx").compactMap { row in
            guard let id = row["id"]?.string else { return nil }
            return csvCustomExercise(id, row["n"]?.string ?? id, row["bp"]?.string ?? "")
        }
        guard let parsed = try? CSVTransfer.parseWorkoutCSV(text, unit: unit, customEx: customEx, catalogue: catalogue),
              parsed.own, parsed.source == "openGym" else { return nil }
        let existing = Set(csvRows(raw, "workouts").compactMap { $0["d"]?.string })
        let merge = CSVTransfer.mergeWorkoutImport(existingDays: existing, parsed: parsed)
        guard merge.result.added > 0, !merge.workouts.isEmpty else { return nil }
        var next = raw
        var allWorkouts = (raw["workouts"]?.array ?? []) + merge.workouts.map { JSONValue.object(csvWorkoutJSON($0)) }
        allWorkouts.sort { a, b in
            let da = a.object?["d"]?.string ?? "", db = b.object?["d"]?.string ?? ""
            if da == db { return (a.object?["start"]?.number ?? 0) < (b.object?["start"]?.number ?? 0) }
            return da < db
        }
        next["workouts"] = .array(allWorkouts)
        let known = Set(csvRows(raw, "customEx").compactMap { $0["id"]?.string })
        let used = Set(merge.workouts.flatMap { $0.entries.map(\.id) })
        var customRows = csvRows(raw, "customEx")
        for c in merge.customExercises where used.contains(c.id) && !known.contains(c.id) {
            customRows.append(["id": .string(c.id), "n": .string(c.name), "bp": .string(c.bp), "custom": .bool(true)])
        }
        next["customEx"] = .array(customRows.map(JSONValue.object))
        var exWeights = raw["exWeights"]?.object ?? [:]
        for w in merge.workouts {
            for e in w.entries {
                let mx = max(0, e.sets.map { $0.w ?? 0 }.max() ?? 0, e.topW ?? 0)
                guard mx > 0 else { continue }
                let cur = exWeights[e.id]?.object
                if cur == nil || w.day >= (cur?["d"]?.string ?? "") {
                    exWeights[e.id] = .object(["w": .number(mx), "d": .string(w.day)])
                }
            }
        }
        next["exWeights"] = .object(exWeights)
        return CSVSemanticMerge(merged: next,
            summary: NativeLocalization.string("将新增 \(String(describing: merge.result.added)) 天训练、\(String(describing: parsed.sets)) 组；跳过 \(String(describing: merge.result.skipped)) 天（本地已有）。"))
    }

    let lower = headers.map { $0.lowercased() }
    guard lower.count >= 2, lower[0] == "date", lower[1] == "weight_kg" || lower[1] == "weight_lb",
          source == nil else { return nil }
    guard let parsed = try? CSVTransfer.parseBodyweight(text, unit: unit) else { return nil }
    let bwDays = Set(csvRows(raw, "bodyweight").compactMap { $0["d"]?.string })
    let mDays = Set(csvRows(raw, "measurements").compactMap { $0["d"]?.string })
    let bwMerge = CSVTransfer.mergeBodyweightImport(existingDays: bwDays, parsed: parsed)
    let customFields: [(name: String, unit: String?)] = csvRows(raw, "customMeasurements").compactMap { row in
        guard let name = row["name"]?.string else { return nil }
        return (name, row["unit"]?.string)
    }
    let keptMeasurements = CSVTransfer.mergeMeasurements(parsed: parsed.measurements, existingDays: mDays, customFields: customFields)
    guard bwMerge.result.added > 0 || !keptMeasurements.isEmpty else { return nil }
    var next = raw
    if bwMerge.result.added > 0 {
        var bwRows = csvRows(raw, "bodyweight")
        for b in bwMerge.bodyweight {
            bwRows.append(["d": .string(b.day), "w": .number(b.w), "t": .number(csvDayMillis(b.day)), "src": .string("import")])
        }
        bwRows.sort { ($0["d"]?.string ?? "") < ($1["d"]?.string ?? "") }
        next["bodyweight"] = .array(bwRows.map(JSONValue.object))
    }
    if !keptMeasurements.isEmpty {
        var defs = csvRows(raw, "customMeasurements")
        var byName: [String: (id: String, unit: String?)] = [:]
        for d in defs { if let name = d["name"]?.string, let id = d["id"]?.string { byName[name.lowercased()] = (id, d["unit"]?.string) } }
        var mRows = csvRows(raw, "measurements")
        for m in keptMeasurements {
            var entry: [String: JSONValue] = ["d": .string(m.day), "t": .number(csvDayMillis(m.day))]
            for (k, v) in m.values { entry[k] = .number(v) }
            var other: [JSONValue] = []
            for o in m.other {
                let key = o.name.lowercased()
                let field: (id: String, unit: String?)
                if let knownField = byName[key] { field = knownField }
                else {
                    let id = CSVTransfer.importId("cm", key)
                    let unit = o.unit
                    defs.append(["id": .string(id), "name": .string(o.name), "unit": unit.map(JSONValue.string) ?? .null, "enabled": .bool(true)])
                    byName[key] = (id, unit)
                    field = (id, unit)
                }
                other.append(.object(["id": .string(field.id), "name": .string(o.name),
                    "value": .number(CSVTransfer.fromCsvUnit(o.value, unit: o.unit)), "unit": o.unit.map(JSONValue.string) ?? .null]))
            }
            entry["other"] = .array(other)
            mRows.append(entry)
        }
        next["customMeasurements"] = .array(defs.map(JSONValue.object))
        mRows.sort { ($0["d"]?.string ?? "") < ($1["d"]?.string ?? "") }
        next["measurements"] = .array(mRows.map(JSONValue.object))
    }
    return CSVSemanticMerge(merged: next,
        summary: NativeLocalization.string("将新增 \(String(describing: bwMerge.result.added)) 条体重、\(String(describing: keptMeasurements.count)) 天围度；跳过本地已有的日期。"))
}

struct NativeDataSettings: View {
    let store: TrainingStore
    @State private var importing=false
    @State private var folderMode=false
    @State private var folder:URL?
    @State private var folderStatus="尚未选择目录；自动备份未启用"
    @State private var exporting=false
    @State private var exportFile=BackupFile(data:Data())
    @State private var pending:Data?
    @State private var report=false
    @State private var confirmReset=false
    @State private var importSummary:BackupImportSummary?
    @State private var server=NativeServerSession()
    var body: some View {
        Form {
            Section("原始数据") {
                Button("导出备份 JSON") { do { exportFile=BackupFile(data:try store.exportData());exporting=true } catch {store.error=NativeLocalization.error(error)} }
                Button("导入备份 JSON") { folderMode=false;importing=true }.disabled(store.backup?.active != nil)
                ShareLink("分享训练 CSV",item:workoutsCSV)
                ShareLink("分享体重与围度 CSV",item:bodyCSV)
                Button("图形训练报告 / PDF"){report=true}
                Text("settings.backup.summary").font(.footnote).foregroundStyle(.secondary)
                DisclosureGroup("settings.backup.formatDetails") {
                    Text("训练 CSV 使用 openGym 的 WORKOUT_COLUMNS 表头（每组一行，仅已完成组），含公式注入防护；体重 CSV 每天一行。复杂组请用 JSON 备份。JSON 导入会替换当前数据，请先备份。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {NavigationLink("CSV / ZIP 文件导入预览"){NativeExternalImport(store:store)};NavigationLink("从 Hevy API 读取并预览"){NativeHevyImportView()}}
            Section("备份保存位置") {
                Text(NativeLocalization.lookup(folderStatus)).font(.caption)
                Button("选择备份文件夹") {folderMode=true;importing=true}
                Button("立即保存一份 JSON 到所选目录") {writeFolderBackup()}.disabled(folder==nil)
                Text("目录授权仅在本次页面保留。自动后台备份/持续监控尚未实现；不会把选择目录当作自动备份已打开。").font(.caption)
            }
            Section("服务器同步") {
                TextField("https://your-server.example", text: $server.endpoint).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                SecureField("配对 Bearer token", text: $server.token)
                Text("settings.sync.manual.detail").font(.footnote).foregroundStyle(.secondary)
                DisclosureGroup("settings.sync.details") {
                    Text("登录/配对由账户页完成；点击按钮后先 GET /api/data/rev，版本变化时再 GET /api/data 取得真实 baseRev/baseWid，做 409 字段级合并后 PUT 本机状态。凭据仅内存保存，不会写进训练备份或导出 JSON。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                HStack {
                    Button("手动上传本机状态") { pushState() }.disabled(server.busy || store.backup == nil)
                    if server.busy { ProgressView() }
                }
                Text(NativeLocalization.lookup(server.message)).font(.footnote).foregroundStyle(server.responseError == nil ? Color.secondary : Color.red)
            }
            Section {
                DisclosureGroup("settings.availability.title") {
                    Text("已接入：训练与体重 CSV 用 openGym 真实表头导出；读取我们自己的 CSV 表头时先预览、确认后按「已有日期优先」事务性合并写入；点击上传会先 GET /api/data/rev（版本变化时再 GET /api/data）取得真实 baseRev/baseWid，409 做字段级合并。尚未完成：媒体 ZIP 安全解包、第三方 CSV/Hevy/Apple Health 的写入（仍只预览，不会改写第三方列）、自动后台备份/持续同步、真实服务器联调。用户本机媒体可在训练/动作详情管理；图形 PDF 可由本页打开。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section { Button("重置本地数据",role:.destructive) {confirmReset=true}.disabled(store.backup?.active != nil) }
        }.nativeNavigationTitle("数据与备份")
        .sheet(isPresented:$report){NativeGraphicalReportView(store:store)}
        .fileExporter(isPresented:$exporting,document:exportFile,contentType:.json,defaultFilename:"opengym-backup") { if case .failure(let error)=$0 {store.error=NativeLocalization.error(error)} }
        .fileImporter(isPresented:$importing,allowedContentTypes:folderMode ? [.folder] : [.json]) { result in
            do { let url=try result.get();if folderMode {folder=url;folderStatus=NativeLocalization.string("已选择：\(url.lastPathComponent)");return};let scoped=url.startAccessingSecurityScopedResource();defer {if scoped {url.stopAccessingSecurityScopedResource()}};let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0;guard size<=10*1024*1024 else{throw GymError.invalidInput(NativeLocalization.string("文件超过 10 MiB"))};let data=try Data(contentsOf:url);let backup=try OpenGymBackup.decode(data);importSummary=BackupImportSummary(incoming:backup,current:store.backup);pending=data } catch {store.error=NativeLocalization.error(error)}
        }
        .sheet(isPresented:Binding(get:{pending != nil},set:{if !$0 {pending=nil;importSummary=nil}})) {
            NavigationStack { if let importSummary {NativeJSONImportSummary(summary:importSummary,canImport:store.backup?.active == nil,onCancel:{pending=nil},onImport:{if let pending,store.perform({try $0.importBackup(pending)}) {self.pending=nil}})} }
        }
        .confirmationDialog("删除全部本地训练与设置？",isPresented:$confirmReset) {Button("确认重置",role:.destructive) {store.perform {try $0.importBackup(OpenGymBackup().encoded())}}} message:{Text("只影响本机；不可撤销。服务器账户不会删除。")}
    }
    /// Explicit, user-initiated /api/data push. Before the PUT we read the server's cheap
    /// revision (and the full document only when the revision differs from what the local
    /// document carries), so the write is conditional on the real baseRev/baseWid rather than
    /// an unconditional overwrite. A 409 is resolved by SyncMerge's field-by-field merge and
    /// retried by ServerSync; a third conflict, 401 or network error leaves the local state
    /// owed, never a fake success. The token stays memory-only and never enters the document.
    private func pushState() {
        guard !server.busy, var local = store.backup?.raw else { return }
        // The server strips `active`; keep it locally but never send it to another device.
        local["active"] = .null
        local.removeValue(forKey: "nativeSetTimer")
        let endpoint = server.endpoint, bearer = server.token
        server.beginPush()
        Task {
            do {
                guard let typed = URL(string: endpoint), let clean = URLComponents(url: typed, resolvingAgainstBaseURL: false)?.url else {
                    throw ServerSyncError(status: 0, code: "invalid-server", message: "请输入完整服务器地址。")
                }
                let base = try ServerSync.guardURL(clean)
                let service = try OpenGymServiceSession(server: base.absoluteString, bearerToken: bearer)
                let urlSession = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
                defer { urlSession.invalidateAndCancel() }

                // Read-back: GET /api/data/rev first. `/api/data/rev` is the cheap poll; the
                // full document is fetched only when the revision differs from the one this
                // local document descends from, so we can merge remote edits into the base.
                let revRequest = try service.request(path: "/api/data/rev")
                let (revData, revResponse) = try await urlSession.data(for: revRequest)
                let revDoc = try decodeService(revData, revResponse)
                guard let serverRev = revDoc["rev"]?.number, serverRev.rounded() == serverRev else {
                    throw OpenGymServiceError.malformedResponse
                }
                var baseRev: Int? = Int(serverRev)
                var baseWid: String? = revDoc["wid"]?.string
                let localRev = local["_rev"]?.number
                if localRev == nil || localRev?.rounded() != serverRev {
                    let dataRequest = try service.request(path: "/api/data")
                    let (data, response) = try await urlSession.data(for: dataRequest)
                    let full = try decodeService(data, response)
                    guard let remote = full["state"]?.object, let remoteRev = full["rev"]?.number else {
                        throw OpenGymServiceError.malformedResponse
                    }
                    // Fold the server's document into the local one before the conditional PUT.
                    local = SyncMerge.mergeStates(local, remote) ?? local
                    baseRev = Int(remoteRev.rounded())
                    baseWid = remote["_wid"]?.string ?? baseWid
                }

                let transport = NativeSyncTransport(base: base, bearer: bearer, session: urlSession)
                let outcome = try await ServerSync.push(state: local, baseRev: baseRev, baseWid: baseWid, transport: transport) { mine, remote in
                    SyncMerge.mergeStates(mine, remote) ?? mine
                }
                await MainActor.run {
                    server.endPush()
                    switch outcome {
                    case .saved(let rev, let wid, let merged, let attempts):
                        server.responseError = nil
                        var adopted = merged; adopted["_rev"] = .number(Double(rev))
                        if let wid { adopted["_wid"] = .string(wid) }
                        // `merged` is the document stripped for the PUT. Re-attach the two
                        // device-local fields before persisting, or a saved push would wipe the
                        // in-progress workout and the running rest timer from this device.
                        if let active = store.backup?.raw["active"] { adopted["active"] = active }
                        if let timer = store.backup?.raw["nativeSetTimer"] { adopted["nativeSetTimer"] = timer }
                        if store.perform({ try $0.replaceState(adopted) }) {
                            server.message = NativeLocalization.string("已保存并合并到服务器，rev \(String(describing: rev))，重试 \(String(describing: attempts)) 次。")
                        } else {
                            server.message = NativeLocalization.string("服务器已写入，但本地存档未更新；请重新读取确认。")
                        }
                    case .owed(let error, let attempts):
                        // Nothing reached the server: this is a failure, not a success message.
                        server.responseError = NativeLocalization.error(error)
                        server.message = NativeLocalization.string("未写入，仍需稍后重试：\(String(describing: NativeLocalization.error(error)))（重试 \(String(describing: attempts)) 次）。")
                    }
                }
            } catch {
                await MainActor.run {
                    server.endPush()
                    server.responseError = NativeLocalization.error(error)
                    server.message = NativeLocalization.string("同步未完成：\(String(describing: NativeLocalization.error(error)))")
                }
            }
        }
    }

    /// Decode a GET /api/data* response through the pinned service rules: a 2xx whose body is
    /// not an openGym JSON object (a proxy's login page) must never look like a valid read-back.
    private func decodeService(_ data: Data, _ response: URLResponse) throws -> [String: JSONValue] {
        guard let http = response as? HTTPURLResponse else { throw OpenGymServiceError.malformedResponse }
        return try OpenGymServiceSession.decodeResponse(data, status: http.statusCode).object ?? [:]
    }

    private func writeFolderBackup() {
        guard let folder else{return};let scoped=folder.startAccessingSecurityScopedResource();defer{if scoped{folder.stopAccessingSecurityScopedResource()}}
        do {let data=try store.exportData();let name="opengym-"+ISO8601DateFormatter().string(from:Date()).replacingOccurrences(of:":",with:"-")+"-"+UUID().uuidString.prefix(8)+".json";let destination=folder.appending(path: name);try data.write(to:destination,options:.atomic);folderStatus=NativeLocalization.string("已保存：\(name)")}catch{store.error=NativeLocalization.error(error)}
    }
    /// Real openGym workout export: WORKOUT_COLUMNS header, one row per completed set,
    /// formula-injection guard and BOM, all produced by CSVTransfer.
    private var workoutsCSV: String {
        CSVTransfer.workoutsCSV(csvExportState(from: store.backup?.raw ?? [:]))
    }
    /// The second file: body weight and measurements, one row per day.
    private var bodyCSV: String {
        CSVTransfer.bodyCSV(csvExportState(from: store.backup?.raw ?? [:]))
    }
}

struct NativePlatformSettings:View {
    @StateObject private var bridge=NativePlatformBridge()
    @Environment(\.openURL) private var openURL
    @AppStorage("native.watch.enabled") private var watchEnabled=true
    @AppStorage("native.watch.autoShow") private var autoShow=true
    @AppStorage("native.watch.restHaptics") private var restHaptics=true
    @AppStorage("native.watch.show.clip") private var showClip=true
    @AppStorage("native.watch.show.hr") private var showHR=true
    @AppStorage("native.watch.show.last") private var showLast=true
    @AppStorage("native.watch.show.elapsed") private var showElapsed=false
    @AppStorage("native.watch.show.kcal") private var showKcal=false
    @AppStorage("native.watch.show.next") private var showNext=true
    @AppStorage("native.watch.show.rest") private var restStyle="ring"
    var body:some View {Form {
        Section("Apple Watch") {
            Text(NativeLocalization.lookup(bridge.watchStatus))
            Button("检查手表连接") {bridge.activateWatch()}
            Toggle("允许发送训练（偏好）",isOn:$watchEnabled);Toggle("自动打开（偏好）",isOn:$autoShow)
            Toggle("休息结束触感（偏好）",isOn:$restHaptics)
            DisclosureGroup("手表显示选项") {Toggle("动作动画",isOn:$showClip);Toggle("心率",isOn:$showHR);Toggle("上次记录",isOn:$showLast);Toggle("已训练时间",isOn:$showElapsed);Toggle("热量",isOn:$showKcal);Toggle("下一动作",isOn:$showNext);Picker("休息显示",selection:$restStyle){Text("圆环").tag("ring");Text("倒数").tag("plain")}}
            Text("这些选项仅留在本机；原生 watchOS 目标/训练快照传输尚未实现，未发送到手表。").font(.caption)
        }
        Section("Apple Health 权限") {
            Text(NativeLocalization.lookup(bridge.healthStatus))
            Button("请求训练/体重写入及心率/体重读取权限") {bridge.requestHealth()}
            Text("仅请求权限，不读取或写入健康记录。读取授权无法从 HealthKit 状态判断；后台同步尚未实现。需要 iOS 工程启用 HealthKit entitlement 和用途说明。").font(.caption)
        }
        Section("通知") {
            Text(NativeLocalization.lookup(bridge.notificationStatus))
            Button("读取通知授权状态") {bridge.checkNotifications()}
            Button("请求通知权限") {bridge.requestNotifications()}
            Button("发送 5 秒后的本地测试通知") {bridge.testNotification()}
            Button("取消本地测试通知",role:.destructive) {bridge.cancelTestNotification()}
            Text("测试通知独立于训练日提醒；未实现上游提醒排程或远端推送。").font(.caption)
        }
        Section("位置权限") {
            Text(NativeLocalization.lookup(bridge.locationStatus))
            Button("请求使用期间的位置权限") {bridge.requestLocation()}
            Text("不会自动获取坐标或注册地理围栏；健身房地点在另页手动保存。后台始终定位/到达提醒尚未实现。").font(.caption)
        }
        Section {Button("打开系统应用设置") {if let url=URL(string:UIApplication.openSettingsURLString){openURL(url)}}}
        if let error=bridge.error {Section("操作错误"){Text(error).foregroundStyle(.red)}}
    }.nativeNavigationTitle("原生权限与手表")}
}
#if canImport(WatchConnectivity) && canImport(CoreLocation) && canImport(HealthKit) && canImport(UserNotifications)
@MainActor
private final class NativePlatformBridge:NSObject,ObservableObject,WCSessionDelegate,CLLocationManagerDelegate {
    @Published var watchStatus="尚未检查"
    @Published var healthStatus="尚未请求权限"
    @Published var notificationStatus="尚未检查"
    @Published var locationStatus="尚未检查"
    @Published var error:String?
    private let health=HKHealthStore()
    private var notificationTask:Task<Void,Never>?
    private var notificationGeneration=UUID()
    private var testID:String?
    private let location=CLLocationManager()
    override init(){super.init();location.delegate=self}
    func activateWatch(){guard WCSession.isSupported() else {watchStatus=NativeLocalization.string("此设备不支持 WatchConnectivity");return};let session=WCSession.default;session.delegate=self;session.activate();watchStatus=NativeLocalization.string("正在激活连接…")}
    nonisolated func session(_ session:WCSession,activationDidCompleteWith activationState:WCSessionActivationState,error:Error?){Task{@MainActor in if let error {self.error=NativeLocalization.error(error)};self.watchStatus=NativeLocalization.lookup(activationState == .activated ? (session.isPaired ? (session.isWatchAppInstalled ? "已配对且已安装手表 App；未验证本原生训练传输" : "已配对，未安装手表 App") : "当前设备报告未配对") : "连接未激活")}}
    nonisolated func sessionDidBecomeInactive(_ session:WCSession){Task{@MainActor in self.watchStatus=NativeLocalization.string("连接已失活")}}
    nonisolated func sessionDidDeactivate(_ session:WCSession){Task{@MainActor in self.watchStatus=NativeLocalization.string("连接已停用；可重新检查")}}
    func requestHealth(){guard HKHealthStore.isHealthDataAvailable() else{healthStatus=NativeLocalization.string("此设备不支持 HealthKit");return};guard Bundle.main.object(forInfoDictionaryKey:"NSHealthShareUsageDescription") != nil,Bundle.main.object(forInfoDictionaryKey:"NSHealthUpdateUsageDescription") != nil else{error=NativeLocalization.string("工程缺少 HealthKit 用途说明；未请求权限");return};let mass=HKObjectType.quantityType(forIdentifier:.bodyMass)!;let heart=HKObjectType.quantityType(forIdentifier:.heartRate)!;Task{do{try await health.requestAuthorization(toShare:[HKObjectType.workoutType(),mass],read:[mass,heart]);healthStatus=NativeLocalization.string("授权流程结束；训练写权限状态：\(String(describing: health.authorizationStatus(for:HKObjectType.workoutType()).rawValue))。读取权限不可据此推断。")}catch{self.error=NativeLocalization.error(error)}}}
    func checkNotifications(){Task{let settings=await UNUserNotificationCenter.current().notificationSettings();notificationStatus=NativeLocalization.string("授权状态：\(String(describing: settings.authorizationStatus.rawValue))（0未决定/1拒绝/2允许/3临时/4瞬时）")}}
    func requestNotifications(){Task{do{let granted=try await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound,.badge]);notificationStatus=NativeLocalization.lookup(granted ? "通知已授权" : "未获通知授权")}catch{self.error=NativeLocalization.error(error)}}}
    func testNotification(){
        cancelTestNotification();notificationGeneration=UUID();let generation=notificationGeneration;let id="opengym.native.test."+generation.uuidString;testID=id
        notificationTask=Task {do {let center=UNUserNotificationCenter.current();let settings=await center.notificationSettings();guard generation==notificationGeneration,!Task.isCancelled else{return};guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else{error=NativeLocalization.string("请先授权通知");return};let content=UNMutableNotificationContent();content.title=NativeLocalization.lookup("openGym 测试");content.body=NativeLocalization.lookup("手动触发的本地测试，不是训练日排程。");content.sound = .default;try await center.add(UNNotificationRequest(identifier:id,content:content,trigger:UNTimeIntervalNotificationTrigger(timeInterval:5,repeats:false)));guard generation==notificationGeneration,!Task.isCancelled else{center.removePendingNotificationRequests(withIdentifiers:[id]);center.removeDeliveredNotifications(withIdentifiers:[id]);return};notificationStatus=NativeLocalization.string("测试通知已提交系统；是否展示取决于系统设置")}catch{guard generation==notificationGeneration,!Task.isCancelled else{return};self.error=NativeLocalization.error(error)}}
    }
    func cancelTestNotification(){notificationGeneration=UUID();notificationTask?.cancel();notificationTask=nil;if let id=testID{UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers:[id]);UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers:[id])};testID=nil;notificationStatus=NativeLocalization.string("已取消本次测试通知")}

    func requestLocation(){guard Bundle.main.object(forInfoDictionaryKey:"NSLocationWhenInUseUsageDescription") != nil else{error=NativeLocalization.string("工程缺少定位用途说明；未请求权限");return};location.requestWhenInUseAuthorization()}
    nonisolated func locationManagerDidChangeAuthorization(_ manager:CLLocationManager){Task{@MainActor in self.locationStatus=NativeLocalization.string("定位授权状态：\(String(describing: manager.authorizationStatus.rawValue))（0未决定/1受限/2拒绝/3始终/4使用期间）")}}
}
#else
@MainActor
private final class NativePlatformBridge:ObservableObject {
    @Published var watchStatus="当前平台没有 Apple SDK"
    @Published var healthStatus="当前平台没有 Apple SDK"
    @Published var notificationStatus="当前平台没有 Apple SDK"
    @Published var locationStatus="当前平台没有 Apple SDK"
    @Published var error:String?
    func activateWatch(){};func requestHealth(){};func checkNotifications(){};func requestNotifications(){};func testNotification(){};func cancelTestNotification(){};func requestLocation(){}
}
#endif

private struct NativeOnboarding:View {
    @Environment(\.dismiss) private var dismiss
    @State private var step=0
    private let titles=["欢迎来到 openGym Native","本地优先","你决定共享什么"]
    private let details=["纯 SwiftUI 界面。训练数据保存在本机；开始前可导入 openGym JSON 备份。","没有自动连接服务器，也没有后台上传。重要数据请定期导出。","教练、账户同步、通知和 Apple Health 需要独立实现与授权；此版本不会偷偷启用。"]
    var body:some View {
        ScrollView {
            VStack(spacing:24) {
                Image(systemName:["dumbbell","externaldrive","hand.raised"][step])
                    .font(.system(size:64)).accessibilityHidden(true)
                Text(LocalizedStringKey(titles[step])).font(.largeTitle.bold())
                Text(LocalizedStringKey(details[step])).multilineTextAlignment(.center)
                NativeActionRow {
                    if step>0 {
                        Button {step-=1} label: {Text("上一步").nativeActionTarget()}
                            .buttonStyle(.bordered)
                    }
                    Button {if step==2 {dismiss()}else{step+=1}} label: {
                        Text(LocalizedStringKey(step==2 ? "开始本地使用" : "下一步")).nativeActionTarget()
                    }.buttonStyle(.borderedProminent).accessibilityIdentifier("onboarding.continue")
                }
            }.padding()
        }.nativeNavigationTitle("入门")
    }
}

/// Manually invoked HTTPS requests only. Ephemeral cookies/token; no account access at launch.
@MainActor
@Observable
final class NativeServerSession {
    var endpoint=""
    var token=""
    private(set) var result:JSONValue?
    var message="未连接；不会自动访问任何服务器"
    private(set) var busy=false
    var responseError:String?
    private(set) var responseID=UUID()
    private(set) var completedPath:String?
    @ObservationIgnored private var task:Task<Void,Never>?
    @ObservationIgnored private var networkTask:Task<(Data,URLResponse),Error>?
    @ObservationIgnored private var generation=UUID()
    @ObservationIgnored private var activePath:String?
    @ObservationIgnored private var session=URLSession(configuration:.ephemeral,delegate:NoRedirects(),delegateQueue:nil)

    /// No implicit account switching: callers disconnect before a new login ceremony.
    /// Options -> verify and owner proof ceremonies keep the same ephemeral cookies.
    func fetch(_ path:String,method:String="GET",body:[String:JSONValue]?=nil) async throws -> JSONValue {
        guard !busy else {throw GymError.invalidInput(NativeLocalization.string("已有请求进行中，请等待或取消"))}
        let request=try OpenGymServiceSession(server:endpoint,bearerToken:token).request(path:path,method:method,body:body)
        generation=UUID();let current=generation;let transport=session
        busy=true;activePath=path;completedPath=nil;responseError=nil;result=nil;message=NativeLocalization.string("请求中…")
        defer {if current==generation {busy=false;networkTask=nil;activePath=nil}}
        do {
            let operation=Task<(Data,URLResponse),Error> {
                try Task.checkCancellation()
                let (bytes,response)=try await transport.bytes(for:request)
                var data=Data()
                for try await byte in bytes {guard data.count<2*1024*1024 else{throw OpenGymServiceError.responseTooLarge};data.append(byte)}
                return (data,response)
            }
            networkTask=operation
            let (data,response)=try await withTaskCancellationHandler(operation:{try await operation.value},onCancel:{operation.cancel()})
            guard current==generation,!Task.isCancelled else {throw CancellationError()}
            guard let http=response as? HTTPURLResponse else{throw URLError(.badServerResponse)}
            let decoded=try OpenGymServiceSession.decodeResponse(data,status:http.statusCode)
            if ["/api/login/password","/api/register/password","/api/login/password-reset","/api/login/verify","/api/register/verify","/api/device-link/verify"].contains(path) {
                guard decoded.object?["user"]?.object?["id"]?.string != nil else{throw OpenGymServiceError.malformedResponse}
                token=decoded.object?["token"]?.string ?? ""
            }
            if path=="/api/me",let renewed=decoded.object?["token"]?.string {token=renewed}
            if path=="/api/pair/redeem" {token=try OpenGymServiceSession.pairing(from:decoded).token}
            if ["/api/logout","/api/logout/all"].contains(path){token="";session.invalidateAndCancel();session=URLSession(configuration:.ephemeral,delegate:NoRedirects(),delegateQueue:nil)}
            result=OpenGymServiceSession.redacted(decoded);completedPath=path;responseID=UUID();message=NativeLocalization.string("收到 \(String(describing: request.url?.host ?? NativeLocalization.lookup("服务器"))) 的响应；本地训练未同步")
            return decoded
        }catch {
            guard current==generation else{throw error}
            responseError=NativeLocalization.error(error);message=NativeLocalization.error(error);completedPath=path;responseID=UUID();throw error
        }
    }
    func request(_ path:String,method:String="GET",body:[String:JSONValue]?=nil) {
        guard !busy else{return}
        if ["/api/login/password","/api/register/password","/api/login/password-reset","/api/pair/redeem"].contains(path){disconnect()}
        task=Task {do {_ = try await fetch(path,method:method,body:body)}catch{if !Task.isCancelled {message=NativeLocalization.error(error);responseError=NativeLocalization.error(error)}}}
    }
    /// The manual /api/data push runs outside `fetch`, but shares its busy flag so the button
    /// stays disabled and the spinner shows while the read-back and conditional PUT are in flight.
    func beginPush(){guard !busy else{return};busy=true;responseError=nil;message=NativeLocalization.string("正在读取服务器版本并上传…")}
    func endPush(){busy=false}
    func cancelRequest(){generation=UUID();task?.cancel();networkTask?.cancel();task=nil;networkTask=nil;busy=false;completedPath=activePath;activePath=nil;responseError="请求已取消；已提交远端变更可能仍完成，请重新读取确认";message=responseError!;responseID=UUID()}
    func disconnect(){cancelRequest();session.invalidateAndCancel();session=URLSession(configuration:.ephemeral,delegate:NoRedirects(),delegateQueue:nil);token="";result=nil;message=NativeLocalization.string("本次连接已清除；已提交的远端变更请重新读取核查")}
}

/// URLSession-backed SyncTransport for explicit /api/data pushes. It overrides
/// ServerSync's localhost sentinel with the user's guarded HTTPS URL and refuses redirects.
private struct NativeSyncTransport: SyncTransport {
    let base: URL
    let bearer: String
    let session: URLSession
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        components.path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/data"
        if !components.path.hasPrefix("/") { components.path = "/" + components.path }
        guard let url = components.url else { throw ServerSyncError(status: 0, code: "invalid-server") }
        var routed = request
        routed.url = url
        for (field, value) in ServerSync.bearerHeaders(token: bearer) { routed.setValue(value, forHTTPHeaderField: field) }
        let (bytes, response) = try await session.data(for: routed)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (bytes, http)
    }
}

private final class NoRedirects:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void){completionHandler(nil)}
}
struct NativeGymPlace:Codable,Identifiable {let id:String;var name:String;var lat:Double;var lng:Double;var radius:Int;var text:String}
@MainActor
@Observable
final class NativeGymStore {
    private(set) var places:[NativeGymPlace]=[]
    var error:String?
    private(set) var ready=false
    @ObservationIgnored private var url:URL?
    private func validate(_ values:[NativeGymPlace]) throws {
        guard values.count<=20,Set(values.map(\.id)).count==values.count,values.allSatisfy({
            !$0.id.isEmpty && !$0.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.name.count<=60 && $0.text.count<=120 && $0.lat.isFinite && $0.lng.isFinite && (-90...90).contains($0.lat) && (-180...180).contains($0.lng) && (50...500).contains($0.radius)
        }) else {throw GymError.invalidInput(NativeLocalization.string("地点文件字段无效，原文件保持不变"))}
    }
    init(){do {
        var directory=URL.applicationSupportDirectory.appending(path: "OpenGymPrivatePlaces", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        var values=URLResourceValues();values.isExcludedFromBackup=true;try directory.setResourceValues(values)
        let file=directory.appending(path: "gyms.json");url=file
        if FileManager.default.fileExists(atPath:file.path){let size=try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0;guard size<=262144 else{throw GymError.invalidInput(NativeLocalization.string("地点文件过大"))};let bytes=try Data(contentsOf:file);guard bytes.count<=262144 else{throw GymError.invalidInput(NativeLocalization.string("地点文件过大"))};let decoded=try JSONDecoder().decode([NativeGymPlace].self,from:bytes);try validate(decoded);places=decoded}
        ready=true
    }catch{self.error=NativeLocalization.string("地点数据未读取，原文件不覆盖：\(String(describing: NativeLocalization.error(error)))")}}
    func save(_ next:[NativeGymPlace]){guard ready,let url else{return};do{try validate(next);let data=try JSONEncoder().encode(next);try data.write(to:url,options:.atomic);places=next;error=nil}catch{self.error=NativeLocalization.error(error)}}

}
private struct NativeGymSettings:View {
    @State private var places=NativeGymStore()
    @State private var adding=false
    @State private var pending:String?
    var body:some View {
        Form {
            Section {Text("地点只保存在本机独立文件，并标记排除设备备份；不写入训练 JSON。尚未注册地理围栏或通知，因此保存地点不会产生到达提醒。").font(.caption)}
            Section("已保存地点") {
                ForEach(places.places){gym in
                    NavigationLink {NativeGymPlaceEditor(places:places,original:gym)} label:{VStack(alignment:.leading){Text(gym.name).font(.headline);Text("\(gym.lat), \(gym.lng) · \(gym.radius) 米").font(.caption);Text(gym.text)}}
                    .swipeActions{Button("删除",role:.destructive){pending=gym.id}}
                }
                Button("添加地点 / 在地图选择"){adding=true}.disabled(!places.ready || places.places.count>=20)
            }
            if let error=places.error{Section{Text(error).foregroundStyle(.red)}}
        }.nativeNavigationTitle("健身房地点")
        .sheet(isPresented:$adding){NavigationStack{NativeGymPlaceEditor(places:places,original:nil)}}
        .confirmationDialog("删除这个地点？",isPresented:Binding(get:{pending != nil},set:{if !$0{pending=nil}})){Button("删除",role:.destructive){if let id=pending{places.save(places.places.filter{$0.id != id})};pending=nil};Button("取消",role:.cancel){pending=nil}}
    }
}

private struct NativeExternalImport:View {
    let store: TrainingStore
    @State private var source="openGym JSON"
    @State private var choosing=false
    @State private var pending:Data?
    @State private var summary=""
    @State private var csv:ExternalCSVPreview?
    @State private var csvMerge:CSVSemanticMerge?
    @State private var csvText:String?
    @State private var csvHeaders:[String]?
    @State private var confirm=false
    @State private var confirmCSV=false
    @State private var mapping=false
    @State private var jsonSummary:BackupImportSummary?
    @State private var error:String?
    var body:some View {Form {
        Section("来源") {Picker("备份来源",selection:$source){ForEach(["openGym JSON","Hevy CSV","Strong / FitNotes CSV","媒体 ZIP"],id:\.self){Text(LocalizedStringKey($0))}}.onChange(of:source){_,_ in clear()};Button("选择导出文件"){choosing=true}}
        if !summary.isEmpty {Section("导入预览"){Text(summary);if let csv {Text("字段：\(csv.headers.joined(separator:", "))");Text("动作：\(csv.exerciseNames.prefix(30).joined(separator:NativeLocalization.lookup("common.listSeparator")))");Text("预览前 5 行").font(.headline);ForEach(Array(csv.rows.prefix(5).enumerated()),id:\.offset){_,row in Text(row.joined(separator:" · ")).font(.caption)}}}}
        if let csvMerge {Section("可写入的 openGym CSV") {Text(csvMerge.summary).font(.caption);Button("预览后确认导入（事务性合并）"){confirmCSV=true}}}
        if csv != nil {Section {Button("查看字段映射与冲突预览"){mapping=true}}}
        if pending != nil {Section{Button("导入 JSON 并替换本地数据"){confirm=true}.disabled(store.backup?.active != nil)}}
        if let error {Section("尚未导入"){Text(error).foregroundStyle(.red)}}
        Section{Button("取消并清除预览",role:.cancel){clear()};Text("只有 openGym 自己表头的 CSV 可在预览、确认后按「已有日期优先」合并写入；第三方 CSV、Hevy API 与 Apple Health 仍只做只读预览，不会改写或猜测第三方列。媒体 ZIP 需受限媒体的安全解包，未启用。").font(.caption)}
    }.nativeNavigationTitle("外部数据导入")
    .fileImporter(isPresented:$choosing,allowedContentTypes:source=="openGym JSON" ? [.json] : source=="媒体 ZIP" ? [.zip] : [.commaSeparatedText,.plainText]) {result in clear();do {let url=try result.get();let scoped=url.startAccessingSecurityScopedResource();defer{if scoped{url.stopAccessingSecurityScopedResource()}};let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0;guard size<=10*1024*1024 else{throw GymError.invalidInput(NativeLocalization.string("文件超过 10 MiB 预览限制"))};let data=try Data(contentsOf:url);clear();if source=="openGym JSON" {let backup=try OpenGymBackup.decode(data);summary=NativeLocalization.string("\(String(describing: backup.workouts.count)) 条历史，\(String(describing: NativeLocalization.lookup(backup.active == nil ? "无" : "有")))进行中训练，单位 \(String(describing: backup.unit))。会替换，不合并。");jsonSummary=BackupImportSummary(incoming:backup,current:store.backup);pending=data}else if source=="媒体 ZIP" {guard data.starts(with:[0x50,0x4b]) else{throw GymError.invalidInput(NativeLocalization.string("不是 ZIP 文件"))};summary=NativeLocalization.string("已选择 ZIP，大小 \(String(describing: data.count)) 字节");error=NativeLocalization.string("尚未实现受限媒体的安全解包与重定位；文件未导入")}else{let preview=try ExternalCSVPreview.parse(data);csv=preview;summary=NativeLocalization.string("成功解析 \(String(describing: preview.rows.count)) 行、\(String(describing: preview.headers.count)) 列。未写入训练。");prepareCSV(data:data,preview:preview)}}catch{self.error=NativeLocalization.error(error)}}
    .sheet(isPresented:$confirm) {NavigationStack {if let jsonSummary {NativeJSONImportSummary(summary:jsonSummary,canImport:store.backup?.active == nil,onCancel:{confirm=false},onImport:{if let pending,store.perform({try $0.importBackup(pending)}) {confirm=false;clear();summary=NativeLocalization.string("备份已导入")}})}}}
    .sheet(isPresented:$confirmCSV) {NavigationStack {if let csvMerge {NativeCSVMergeConfirmation(summary:csvMerge.summary,onCancel:{confirmCSV=false},onImport:applyCSVMerge)}}}
    .sheet(isPresented:$mapping) {NavigationStack {if let csv {NativeCSVMappingPreview(preview:csv)}}}}

    /// Only an openGym-own-header file gets a semantic merge; `ExternalCSVPreview.parse` has
    /// already rejected hostile/malformed CSV. Any parse/merge failure leaves a read-only
    /// preview — third-party columns are never reinterpreted into training data.
    private func prepareCSV(data:Data,preview:ExternalCSVPreview) {
        guard let text=String(data:data,encoding:.utf8) else {error=NativeLocalization.string("CSV 不是有效 UTF-8，只做预览");return}
        csvText=text;csvHeaders=preview.headers
        if let merge=csvSemanticMerge(text:text,headers:preview.headers,raw:store.backup?.raw ?? [:],catalogue:CSVExportCatalogue.all) {
            csvMerge=merge
            error=nil
        }else{
            csvMerge=nil
            error=NativeLocalization.string("非 openGym 自己表头的 CSV（或无新增日期）只做预览，不会写入；动作与模式映射未猜测。")
        }
    }
    /// Recompute the merge against the *current* state at confirmation time, so a change made
    /// between preview and confirm is never overwritten by a stale merged document. The write
    /// is a single `perform` transaction that validates and persists before state becomes visible.
    private func applyCSVMerge() {
        guard let text=csvText,let headers=csvHeaders,
              let merge=csvSemanticMerge(text:text,headers:headers,raw:store.backup?.raw ?? [:],catalogue:CSVExportCatalogue.all) else {
            confirmCSV=false;csvMerge=nil;error=NativeLocalization.string("重新核对后没有可写入的合并结果，未改动本机数据。");return
        }
        if store.perform({try $0.replaceState(merge.merged)}) {
            confirmCSV=false;clear();summary=NativeLocalization.string("CSV 已按「已有日期优先」合并写入本机。")
        }else{
            confirmCSV=false
        }
    }
    private func clear(){pending=nil;csv=nil;csvMerge=nil;csvText=nil;csvHeaders=nil;jsonSummary=nil;summary="";error=nil}
}

/// Explicit confirmation before a state mutation: the user sees exactly what the semantic
/// merge will add, must acknowledge it is a one-way local write, then the transaction runs.
private struct NativeCSVMergeConfirmation:View {
    let summary:String
    let onCancel:()->Void
    let onImport:()->Void
    @State private var acknowledged=false
    var body:some View {Form {
        Section("合并内容") {Text(summary);Text("只新增本地没有的日期，已存在的日期不覆盖；写入在确认后一次性校验并保存。").font(.caption)}
        Section("确认") {
            Toggle("我已导出旧备份，理解这是本机一次性写入",isOn:$acknowledged)
            Button("确认合并写入本机",role:.destructive,action:onImport).disabled(!acknowledged)
        }
    }.nativeNavigationTitle("确认 CSV 导入").toolbar {ToolbarItem(placement:.cancellationAction){Button("取消",action:onCancel)}}}
}


private struct NativeJSONImportSummary:View {
    let summary:BackupImportSummary
    let canImport:Bool
    let onCancel:()->Void
    let onImport:()->Void
    @State private var acknowledged=false
    var body:some View {Form {
        Section("文件内容") {
            LabeledContent("历史训练",value:String(summary.workouts));LabeledContent("历史组 / 已完成",value:"\(summary.sets) / \(summary.completedSets)")
            LabeledContent("计划 / 自定义动作",value:"\(summary.routines) / \(summary.customExercises)")
            LabeledContent("体重 / 围度记录",value:"\(summary.bodyweight) / \(summary.measurements)")
            LabeledContent("单位",value:summary.unit);LabeledContent("进行中的训练",value:NativeLocalization.lookup(summary.hasActive ? "有，将恢复" : "无"))
            Text(NativeLocalization.lookup(summary.dateRange))
            if summary.invalidDates>0 {Text("\(summary.invalidDates) 条历史没有有效 YYYY-MM-DD 日期，不计入日期范围；记录会原样保留。").foregroundStyle(.orange)}
        }
        Section("替换冲突，不是合并") {
            LabeledContent("与本地相同的历史 ID",value:String(summary.matchingIDs))
            LabeledContent("本地独有、将被移除的历史",value:String(summary.removedIDs))
            LabeledContent("与本地重叠的日期",value:String(summary.matchingDates))
            Text("整份本地数据及设置将被文件替换；相同 ID 不作字段合并，相同日期不代表重复训练。列表数字只是记录数，不代表额外字段已经校验或功能均已移植。")
            Toggle("我已导出旧备份，理解替换不可撤销",isOn:$acknowledged)
            if !canImport {Text("当前有进行中的训练，请先结束或取消，再重新预览。").foregroundStyle(.orange)}
            Button("确认替换本地数据",role:.destructive,action:onImport).disabled(!acknowledged || !canImport)
        }
    }.nativeNavigationTitle("JSON 导入摘要").toolbar {ToolbarItem(placement:.cancellationAction){Button("取消",action:onCancel)}}}
}

private struct NativeCSVMappingPreview:View {
    let preview:ExternalCSVPreview
    @Environment(\.dismiss) private var dismiss
    var body:some View {List {
        Section("只读统计") {
            LabeledContent("数据行",value:String(preview.rows.count));LabeledContent("完全相同的重复行",value:String(preview.duplicateRowCount))
            LabeledContent("空白行",value:String(preview.emptyRowCount));LabeledContent("数字检查异常行",value:String(preview.numericIssueCount))
            Text("重复行可能是合法的相同训练组，未删除。数字检查仅检查已识别字段是否有限、非负且不超过 1,000,000，不是完整业务校验。日期与时区未解析，不能据行数推断训练数或日期冲突。")
        }
        Section("表头建议映射（未提交）") {
            ForEach(preview.fieldMapping) {field in VStack(alignment:.leading) {LabeledContent(nativeServiceField(field.field),value:field.column ?? NativeLocalization.lookup("未找到"))
                if !field.samples.isEmpty {Text(field.samples.joined(separator:" · ")).font(.caption).lineLimit(3)}
            }}
        }
        Section("第三方 CSV 仍只读预览") {
            Text("此页是字段建议，不是导入。第三方文件的动作名称不是稳定 ID；上游 Hevy API 使用 exercise_template_id，不以本地化标题匹配。动作目录映射、单位换算、日期/时区、复杂组校验未对本页启用，未映射字段不会被忽略后悄悄写入。")
            Text("只有 openGym 自己表头的 CSV 可在上一页预览、确认后按「已有日期优先」合并写入；本页的请求不联网、不请求 API key，也不写入任何训练数据。")
            Text("只支持 UTF-8、逗号分隔 CSV，最多 10 MiB / 100,000 数据行；分号/制表符格式需先转换。")
        }
    }.nativeNavigationTitle("映射与冲突预览").toolbar {ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}}}}
}


private enum NativeInventoryKind {case plates,dumbbells,bars
    var key:String {switch self {case .plates:return "plates";case .dumbbells:return "dumbbells";case .bars:return "barDefaults"}}
    var title:String {switch self {case .plates:return "杠铃片库存";case .dumbbells:return "哑铃库存";case .bars:return "空杆默认重量"}}
}
private struct NativeInventoryEditor:View {
    let store: TrainingStore
    let kind:NativeInventoryKind
    @Environment(\.dismiss) private var dismiss
    @State private var fields:[String:String]=[:]
    @State private var bells=""
    @State private var none=false
    @State private var extra=""
    @State private var unit="kg"
    @State private var error:String?
    @State private var loaded=false
    @State private var confirm=false
    @State private var reset=false
    @State private var restore=false
    private let barTypes=["barbell","olympic barbell","ez barbell","trap bar","smith machine"]
    private var plateSizes:[Double] {unit=="lb" ? [45,35,25,15,10,5,2.5,1.25,1,0.5] : [25,20,15,10,5,2.5,2,1.5,1.25,1,0.5]}
    private var barDefaults:[String:Double] {Dictionary(uniqueKeysWithValues:zip(barTypes,unit=="lb" ? [45,45,25,55,20] : [20,20,10,25,9]))}
    private func key(_ n:Double)->String {n.rounded()==n ? String(Int(n)) : String(n)}
    private var rows:[String] {kind == .bars ? barTypes : fields.keys.sorted{(Double($0) ?? 0)>(Double($1) ?? 0)}}
    var body:some View {Form {
        Section {Text("单位：\(unit)");Text("这是未保存的草稿。保存仅替换本单位已知库存字段；其他单位及未知字段保留。返回/取消不会保存。").font(.caption)}
        if kind == .dumbbells {
            Section("每只哑铃的重量") {Toggle("我没有哑铃（所有单位）",isOn:$none);TextField("逗号分隔重量",text:$bells).keyboardType(.numbersAndPunctuation)
                Button(LocalizedStringKey(unit=="lb" ? "采用上游预设：5–100 lb，每 5 lb" : "采用上游预设：2–50 kg，每 2 kg")){restore=true}
                Button("清空库存限制（不是没有哑铃）",role:.destructive){reset=true}
                Text("空列表表示未指定库存，可使用任意重量；‘没有哑铃’是独立 none.on 开关，不删除已有规格。").font(.caption)
            }
        } else {
            Section(LocalizedStringKey(kind == .plates ? "每个规格的对数（1 对 = 2 片）" : "每种杠铃的默认重量")) {
                ForEach(rows,id:\.self) {id in HStack {Text(kind == .plates ? id+" "+unit : NativeLocalization.taxonomy(id));Spacer();TextField("数值",text:Binding(get:{fields[id] ?? ""},set:{fields[id]=$0})).multilineTextAlignment(.trailing).keyboardType(kind == .plates ? .numberPad : .decimalPad)}}
                if kind == .plates {HStack {TextField("添加其他片重",text:$extra).keyboardType(.decimalPad);Button("添加规格"){guard let n=Double(extra),n.isFinite,n>0,n<=1000 else{error=NativeLocalization.string("片重需大于 0 且不超过 1000");return};if fields[key(n)]==nil {fields[key(n)]="0"};extra=""}}}
                Button("恢复上游标准",role:.destructive){reset=true}
                Text(LocalizedStringKey(kind == .plates ? "标准库存常用规格每种 6 对；不常用规格为 0。0 对明确表示没有此规格。恢复标准在保存后清除数字规格覆盖。" : "输入 0 或标准重量会清除该类覆盖，恢复内置默认；不是每动作的‘无杆’覆盖。")).font(.caption)
            }
        }
        if let error {Section("未保存"){Text(error).foregroundStyle(.red)}}
        Section {Button("保存库存草稿"){confirm=true}.disabled(!loaded);Button("取消",role:.cancel){dismiss()}}
    }.nativeNavigationTitle(kind.title).onAppear{if !loaded {load()}}
    .confirmationDialog("保存并替换本单位库存？",isPresented:$confirm){Button("保存",role:.destructive){save()};Button("取消",role:.cancel){}} message:{Text("历史记录不变；其他单位和未知字段保留。")}
    .confirmationDialog("用标准值替换当前草稿？",isPresented:$reset){Button("替换草稿",role:.destructive){standard()};Button("取消",role:.cancel){}} message:{Text("仍需点击保存才会写入。")}
    .confirmationDialog("用上游哑铃预设替换草稿？",isPresented:$restore){Button("使用预设"){bells=stride(from:unit=="lb" ? 5.0 : 2.0,through:unit=="lb" ? 100.0 : 50.0,by:unit=="lb" ? 5.0 : 2.0).map{key($0)}.joined(separator:", ")};Button("取消",role:.cancel){}}
    }
    @State private var standardPlates=false
    private func load() {
        unit=store.backup?.unit ?? "kg"
        let raw=store.backup?.raw[kind.key]
        guard raw==nil || raw?.object != nil else{error=NativeLocalization.string("现有库存不是对象，拒绝覆盖；请先导出检查");return}
        let own=raw?.object?[unit]
        guard own==nil || own?.object != nil else{error=NativeLocalization.string("本单位库存不是对象，拒绝覆盖");return}
        let object=own?.object ?? [:]
        if kind == .bars {guard barTypes.allSatisfy({object[$0]==nil || object[$0]?.number != nil}) else{error=NativeLocalization.string("空杆覆盖含非数字值，拒绝覆盖");return};fields=Dictionary(uniqueKeysWithValues:barTypes.map{($0,String(object[$0]?.number ?? barDefaults[$0]!))})}
        else if kind == .dumbbells {guard raw?.object?["none"]==nil || raw?.object?["none"]?.object != nil else{error=NativeLocalization.string("没有哑铃设置格式无效，拒绝覆盖");return};let noValue=raw?.object?["none"]?.object?["on"];guard noValue==nil || noValue?.bool != nil else{error=NativeLocalization.string("没有哑铃开关不是布尔值，拒绝覆盖");return};guard object["weights"]==nil || object["weights"]?.array?.allSatisfy({$0.number != nil}) == true else{error=NativeLocalization.string("哑铃列表含无效值，拒绝覆盖");return};bells=(object["weights"]?.array ?? []).compactMap(\.number).map{String($0)}.joined(separator:", ");none=raw?.object?["none"]?.object?["on"]?.bool == true}
        else {let numeric=object.filter{Double($0.key).map{$0.isFinite && $0>0} == true};if numeric.isEmpty {standard()}else{fields=numeric.mapValues{$0.number.map{String($0)} ?? "无效值"};for n in plateSizes where fields[key(n)]==nil {fields[key(n)]="0"}}}
        loaded=true
    }
    private func standard() {
        if kind == .dumbbells {bells=""}else if kind == .bars {fields=barDefaults.mapValues{String($0)}}else{let uncommon:Set<Double>=unit=="lb" ? [15,1.25,1,0.5] : [2,1.5,1,0.5];fields=Dictionary(uniqueKeysWithValues:plateSizes.map{(key($0),uncommon.contains($0) ? "0" : "6")});standardPlates=true}
    }
    private func save() {
        guard unit==store.backup?.unit else{error=NativeLocalization.string("单位已变化，请取消后重新打开");return}
        var all=store.backup?.raw[kind.key]?.object ?? [:],object=all[unit]?.object ?? [:]
        let stamp=JSONValue.number(Date().timeIntervalSince1970*1000)
        if kind == .dumbbells {
            let tokens=bells.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? [] : bells.split(separator:",",omittingEmptySubsequences:false).map{$0.trimmingCharacters(in:.whitespaces)}
            let values=tokens.compactMap(Double.init);guard values.count==tokens.count,values.allSatisfy({$0.isFinite && $0>0 && $0<10000}) else{error=NativeLocalization.string("规格必须全部有效，0 < 重量 < 10000；不能含空项");return}
            let normalized=Set(values.map{($0*1000).rounded()/1000}).sorted();guard normalized.allSatisfy({$0>0 && $0<10000}) else{error=NativeLocalization.string("规格保留三位小数后必须仍在有效范围内");return};object["weights"] = .array(normalized.map(JSONValue.number));object["_ts"]=stamp
            var no=all["none"]?.object ?? [:];no["on"] = .bool(none);no["_ts"]=stamp;all["none"] = .object(no)
        } else if kind == .bars {
            for id in barTypes {guard let n=Double(fields[id] ?? ""),n.isFinite,n>=0,n<=500 else{error=NativeLocalization.string("所有空杆重量须为 0–500");return};let rounded=(n*100).rounded()/100;if rounded==0 || rounded==barDefaults[id] {object.removeValue(forKey:id)}else{object[id] = .number(rounded)}}
        } else {
            for (id,text) in fields {guard let n=Double(text),n.isFinite,n>=0,n<=1000,n.rounded()==n else{error=NativeLocalization.string("所有数量必须为 0–1000 的整数对数");return};object[id] = .number(n)}
            if standardPlates && fields==Dictionary(uniqueKeysWithValues:plateSizes.map{(key($0),(unit=="lb" ? Set<Double>([15,1.25,1,0.5]) : Set<Double>([2,1.5,1,0.5])).contains($0) ? "0" : "6")} ) {for id in Array(object.keys) where Double(id).map({$0.isFinite && $0>0}) == true {object.removeValue(forKey:id)}}
            object["_ts"]=stamp
        }
        all[unit] = .object(object)
        if store.perform({try $0.setValue(key:kind.key,value:.object(all))}) {dismiss()}
    }
}
