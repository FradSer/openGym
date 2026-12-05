// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import OpenGymCore

struct NativeRootView: View {
    @Environment(TrainingStore.self) private var store
    @State private var pendingLink:DeviceLinkRoute?
    @State private var linkSheet:DeviceLinkRoute?
    @State private var linkError:String?
    var body: some View {
        Group {
            if store.ready, let backup=store.backup, OnboardingPolicy.shouldPresent(backup) {
                NativeFirstRunView(store:store)
            } else { TrainingHome() }
        }
        .onOpenURL {url in
            guard pendingLink==nil,linkSheet==nil else{linkError="已有设备链接等待处理，未替换当前流程。";return}
            do{pendingLink=try DeviceLinkRoute.parse(url);linkError=nil}catch{linkError="设备链接格式无效或不受支持，未连接服务器。"}
        }
        .overlay(alignment:.top) {
            if pendingLink != nil || linkError != nil {
                VStack(alignment:.leading,spacing:8) {
                    if pendingLink != nil {
                        Text("收到设备连接链接。不会自动登录；先完成或取消当前操作，再打开核对。")
                        NativeActionRow {
                            Button {linkSheet=pendingLink;pendingLink=nil} label: {Text("打开并核对").nativeActionTarget()}
                            Button(role:.cancel) {pendingLink=nil} label: {Text("丢弃").nativeActionTarget()}
                        }
                    }
                    if let linkError {Text(LocalizedStringKey(linkError));Button {self.linkError=nil} label: {Text("关闭提示").nativeActionTarget()}}
                }.font(.callout).padding().background(.regularMaterial,in:RoundedRectangle(cornerRadius:12)).padding()
            }
        }
        .sheet(item:$linkSheet,onDismiss:{linkSheet=nil}){route in NativeAccountLinkView(route:route,store:store)}
    }
}

struct NativeFirstRunView: View {
    let store: TrainingStore
    @State private var step=0
    @State private var mode="local"
    private let titles=["欢迎","数据方式","权限可选","准备好了"]
    var body:some View {
        NavigationStack {
            Form {
                Section {
                    ProgressView(value:Double(step+1),total:Double(titles.count))
                    Text(LocalizedStringKey(titles[step])).font(.largeTitle.bold())
                }
                if step==0 {
                    Section {
                        Label("openGym 原生版",systemImage:"figure.strengthtraining.traditional").font(.title2)
                        Text("训练、计划和记录在本机保存。这里是SwiftUI重构工程，未完成Apple平台验收，不会自动登录或上传资料。")
                        if let backup=store.backup,!backup.workouts.isEmpty || backup.active != nil {
                            Text("检测到已有记录：\(backup.workouts.count) 次历史。入门不会清空数据。")
                        }
                    }
                } else if step==1 {
                    Section("选择使用方式") {
                        Picker("方式",selection:$mode) {
                            Text("仅本机").tag("local")
                            Text("导入已有备份").tag("import")
                            Text("连接自己的服务器").tag("server")
                        }.pickerStyle(.inline)
                        if mode=="local" {
                            Text("无需账号。可随时在设置中导出备份；没有自动云同步。")
                        } else if mode=="import" {
                            NavigationLink("选择、验证并导入备份"){NativeDataSettings(store:store)}
                            Text("导入由你明确选择并确认；不是合并，进行中的训练会阻止替换。未导入也可返回本机模式。")
                        } else {
                            NavigationLink("账户与服务器设置"){NativeAccountView(store:store)}
                            Text("仅你主动连接时发请求。登录凭据不保存到训练备份，当前重构没有自动训练同步。")
                        }
                    }
                } else if step==2 {
                    Section("不授权也可记训练") {
                        NavigationLink("查看通知、手表、健康和定位权限"){NativePlatformSettings()}
                        Text("所有权限从独立按钮触发，可拒绝或跳过。未实现的后台能力会如实显示，不会因完成入门而启用。")
                        Label("相机仅在扫描会员卡时请求",systemImage:"camera")
                        Label("相册只接收你主动选择的照片",systemImage:"photo")
                    }
                } else {
                    Section {
                        Text("你的记录仍在本机；以后可从设置重新查看数据、账户和权限。")
                        Button("进入训练"){finish()}
                            .modifier(NativePrimaryButtonStyle())
                    }
                }
                if let error=store.error { Section("未完成"){Text(error).foregroundStyle(.red)} }
            }
            .nativeNavigationTitle("开始使用")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    if step>0 { Button("上一步"){step-=1} }
                    else { Button("跳过入门"){mode="local";finish()} }
                }
                ToolbarItem(placement:.confirmationAction) {
                    if step<titles.count-1 {Button("下一步"){step+=1}}
                }
            }
        }.interactiveDismissDisabled()
    }
    private func finish() {
        _ = store.perform { repo in try repo.applyProfileFields(OnboardingPolicy.completionFields(mode:mode)) }
    }
}
