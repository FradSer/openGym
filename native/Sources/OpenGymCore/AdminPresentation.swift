// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public struct AdminUser:Identifiable,Equatable,Sendable {
    public let raw:[String:JSONValue]
    public var id:String{raw["id"]!.string!}
    public var name:String{raw["name"]!.string!}
    public var admin:Bool{raw["admin"]!.bool!}
    public var owner:Bool{raw["owner"]!.bool!}
    public var disabled:Bool{raw["disabled"]!.bool!}
    public var email:String?{raw["email"]?.string}
    public var workouts:Int{Int(max(0,min(20_000,raw["workouts"]?.number ?? 0)))}
    public var lastSync:Double?{raw["lastSync"]?.number}
    public var live:[String:JSONValue]?{raw["live"]?.object}
    public init(_ raw:[String:JSONValue])throws {
        guard let id=raw["id"]?.string,!id.isEmpty,raw["name"]?.string != nil,raw["admin"]?.bool != nil,raw["owner"]?.bool != nil,raw["disabled"]?.bool != nil else{throw OpenGymServiceError.malformedResponse}
        self.raw=raw
    }
    public static func list(_ response:JSONValue)throws->[Self] {
        guard let rows=response.object?["users"]?.array else{throw OpenGymServiceError.malformedResponse}
        let result=try rows.map {value -> Self in guard let raw=value.object else{throw OpenGymServiceError.malformedResponse};return try Self(raw)}
        guard Set(result.map(\.id)).count==result.count else{throw OpenGymServiceError.malformedResponse};return result
    }
}
public struct AdminUserDetail:Sendable {
    public let user:AdminUser
    public let workouts:[Workout]
    public let skippedWorkouts:Int
    public let routineCount:Int
    public let bodyweightCount:Int
    public let unit:String
    public let raw:JSONValue
    public init(_ response:JSONValue)throws {
        guard let object=response.object,let user=object["user"]?.object,let workouts=object["workouts"]?.array,let routines=object["routines"]?.array,let weights=object["bodyweight"]?.array else{throw OpenGymServiceError.malformedResponse}
        self.user=try AdminUser(user);self.raw=response
        self.workouts=workouts.compactMap {v in guard let w=v.object,w["id"]?.string != nil,let entries=w["entries"]?.array,entries.allSatisfy({$0.object?["sets"]?.array != nil}) else{return nil};return Workout(raw:w)}
        skippedWorkouts=workouts.count-self.workouts.count;routineCount=routines.count;bodyweightCount=weights.count;unit=object["unit"]?.string ?? "kg"
    }
}
public struct AdminInvite:Identifiable,Equatable,Sendable {
    public let code:String
    public let note:String
    public let created:String?
    public let usedBy:String?
    public let usedByName:String?
    public var id:String{code}
    public var used:Bool{usedBy != nil}
    public init(_ object:[String:JSONValue])throws {guard let code=object["code"]?.string,!code.isEmpty else{throw OpenGymServiceError.malformedResponse};self.code=code;note=object["note"]?.string ?? "";created=object["created"]?.string;usedBy=object["usedBy"]?.string;usedByName=object["usedByName"]?.string}
    public static func list(_ response:JSONValue)throws->[Self]{guard let rows=response.object?["invites"]?.array else{throw OpenGymServiceError.malformedResponse};return try rows.map {guard let object=$0.object else{throw OpenGymServiceError.malformedResponse};return try Self(object)}}
}
public struct AdminAuditEvent:Identifiable,Equatable,Sendable {
    public let id:Double
    public let timestamp:Double?
    public let event:String
    public let ok:Bool
    public let person:String
    public let personMissing:Bool
    public let target:String?
    public let message:String?
    public var category:String{String(event.split(separator:".").first ?? "")}
    public var title:String {
        ["auth.login.ok":"登录成功","auth.login.fail":"登录失败","auth.password.ok":"密码登录成功","auth.password.fail":"密码登录失败","admin.user.disable":"禁用账户","admin.user.enable":"启用账户","admin.user.delete":"删除账户","admin.invite.create":"创建邀请","admin.invite.revoke":"撤销邀请","admin.owner.transfer":"转移所有权","admin.role.grant":"授予管理员","admin.role.revoke":"撤销管理员","admin.audit.clear":"清除审计记录"][event] ?? event
    }
    public init(_ o:[String:JSONValue])throws{guard let id=o["id"]?.number,let event=o["ev"]?.string,let ok=o["ok"]?.bool else{throw OpenGymServiceError.malformedResponse};self.id=id;self.event=event;self.ok=ok;timestamp=o["ts"]?.number;personMissing=o["name"]?.string == nil && o["uid"]?.string == nil;person=o["name"]?.string ?? o["uid"]?.string ?? "未知调用者";target=o["tname"]?.string;message=o["msg"]?.string}
}
public struct AdminAuditPage:Sendable {
    public let events:[AdminAuditEvent]
    public let nextBefore:Double?
    public let total:Int
    public let enabled:Bool?
    public init(_ response:JSONValue)throws{guard let o=response.object,let rows=o["events"]?.array else{throw OpenGymServiceError.malformedResponse};events=try rows.map {guard let raw=$0.object else{throw OpenGymServiceError.malformedResponse};return try AdminAuditEvent(raw)};nextBefore=o["nextBefore"]?.number;total=Int(max(0,min(1_000_000_000,o["total"]?.number ?? Double(events.count))));enabled=o["enabled"]?.bool}
}
public struct AdminCoachProvider:Identifiable,Equatable,Sendable {
    public let id:String
    public let label:String
    public let runtime:String
    public let connected:Bool
    public let configurableEndpoint:Bool
    public init(_ o:[String:JSONValue])throws{guard let id=o["id"]?.string,let label=o["label"]?.string else{throw OpenGymServiceError.malformedResponse};self.id=id;self.label=label;runtime=o["runtime"]?.string ?? "";connected=o["connected"]?.bool ?? false;configurableEndpoint=o["baseUrl"]?.bool ?? false}
}
public struct AdminCoachSnapshot:Sendable {
    public let raw:[String:JSONValue]
    public let providers:[AdminCoachProvider]
    public let provider:String
    public let enabled:Bool
    public var model:String{raw["model"]?.string ?? "未配置"}
    public var models:[String]{(raw["knownModels"]?.array ?? []).compactMap(\.string)}
    public var jobsToday:Int{Int(max(0,min(1_000_000,raw["jobsToday"]?.number ?? 0)))}
    public var runtimeOK:Bool?{raw["runtime"]?.object?["ok"]?.bool}
    public var runtimeError:String?{raw["runtime"]?.object?["error"]?.string}
    public var authState:String{raw["auth"]?.object?["state"]?.string ?? "unknown"}
    public static func modelList(_ response:JSONValue)throws->[String] {
        guard let object=response.object,object["ok"]?.bool==true,let values=object["models"]?.array,
              values.allSatisfy({if let value=$0.string{return !value.isEmpty};return false}) else{throw OpenGymServiceError.malformedResponse}
        let models=values.compactMap(\.string);guard Set(models).count==models.count else{throw OpenGymServiceError.malformedResponse};return models
    }
    public init(_ response:JSONValue)throws{guard let o=response.object,let provider=o["provider"]?.string,let enabled=o["enabled"]?.bool,let rows=o["providers"]?.array else{throw OpenGymServiceError.malformedResponse};raw=o;self.provider=provider;self.enabled=enabled;providers=try rows.map {guard let p=$0.object else{throw OpenGymServiceError.malformedResponse};return try AdminCoachProvider(p)}}
}

public struct AdminMutationReceipt:Sendable {
    public let code:String?
    public let name:String?
    public let expires:Double?
    public init(_ response:JSONValue,requiresOneTimeCode:Bool=false)throws {
        guard let object=response.object,object["ok"]?.bool==true else{throw OpenGymServiceError.malformedResponse}
        code=object["code"]?.string;name=object["name"]?.string;expires=object["expires"]?.number
        if requiresOneTimeCode {guard let code,!code.isEmpty,let name,!name.isEmpty,let expires,expires>0 else{throw OpenGymServiceError.malformedResponse}}
    }
}
