// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum OpenGymServiceError:Error,LocalizedError,Equatable {
    case invalidServer, unsupportedRoute, invalidPayload, unsafeCredential, responseTooLarge, http(Int), malformedResponse
    public var errorDescription:String? {switch self {
    case .invalidServer:GymLocalization.string("请输入无凭据、查询参数或片段的 HTTPS 服务器地址。")
    case .unsupportedRoute:GymLocalization.string("不支持此 openGym 服务路径或请求方法。")
    case .invalidPayload:GymLocalization.string("请求 JSON 无效或超过大小限制。")
    case .unsafeCredential:GymLocalization.string("凭据格式无效。")
    case .responseTooLarge:GymLocalization.string("响应超过 2 MiB，未解析。")
    case .http(let code):GymLocalization.string("HTTP \(String(describing: code))：服务器拒绝或请求失败，不能视为成功。")
    case .malformedResponse:GymLocalization.string("服务器没有返回有效 JSON；可能是登录代理或不兼容服务。")
    }}
}
/// Builds real upstream requests, but performs no I/O. Authentication is memory-only.
/// The caller must explicitly initiate requests and disable redirects to protect credentials.
public struct OpenGymServiceSession:Sendable {
    public let baseURL:URL
    public var bearerToken:String?
    public init(server:String,bearerToken:String?=nil) throws {
        guard let parts=URLComponents(string:server),parts.scheme=="https",let host=parts.host,!host.isEmpty,
              parts.user==nil,parts.password==nil,parts.query==nil,parts.fragment==nil,
              !parts.path.contains(".."),let url=parts.url else {throw OpenGymServiceError.invalidServer}
        self.baseURL=url;self.bearerToken=bearerToken
    }
    public static let getPaths:Set<String>=["/api/data","/api/data/rev","/api/config","/api/health","/api/coach/status","/api/coach/disclosure","/api/coach/cohort","/api/admin/users","/api/admin/user","/api/admin/invites","/api/admin/audit","/api/admin/coach","/api/account/password","/api/account/passkeys","/api/me"]
    public static let postPaths:Set<String>=["/api/login/password","/api/register/password","/api/login/password-reset","/api/pair/create","/api/pair/redeem","/api/coach/review","/api/coach/plan","/api/coach/debrief","/api/coach/ask","/api/coach/cohort/share","/api/coach/pending/resolve","/api/coach/forget","/api/admin/user/delete","/api/admin/user/disable","/api/admin/user/role","/api/admin/owner","/api/admin/user/password-reset","/api/admin/user/recovery","/api/admin/invites/new","/api/admin/invites/revoke","/api/admin/audit/clear","/api/admin/coach/config","/api/admin/coach/models","/api/admin/coach/test","/api/admin/coach/connect","/api/admin/coach/disconnect","/api/account/password","/api/account/email","/api/account/delete","/api/account/device-link","/api/account/passkeys/rename","/api/logout","/api/logout/all","/api/register/options","/api/register/verify","/api/login/options","/api/login/verify","/api/account/passkeys/options","/api/account/passkeys/verify","/api/device-link/options","/api/device-link/verify"]
    public static let putPaths:Set<String>=["/api/data"]
    public static let deletePaths:Set<String>=["/api/account/password","/api/account/email","/api/account/passkeys"]
    public func request(path:String,method:String="GET",body:[String:JSONValue]?=nil) throws -> URLRequest {
        guard let route=URLComponents(string:path),route.scheme==nil,route.host==nil,route.fragment==nil,
              path.hasPrefix("/api/"), !route.path.contains(".."),
              (method=="GET" && Self.getPaths.contains(route.path)) || (method=="POST" && Self.postPaths.contains(route.path)) || (method=="PUT" && Self.putPaths.contains(route.path)) || (method=="DELETE" && Self.deletePaths.contains(route.path)) else {throw OpenGymServiceError.unsupportedRoute}
        var url=URLComponents(url:baseURL,resolvingAgainstBaseURL:false)!
        url.path=baseURL.path.trimmingCharacters(in:CharacterSet(charactersIn:"/"))+route.path
        if !url.path.hasPrefix("/"){url.path="/"+url.path}
        url.queryItems=route.queryItems
        guard let final=url.url else {throw OpenGymServiceError.invalidServer}
        var request=URLRequest(url:final);request.httpMethod=method;request.timeoutInterval=path=="/api/data" && method=="PUT" ? 60 : 30
        request.setValue("application/json",forHTTPHeaderField:"Accept")
        if let token=bearerToken,!token.isEmpty {
            guard !token.contains("\r"),!token.contains("\n"),token.count<=16_384 else {throw OpenGymServiceError.unsafeCredential}
            request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
        }
        if let body {
            guard method != "GET",let data=try? JSONEncoder().encode(JSONValue.object(body)),data.count<=(method=="PUT" && route.path=="/api/data" ? 5*1024*1024 : 1024*1024) else{throw OpenGymServiceError.invalidPayload}
            request.httpBody=data;request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        }
        return request
    }
    public static func decodeResponse(_ data:Data,status:Int)throws->JSONValue {
        guard (200..<300).contains(status) else{throw OpenGymServiceError.http(status)}
        guard data.count<=5*1024*1024 else{throw OpenGymServiceError.responseTooLarge}
        guard let value=try? JSONDecoder().decode(JSONValue.self,from:data),value.object != nil || value.array != nil else{throw OpenGymServiceError.malformedResponse}
        return value
    }
    public static func pairing(from value:JSONValue)throws->(token:String,user:[String:JSONValue]) {
        guard let object=value.object,let token=object["token"]?.string,!token.isEmpty,token.count<=16_384,
              !token.contains("\r"),!token.contains("\n"),let user=object["user"]?.object,user["id"]?.string != nil else {throw OpenGymServiceError.malformedResponse}
        return (token,user)
    }
    public static func redacted(_ value:JSONValue)->JSONValue {
        switch value {
        case .object(let object):return .object(object.reduce(into:[:]) { result,pair in
            let key=pair.key.lowercased()
            result[pair.key] = ["password","current","next","token","secret","access_token","refresh_token","apikey","api_key","clientsecret","cid","challenge","credential","clientdatajson","rawid","signature","attestationobject","userhandle","code"].contains(key) ? .string("•••• (已隐藏)") : redacted(pair.value)
        })
        case .array(let array):return .array(array.map(redacted))
        default:return value
        }
    }

}
