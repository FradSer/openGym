// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import AuthenticationServices
import OpenGymCore

/// Only user initiated platform requests; cancellation invalidates callbacks before closing the sheet.
@MainActor final class NativePasskeyController: NSObject, ObservableObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var controller: ASAuthorizationController?
    private var anchor: UIWindow?
    private var completion: ((Result<JSONValue, Error>) -> Void)?
    func begin(_ challenge: PasskeyChallenge, completion: @escaping (Result<JSONValue, Error>) -> Void) throws {
        cancel(); try challenge.checkFresh()
        try challenge.checkPlatformSupport()
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).first(where: \.isKeyWindow) else { throw PasskeyContractError.malformed }
        anchor = window
        let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: challenge.relyingParty)
        let preference: ASAuthorizationPublicKeyCredentialUserVerificationPreference = challenge.verification == "required" ? .required : challenge.verification == "discouraged" ? .discouraged : .preferred
        let request: ASAuthorizationRequest
        if let userID = challenge.userID, let username = challenge.username {
            let registration = provider.createCredentialRegistrationRequest(challenge: challenge.challenge, name: username, userID: userID)
            registration.userVerificationPreference = preference
            registration.attestationPreference = .none
            // Non-empty exclusions are rejected before opening the system sheet; never silently drop them.
            request = registration
        } else {
            let assertion = provider.createCredentialAssertionRequest(challenge: challenge.challenge)
            assertion.allowedCredentials = challenge.allowedIDs.map { ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0) }
            assertion.userVerificationPreference = preference; request = assertion
        }
        self.completion = completion
        let controller = ASAuthorizationController(authorizationRequests: [request]); self.controller = controller
        controller.delegate = self; controller.presentationContextProvider = self; controller.performRequests()
    }
    func cancel() { let old = controller; controller = nil; completion = nil; anchor = nil; old?.cancel() }
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor { anchor ?? UIWindow() }
    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard self.controller === controller else { return }
        do {
            let payload: JSONValue
            if let credential = authorization.credential as? ASAuthorizationPlatformPublicKeyCredentialRegistration {
                payload = try PasskeyChallenge.credential(id: credential.credentialID, clientData: credential.rawClientDataJSON, attestation: credential.rawAttestationObject)
            } else if let credential = authorization.credential as? ASAuthorizationPlatformPublicKeyCredentialAssertion {
                payload = try PasskeyChallenge.credential(id: credential.credentialID, clientData: credential.rawClientDataJSON, authenticatorData: credential.rawAuthenticatorData, signature: credential.signature, userHandle: credential.userID)
            } else { throw PasskeyContractError.malformed }
            finish(.success(payload))
        } catch { finish(.failure(error)) }
    }
    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        guard self.controller === controller else { return }; finish(.failure(error))
    }
    private func finish(_ result: Result<JSONValue, Error>) { let callback = completion; completion = nil; controller = nil; anchor = nil; callback?(result) }
}

private struct AccountAction {
    var path: String
    var method = "POST"
    var body: [String: JSONValue] = [:]
    var title: String
}
private struct AccountCeremony {
    var challenge: PasskeyChallenge
    var action: AccountAction
}

