// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import OpenGymCore

/// Present as a sheet from .onOpenURL after DeviceLinkRoute.parse(url).
/// The root must clear its optional route when this sheet dismisses. Do not persist or log the URL.
struct NativeAccountLinkView: View {
    let route: DeviceLinkRoute
    @ObservedObject var store: TrainingStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmed = false
    @State private var revealCode = false
    var body: some View {
        NavigationStack {
            if confirmed {
                NativeAccountView(store: store, prefill: route)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭链接") { dismiss() } } }
            } else {
                Form {
                    Section("核实设备链接") {
                        Label("尚未联网或登录", systemImage: "network.slash").foregroundStyle(.secondary)
                        LabeledContent("目标服务器") { Text(route.server).textSelection(.enabled) }
                        LabeledContent("一次设备码", value: revealCode ? route.code : "••••-••••-" + String(route.code.suffix(4)))
                        Toggle("显示完整设备码", isOn: $revealCode)
                        Text("仅在你认识并信任此服务器、且这确实是你的账户设备码时继续。链接可能由别人生成；代码格式正确不代表身份可信或未过期。")
                        Button("确认服务器和代码，仅预填账户页") { confirmed = true; revealCode = false }
                        Button("取消并关闭", role: .cancel) { revealCode = false; dismiss() }
                    }
                    Section("随后仍需主动确认") {
                        Text("继续仅新建独立账户页并预填，不替换其他页面的已登录会话。你需要再次点击“验证一次码并准备新通行密钥”，核实服务器返回的账户，再进行系统认证。")
                        Text("Universal Links 需要工程 Associated Domains、服务器 AASA 和路由配置；此 Linux 开发环境尚未验证 iOS 链接唤起。不会为适配链接自动扩大域名权限。").font(.caption).foregroundStyle(.secondary)
                    }
                }.navigationTitle("设备登录链接")
            }
        }
    }
}
