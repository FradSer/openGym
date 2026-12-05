// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Native-only local files. Never represents these UUID references as upstream content hashes.
public struct LocalMediaItem: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let owner: String
    public let kind: String
    public let file: String
    public let poster: String?
    public let bytes: Int
    public let duration: Double?
    public var caption: String
}
public final class LocalMediaLibrary {
    public let directory:URL
    private let manifest:URL
    public private(set) var items:[LocalMediaItem]=[]
    public static let maxBytes=50*1024*1024
    public init(directory:URL)throws {
        self.directory=directory;manifest=directory.appendingPathComponent("index.json")
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let type=try FileManager.default.attributesOfItem(atPath:directory.path)[.type] as? FileAttributeType
        guard type == .typeDirectory else{throw GymError.invalidInput(GymLocalization.string("媒体库不是普通目录"))}
        try reload()
    }
    public static func readBounded(_ url:URL,limit:Int)throws->Data {
        guard limit>0,limit<=maxBytes else{throw GymError.invalidInput(GymLocalization.string("读取限额无效"))}
        let attributes=try FileManager.default.attributesOfItem(atPath:url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,let size=attributes[.size] as? NSNumber,size.int64Value<=limit else{throw GymError.invalidInput(GymLocalization.string("文件不是普通文件或超过读取限额"))}
        let handle=try FileHandle(forReadingFrom:url);defer{try? handle.close()}
        let bytes=try handle.read(upToCount:limit+1) ?? Data()
        guard bytes.count<=limit else{throw GymError.invalidInput(GymLocalization.string("文件读取时变大"))}
        return bytes
    }
    public func reload()throws {
        if !FileManager.default.fileExists(atPath:manifest.path){items=[];return}
        let meta=try FileManager.default.attributesOfItem(atPath:manifest.path)
        guard meta[.type] as? FileAttributeType == .typeRegular,let size=meta[.size] as? NSNumber,size.int64Value<=5*1024*1024 else{throw GymError.invalidInput(GymLocalization.string("媒体索引不是普通文件或超过5MiB"))}
        let bytes=try Self.readBounded(manifest,limit:5*1024*1024)
        guard bytes.count<=5*1024*1024 else{throw GymError.invalidInput(GymLocalization.string("本机媒体索引过大"))}
        let decoded=try JSONDecoder().decode([LocalMediaItem].self,from:bytes)
        guard decoded.count<=20_000,Set(decoded.map(\.id)).count==decoded.count else{throw GymError.invalidInput(GymLocalization.string("本机媒体索引不合法"))}
        try Self.validate(decoded)
        items=decoded
    }
    private static func validate(_ value:[LocalMediaItem])throws {
        for item in value {
            guard UUID(uuidString:item.id) != nil,Self.validOwner(item.owner),["image","video"].contains(item.kind),item.file==item.id+(item.kind=="image" ? ".jpg":".mp4"),item.poster==nil || item.poster==item.id+"-poster.jpg",item.bytes>0,item.bytes<=Self.maxBytes,item.caption.count<=500 else{throw GymError.invalidInput(GymLocalization.string("本机媒体引用不合法"))}
            if let d=item.duration {guard d.isFinite,d>0,d<=180 else{throw GymError.invalidInput(GymLocalization.string("视频时长不合法"))}}
        }
    }
    private static func validOwner(_ owner:String)->Bool {
        (owner.hasPrefix("workout:") || owner.hasPrefix("exercise:")) && owner.count<=300 && owner.split(separator:":",maxSplits:1).count==2
    }
    public func list(owner:String)->[LocalMediaItem] {items.filter{$0.owner==owner}}
    public func url(for item:LocalMediaItem,poster:Bool=false)throws->URL {
        guard items.contains(where:{$0.id==item.id && $0.file==item.file && $0.poster==item.poster}) else{throw GymError.invalidInput(GymLocalization.string("媒体引用已改变"))}
        guard let name=poster ? item.poster : item.file else{throw GymError.invalidInput(GymLocalization.string("没有封面"))}
        let url=directory.appendingPathComponent(name)
        let attributes=try FileManager.default.attributesOfItem(atPath:url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,let size=attributes[.size] as? NSNumber,size.int64Value>0,size.int64Value <= (poster ? 10*1024*1024:Self.maxBytes),poster || size.int64Value == item.bytes else{throw GymError.invalidInput(GymLocalization.string("媒体文件类型或大小已改变")) }
        return url
    }
    @discardableResult public func add(owner:String,data:Data,kind:String,poster:Data?=nil,duration:Double?=nil,replacing:String?=nil)throws->LocalMediaItem {
        try reload()
        guard Self.validOwner(owner),!data.isEmpty,data.count<=Self.maxBytes else{throw GymError.invalidInput(GymLocalization.string("媒体无效或超过50MiB"))}
        let jpeg=data.starts(with:[0xff,0xd8,0xff])
        let movie=data.count>=12 && String(data:data.subdata(in:4..<8),encoding:.ascii)=="ftyp"
        guard (kind=="image" && jpeg) || (kind=="video" && movie) else{throw GymError.invalidInput(GymLocalization.string("仅接受重新编码JPEG或可识别MP4/MOV"))}
        if kind=="video" {guard let duration,duration.isFinite,duration>0,duration<=180 else{throw GymError.invalidInput(GymLocalization.string("视频须为1至180秒"))}}
        if let poster {guard !poster.isEmpty,poster.count<=10*1024*1024,poster.starts(with:[0xff,0xd8,0xff]) else{throw GymError.invalidInput(GymLocalization.string("封面无效"))}}
        let existing=items.filter{$0.owner==owner}
        if let replacing {guard existing.contains(where:{$0.id==replacing}) else{throw GymError.invalidInput(GymLocalization.string("待替换媒体已不存在"))}}
        else {guard existing.count<(owner.hasPrefix("exercise:") ? 1:6) else{throw GymError.invalidInput(GymLocalization.string("动作最多1项，训练最多6项媒体"))}}
        let id=UUID().uuidString
        let item=LocalMediaItem(id:id,owner:owner,kind:kind,file:id+(kind=="image" ? ".jpg":".mp4"),poster:poster==nil ? nil:id+"-poster.jpg",bytes:data.count,duration:duration,caption:"")
        let file=directory.appendingPathComponent(item.file)
        try data.write(to:file,options:.atomic)
        do {
            if let poster,let name=item.poster{try poster.write(to:directory.appendingPathComponent(name),options:.atomic)}
            var next=items
            if let replacing,let index=next.firstIndex(where:{$0.id==replacing}){next[index]=item}else{next.append(item)}
            try commit(next)
        }catch {
            var left:[String]=[]
            for url in [file]+(item.poster.map{[directory.appendingPathComponent($0)]} ?? []) where FileManager.default.fileExists(atPath:url.path) {
                do{try FileManager.default.removeItem(at:url)}catch{left.append(url.lastPathComponent)}
            }
            if !left.isEmpty{throw GymError.invalidInput(GymLocalization.string("索引保存失败，且暂存文件清理失败：\(String(describing: left.joined(separator:", ")))。文件留在 \(String(describing: directory.path))，请保留并重试检查。原错误：\(String(describing: GymLocalization.errorDescription(error)))"))}
            throw error
        }
        return item
    }
    @discardableResult public func remove(id:String)throws->LocalMediaItem {
        try reload();guard let item=items.first(where:{$0.id==id}) else{throw GymError.invalidInput(GymLocalization.string("媒体已不存在"))}
        try commit(items.filter{$0.id != id});return item // Preserve bytes for undo; cleanup is separate and explicit.
    }
    public func restore(_ item:LocalMediaItem)throws {
        try Self.validate([item]);try reload();guard !items.contains(where:{$0.id==item.id}),list(owner:item.owner).count<(item.owner.hasPrefix("exercise:") ? 1:6),FileManager.default.fileExists(atPath:directory.appendingPathComponent(item.file).path) else{throw GymError.invalidInput(GymLocalization.string("无法恢复，位置已满或文件已清理"))}
        try commit(items+[item])
    }
    public func setCover(id:String)throws {
        try reload();guard let item=items.first(where:{$0.id==id}),let first=items.firstIndex(where:{$0.owner==item.owner}) else{throw GymError.invalidInput(GymLocalization.string("媒体已不存在"))}
        var next=items.filter{$0.id != id};next.insert(item,at:min(first,next.count));try commit(next)
    }
    public func setCaption(id:String,text:String)throws {
        guard text.count<=500 else{throw GymError.invalidInput(GymLocalization.string("说明最多500字"))};try reload()
        guard let index=items.firstIndex(where:{$0.id==id}) else{throw GymError.invalidInput(GymLocalization.string("媒体已不存在"))}
        var next=items;next[index].caption=text;try commit(next)
    }
    private func commit(_ value:[LocalMediaItem])throws {
        guard value.count<=20_000,Set(value.map(\.id)).count==value.count else{throw GymError.invalidInput(GymLocalization.string("媒体索引过大或重复"))}
        try Self.validate(value)
        let data=try JSONEncoder().encode(value)
        guard data.count<=5*1024*1024 else{throw GymError.invalidInput(GymLocalization.string("媒体索引过大"))}
        try data.write(to:manifest,options:.atomic);items=value
    }
}