struct NativeAccountView: View {
    let store: TrainingStore
    @State private var server = NativeServerSession()
    @StateObject private var authenticator = NativePasskeyController()
    @State private var name = ""
    @State private var password = ""
    @State private var invite = ""
    @State private var email = ""
    @State private var nextPassword = ""
    @State private var currentPassword = ""
    @State private var deviceCode = ""
    @State private var pairingCode = ""
    @State private var resetCode = ""
    @State private var passkeyName = ""
    @State private var deleteName = ""
    @State private var usePasskeyProof = true
    @State private var user: [String: JSONValue]?
    @State private var passkeys: [AccountPasskey] = []
    @State private var lastWayIn = true
    @State private var passwordAvailable = false
    @State private var ceremony: AccountCeremony?
    @State private var pending: AccountAction?
    @State private var status = "未连接；仅在点击操作后访问指定服务器。"
    @State private var issuedCode = ""
    @State private var issuedExpiry = ""
    @State private var working = false
    @State private var epoch = UUID()
    @State private var task: Task<Void, Never>?
    // SwiftUI State/StateObject initializers apply once per view identity; a later incoming link
    // cannot overwrite an existing account session. The wrapper requires confirmation first.
    init(store: TrainingStore, prefill: DeviceLinkRoute? = nil) {
        self.store = store
        let session = NativeServerSession()
        session.endpoint = prefill?.server ?? ""
        _server = State(initialValue: session)
        _deviceCode = State(initialValue: prefill?.code ?? "")
    }
    var body: some View {
        Form {
            Section("服务器与会话") {
                TextField("https://your-server.example", text: $server.endpoint).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                Text("此页面使用独立、仅内存会话。关闭后不自动同步训练，也不保存密码或令牌。后台拒绝时不会假装已登录。").font(.caption).foregroundStyle(.secondary)
                if working { ProgressView("处理中") }
                Text(NativeLocalization.lookup(status)).font(.footnote).textSelection(.enabled)
                Button("取消当前流程", role: .cancel) { cancel() }.disabled(!working && ceremony == nil)
                Button("断开并清除本次会话", role: .destructive) { disconnect() }
            }
            if let user {
                Section("账户资料") {
                    LabeledContent("账户", value: user["name"]?.string ?? NativeLocalization.lookup("未提供名称"))
                    LabeledContent("账户 ID", value: user["id"]?.string ?? NativeLocalization.lookup("未知"))
                    LabeledContent("角色", value: NativeLocalization.lookup(user["admin"]?.bool == true ? "管理员" : "用户"))
                    Button("重新读取身份与通行密钥") { loadAccount() }
                    if user["admin"]?.bool == true { NavigationLink("管理用户与服务") { NativeAdminView(server: server) } }
                }
                securitySection
                passkeySection
                Section("为另一设备生成通行密钥登录码") {
                    Text("一次码可为此账户添加通行密钥。仅在你控制的设备输入，通常 10 分钟过期；不能当训练数据同步。").font(.caption)
                    Button("验证身份并生成一次码") { confirm(AccountAction(path: "/api/account/device-link", title: "生成设备登录码")) }
                    Button("生成原生 App 配对码（5 分钟）") { confirm(AccountAction(path: "/api/pair/create", title: "生成原生 App 配对码")) }
                    if !issuedCode.isEmpty { Text(issuedCode).font(.title.monospaced()).textSelection(.enabled); Text(issuedExpiry).font(.caption) }
                }
                Section("退出与删除") {
                    Button("退出此会话") { submit(AccountAction(path: "/api/logout", title: "退出")) }
                    Button("退出所有设备", role: .destructive) { confirm(AccountAction(path: "/api/logout/all", title: "退出所有设备")) }
                    TextField("输入账户名称以删除服务器账户", text: $deleteName)
                    Button("永久删除服务器账户", role: .destructive) { confirm(AccountAction(path: "/api/account/delete", body: ["name": .string(deleteName)], title: "永久删除服务器账户及其远端数据（本地训练保留）")) }.disabled(deleteName != user["name"]?.string)
                }
            } else { signInSection }
            if let ceremony {
                Section("通行密钥请求已准备") {
                    LabeledContent("服务", value: ceremony.challenge.relyingParty)
                    if let username = ceremony.challenge.username { LabeledContent("将添加到", value: username) }
                    Text("此请求 4 分钟内有效。请核实服务和账户，再打开系统认证。").font(.caption)
                    Button(LocalizedStringKey(ceremony.challenge.registration ? "在系统中创建通行密钥" : "使用系统通行密钥")) { authorize(ceremony) }
                }
            }
            Section("原生认证配置") {
                Text("需在 iOS 工程添加 Associated Domains：webcredentials:服务器域名，并由服务器发布匹配应用标识的 AASA。WebAuthn 的 RP 和 ORIGIN 也必须接受原生请求；配置缺失会由系统或服务器拒绝。这里不使用 WebView，也不自动绕过服务器来源校验。")
                Text("当前平台密钥适配器不提供浏览器 excludeCredentials 参数；若服务器要求排除已有密钥，会明确拒绝而不丢弃该约束。硬件安全钥匙、跨设备浏览器 QR 认证暂不在此原生平台密钥流程内。Apple 编译和设备认证尚待验证。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .nativeNavigationTitle("账户与通行密钥")
        .confirmationDialog(LocalizedStringKey(pending?.title ?? "确认操作"), isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible) {
            if let action = pending { Button("确认继续", role: action.path.contains("delete") || action.method == "DELETE" ? .destructive : nil) { pending = nil; proveThenSubmit(action) } }
            Button("取消", role: .cancel) { pending = nil }
        } message: { Text("将修改指定服务器上的账户。请求结果不确定时先重新读取，不要盲目重试。") }
        .onChange(of: server.endpoint) { _, _ in disconnect() }
        .onDisappear { cancel() }
    }
    private var signInSection: some View {
        Group {
            Section("登录或注册") {
                TextField("账户名称", text: $name).textInputAutocapitalization(.never)
                SecureField("密码", text: $password)
                TextField("注册邀请码（如需要）", text: $invite).textInputAutocapitalization(.characters)
                TextField("注册邮箱（可选）", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                Button("使用密码登录") { startPassword(register: false) }.disabled(name.isEmpty || password.isEmpty || working)
                Button("使用密码注册") { startPassword(register: true) }.disabled(name.isEmpty || password.isEmpty || working)
                Button("使用通行密钥登录") { startCeremony(path: "/api/login/options", body: [:], registration: false, verify: AccountAction(path: "/api/login/verify", title: "登录"), bootstrap: true) }.disabled(working)
                Button("创建通行密钥账户") { startCeremony(path: "/api/register/options", body: ["name": .string(name), "code": .string(invite)], registration: true, verify: AccountAction(path: "/api/register/verify", title: "注册"), bootstrap: true) }.disabled(name.isEmpty || working)
            }
            Section("密码恢复") {
                TextField("管理员提供的一次恢复码", text: $resetCode).textInputAutocapitalization(.characters)
                SecureField("恢复后使用的新密码", text: $nextPassword)
                Button("用恢复码重设密码并登录") {
                    guard !working else { return }; invalidateCeremony(); server.disconnect(); user = nil
                    let body: [String: JSONValue] = ["name": .string(name), "code": .string(resetCode), "next": .string(nextPassword)]
                    nextPassword = ""; resetCode = ""
                    submit(AccountAction(path: "/api/login/password-reset", body: body, title: "密码恢复"))
                }.disabled(name.isEmpty || resetCode.isEmpty || nextPassword.isEmpty || working)
            }
            Section("原生 App 配对") {
                Text("输入已登录设备生成的 5 分钟配对码；与下面的通行密钥一次码不同。兑换会建立仅内存会话，不导入远端训练。").font(.caption)
                TextField("App 配对码", text: $pairingCode).textInputAutocapitalization(.characters)
                Button("兑换并登录此 App") {
                    guard !working else { return }; invalidateCeremony(); server.disconnect(); user = nil
                    let body: [String: JSONValue] = ["code": .string(pairingCode)]; pairingCode = ""
                    submit(AccountAction(path: "/api/pair/redeem", body: body, title: "App 配对"))
                }.disabled(pairingCode.isEmpty || working)
            }
            Section("已有设备的一次登录码") {
                TextField("一次码", text: $deviceCode).textInputAutocapitalization(.characters).autocorrectionDisabled()
                Button("验证一次码并准备新通行密钥") { startCeremony(path: "/api/device-link/options", body: ["code": .string(deviceCode)], registration: true, verify: AccountAction(path: "/api/device-link/verify", body: ["code": .string(deviceCode)], title: "为此设备创建密钥"), bootstrap: true) }.disabled(deviceCode.isEmpty || working)
            }
        }
    }
    private var securitySection: some View {
        Section("账户安全 · 每次变更重新验证") {
            Toggle("用通行密钥确认身份", isOn: $usePasskeyProof)
            if !usePasskeyProof { SecureField("当前密码", text: $currentPassword); if !passwordAvailable { Text("服务器未确认此账户可用密码验证；请改用通行密钥。").font(.caption) } }
            TextField("邮箱", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never)
            Button("保存邮箱") { confirm(AccountAction(path: "/api/account/email", body: ["email": .string(email)], title: "保存账户邮箱")) }
            Button("移除邮箱", role: .destructive) { confirm(AccountAction(path: "/api/account/email", method: "DELETE", title: "移除账户邮箱")) }
            SecureField("新密码", text: $nextPassword)
            Button("设置或更改密码") { confirm(AccountAction(path: "/api/account/password", body: ["next": .string(nextPassword)], title: "设置新密码")) }.disabled(nextPassword.isEmpty)
            Button("移除密码", role: .destructive) { confirm(AccountAction(path: "/api/account/password", method: "DELETE", title: "移除密码（必须保留其他登录方式）")) }
        }
    }
    private var passkeySection: some View {
        Section("通行密钥") {
            if passkeys.isEmpty { Text("尚未读取到密钥。可重新读取账户信息。").foregroundStyle(.secondary) }
            ForEach(passkeys) { key in
                VStack(alignment: .leading) {
                    Text(key.name).font(.headline)
                    if let created = key.created { Text("添加：\(created)").font(.caption) }
                    if let used = key.lastUsed { Text("最近使用：\(used)").font(.caption) }
                    Button("使用下方名称重命名") { submit(AccountAction(path: "/api/account/passkeys/rename", body: ["id": .string(key.id), "name": .string(passkeyName)], title: "重命名通行密钥")) }.disabled(passkeyName.isEmpty)
                    Button("删除此密钥", role: .destructive) {
                        var query = URLComponents(); query.queryItems = [URLQueryItem(name: "id", value: key.id)]
                        confirm(AccountAction(path: "/api/account/passkeys?" + (query.percentEncodedQuery ?? ""), method: "DELETE", title: "删除 \(key.name)；已登录会话不会因此退出"))
                    }.disabled(lastWayIn)
                }
            }
            TextField("新密钥名称 / 要重命名为", text: $passkeyName)
            if lastWayIn { Text("唯一登录方式不能删除；服务器会再次校验。").font(.caption) }
            Button("验证身份并添加密钥") { confirm(AccountAction(path: "/api/account/passkeys/options", title: "添加通行密钥")) }
        }
    }
    private func cancel() { epoch = UUID(); task?.cancel(); authenticator.cancel(); server.cancelRequest(); ceremony = nil; working = false; password = ""; currentPassword = ""; nextPassword = ""; resetCode = ""; deviceCode = ""; pairingCode = ""; status = NativeLocalization.string("已取消本地流程；已发出的远端请求可能仍生效，请先核查。") }
    private func disconnect() { cancel(); server.disconnect(); user = nil; passkeys = []; issuedCode = ""; issuedExpiry = ""; status = NativeLocalization.string("会话已清除；本地训练未更改。") }
    private func run(_ operation: @escaping () async throws -> Void) {
        guard !working else { return }; working = true; let stamp = epoch
        task = Task { do { try await operation() } catch { if stamp == epoch { status = NativeLocalization.error(error) } }; if stamp == epoch { working = false } }
    }
    private func startPassword(register: Bool) {
        guard !working else { return }; invalidateCeremony(); server.disconnect(); user = nil; passkeys = []
        var body: [String: JSONValue] = ["name": .string(name), "password": .string(password)]
        if register { body["code"] = .string(invite); if !email.isEmpty { body["email"] = .string(email) } }
        password = ""; submit(AccountAction(path: register ? "/api/register/password" : "/api/login/password", body: body, title: "账户认证"))
    }
    private func loadAccount() { run { let me = try await server.fetch("/api/me"); try Task.checkCancellation(); guard let identity = me.object?["user"]?.object, let id = identity["id"]?.string, !id.isEmpty else { throw PasskeyContractError.malformed }; user = identity; let list = try await server.fetch("/api/account/passkeys"); try Task.checkCancellation(); try accept(list); let profile = try await server.fetch("/api/account/password"); try Task.checkCancellation(); email = profile.object?["email"]?.string ?? ""; status = NativeLocalization.string("已从服务器核实账户与登录方式；未同步训练。") } }
    private func accept(_ value: JSONValue) throws {
        if let identity = value.object?["user"]?.object { guard let id = identity["id"]?.string, !id.isEmpty else { throw PasskeyContractError.malformed }; user = identity }
        if value.object?["passkeys"] != nil { passkeys = try AccountPasskey.list(value); lastWayIn = value.object?["lastWayIn"]?.bool ?? true; passwordAvailable = value.object?["password"]?.bool ?? false }
    }
    private func submit(_ action: AccountAction) { guard !working else { return }; invalidateCeremony(); run { let response = try await server.fetch(action.path, method: action.method, body: action.body); try Task.checkCancellation(); try handle(response, action: action) } }
    private func handle(_ response: JSONValue, action: AccountAction) throws {
        try AccountResponseContract.validate(response, path: action.path)
        try accept(response)
        if action.path == "/api/account/passkeys/options" { ceremony = AccountCeremony(challenge: try PasskeyChallenge(response: response, server: server.endpoint, registration: true), action: AccountAction(path: "/api/account/passkeys/verify", body: ["name": .string(passkeyName)], title: "添加密钥")); status = NativeLocalization.string("身份已验证，请点击创建系统通行密钥。"); return }
        if action.path == "/api/account/device-link" || action.path == "/api/pair/create" { guard let code = response.object?["code"]?.string else { throw PasskeyContractError.malformed }; issuedCode = code; issuedExpiry = response.object?["expires"]?.number.map { NativeLocalization.string("过期：\(Date(timeIntervalSince1970: $0 / 1000).formatted(.dateTime.year().month().day().hour().minute().locale(NativeLocalization.currentLocale)))") } ?? NativeLocalization.lookup(action.path == "/api/pair/create" ? "App 配对码：5 分钟内使用，新码会作废旧码" : "通行密钥一次码：通常 10 分钟过期") }
        if action.path.hasPrefix("/api/logout") || action.path == "/api/account/delete" { user = nil; passkeys = []; server.disconnect() }
        currentPassword = ""; nextPassword = ""; status = NativeLocalization.string("服务器已确认：\(String(describing: NativeLocalization.lookup(action.title)))。需要时重新读取账户核查。")
    }
    private func invalidateCeremony() { epoch = UUID(); authenticator.cancel(); ceremony = nil }
    private func confirm(_ action: AccountAction) { guard !working else { return }; invalidateCeremony(); pending = action }
    private func proveThenSubmit(_ action: AccountAction) {
        if action.path == "/api/logout/all" { submit(action); return }
        if usePasskeyProof { startCeremony(path: "/api/login/options", body: [:], registration: false, verify: action, bootstrap: false) }
        else { var action = action; action.body["current"] = .string(currentPassword); submit(action) }
    }
    private func startCeremony(path: String, body: [String: JSONValue], registration: Bool, verify: AccountAction, bootstrap: Bool) {
        guard !working else { return }; invalidateCeremony(); if bootstrap { server.disconnect(); user = nil; passkeys = [] }
        run { let response = try await server.fetch(path, method: "POST", body: body); try Task.checkCancellation(); ceremony = AccountCeremony(challenge: try PasskeyChallenge(response: response, server: server.endpoint, registration: registration), action: verify); status = NativeLocalization.string("认证请求已准备；请核实并点击系统认证。") }
    }
    private func authorize(_ pending: AccountCeremony) {
        guard !working else { return }; let stamp = epoch; working = true
        do { try authenticator.begin(pending.challenge) { result in
            guard stamp == epoch else { return }; working = false; ceremony = nil
            switch result {
            case .success(let credential): do { try pending.challenge.checkFresh() } catch { status = NativeLocalization.error(error); return }; var action = pending.action; action.body["cid"] = .string(pending.challenge.id); action.body["credential"] = credential; submit(action)
            case .failure(let error): if (error as? ASAuthorizationError)?.code == .canceled { status = NativeLocalization.string("已取消系统认证，未提交凭据。") } else { status = NativeLocalization.error(error) }
            }
        } } catch { working = false; ceremony = nil; status = NativeLocalization.error(error) }
    }
}
