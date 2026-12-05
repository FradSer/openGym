// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import PhotosUI
import CoreTransferable
import UniformTypeIdentifiers
import AVKit
import ImageIO
import CoreGraphics
import OpenGymCore


struct NativeSelectedPhoto:Transferable {
    let data:Data
    static var transferRepresentation:some TransferRepresentation {
        FileRepresentation(importedContentType:.image) {received in
            let values=try received.file.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
            guard values.isRegularFile==true,let size=values.fileSize,size>0,size<=LocalMediaLibrary.maxBytes else{throw GymError.invalidInput(NativeLocalization.string("照片文件超过50MiB或不是普通文件"))}
            let bytes=try LocalMediaLibrary.readBounded(received.file,limit:LocalMediaLibrary.maxBytes)
            guard bytes.count<=LocalMediaLibrary.maxBytes else{throw GymError.invalidInput(NativeLocalization.string("照片文件读取时变大"))}
            return NativeSelectedPhoto(data:bytes)
        }
    }
}

struct NativeWorkoutMediaView:View {
    let workoutID:String
    var body:some View{NativeLocalMediaView(owner:"workout:"+workoutID).nativeNavigationTitle("训练照片与视频")}
}
struct NativeExerciseMediaView:View {
    let exerciseID:String
    var body:some View{NativeLocalMediaView(owner:"exercise:"+exerciseID).nativeNavigationTitle("自定义动作媒体")}
}

/// Local-only renderer/editor. Existing upstream media stays untouched and is never downloaded.
private struct NativeLocalMediaView:View {
    @Environment(TrainingStore.self) private var store
    let owner:String
    @State private var library:LocalMediaLibrary?
    @State private var items:[LocalMediaItem]=[]
    @State private var error:String?
    @State private var photo:PhotosPickerItem?
    @State private var importing=false
    @State private var busy=false
    @State private var replacing:String?
    @State private var viewing:LocalMediaItem?
    @State private var deleting:LocalMediaItem?
    @State private var undo:LocalMediaItem?
    @State private var guideURL=""
    @State private var operation:Task<Void,Never>?
    @State private var operationID=UUID()
    @State private var active=true
    private var ownerID:String{String(owner.split(separator:":",maxSplits:1).last ?? "")}
    private var ownerExists:Bool {
        if owner.hasPrefix("workout:"){return store.backup?.workouts.contains(where:{$0.id==ownerID})==true}
        return store.backup?.raw["customEx"]?.array?.contains(where:{$0.object?["id"]?.string==ownerID})==true
    }
    private var hasRoom:Bool{items.count<(owner.hasPrefix("exercise:") ? 1:6)}
    var body:some View {
        List {
            Section {
                Text("本机独立文件，目录请求排除系统备份，按记录ID关联。不会上传服务器，也不会自动下载旧备份中的媒体。训练JSON不含图片或视频；换设备须另行保留本机文件。").font(.caption)
                Text("照片重编码JPEG以移除原始元数据；视频保留原文件（可能含地点/设备元数据），仅选择你愿意保留的文件。").font(.caption)
                if !ownerExists {Text("请先保存对应记录，再添加媒体；记录已删除时只允许查看和移除本机附件。").foregroundStyle(.orange)}
                if let error{Text(error).foregroundStyle(.red).textSelection(.enabled)}
            }
            if owner.hasPrefix("exercise:") {
                Section("视频或动作指南链接") {
                    TextField("https://…",text:$guideURL).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    Button("保存链接") {saveGuide()}.disabled(!ownerExists)
                    if let url=URL(string:guideURL),url.scheme=="https",url.host != nil {Link("在系统浏览器打开",destination:url)}
                    Text("仅保存文字链接；不会嵌入网页、预取视频或自动打开。").font(.caption)
                }
            }
            Section("本机媒体") {
                if items.isEmpty {ContentUnavailableView("尚无本机媒体",systemImage:"photo.on.rectangle")}
                ForEach(items){item in
                    VStack(alignment:.leading,spacing:8) {
                        Button{viewing=item}label:{
                            HStack {
                                LocalMediaThumbnail(library:library,item:item).frame(width:84,height:84).clipped()
                                VStack(alignment:.leading){Text(LocalizedStringKey(item.kind=="video" ? "视频":"照片"));if items.first?.id==item.id{Text("封面").font(.caption)};Text(item.caption.isEmpty ? NativeLocalization.lookup("点按预览"):item.caption).lineLimit(2).font(.caption)}
                                Spacer();Image(systemName:"chevron.right")
                            }
                        }.buttonStyle(.plain)
                        NativeActionRow {
                            Button {run{try $0.setCover(id:item.id)}} label: {
                                Text("设为封面").nativeActionTarget()
                            }.disabled(items.first?.id==item.id || busy)
                            Button {replacing=item.id;importing=true} label: {
                                Text("替换").nativeActionTarget()
                            }.disabled(busy || !ownerExists)
                            Button(role:.destructive) {deleting=item} label: {
                                Text("移除").nativeActionTarget()
                            }.disabled(busy)
                        }.buttonStyle(.borderless)
                    }
                }
                if ownerExists && hasRoom {
                    PhotosPicker(selection:$photo,matching:.images){Label("从照片选择静图",systemImage:"photo")}.disabled(busy)
                    Button{replacing=nil;importing=true}label:{Label("从文件添加照片 / 视频",systemImage:"folder")}.disabled(busy)
                }
                if busy {HStack{ProgressView();Text("读取并验证本地文件…");Button("取消"){operationID=UUID();operation?.cancel();operation=nil;busy=false}}}
                Text("每项最多50MiB；视频最长180秒，支持可解码的MP4/MOV。动作最多1项、训练最多6项。GIF可选为静态封面，不保留动画。移除只更新索引，原文件保留以便撤销；替换后的旧文件也保留；当前无自动清理。").font(.caption).foregroundStyle(.secondary)
                if let undo {Button("撤销上次移除"){if run({try $0.restore(undo)}){self.undo=nil}}}
            }
        }
        .task{open();guideURL=store.backup?.raw["customEx"]?.array?.first(where:{$0.object?["id"]?.string==ownerID})?.object?["url"]?.string ?? ""}
        .onAppear{active=true}
        .onDisappear{active=false;operationID=UUID();operation?.cancel();operation=nil;busy=false}
        .onChange(of:photo){_,item in guard let item else{return};operation?.cancel();let ticket=UUID();operationID=ticket;busy=true;operation=Task{defer{if operationID==ticket{busy=false;photo=nil}};do{guard let selected=try await item.loadTransferable(type:NativeSelectedPhoto.self) else{throw GymError.invalidInput(NativeLocalization.string("照片读取失败"))};try Task.checkCancellation();guard active else{return};try saveImage(selected.data,replacing:nil)}catch{if !Task.isCancelled{self.error=NativeLocalization.error(error)}}}}
        .fileImporter(isPresented:$importing,allowedContentTypes:[.image,.movie],allowsMultipleSelection:false){result in
            guard active else{return}
            let replace=replacing;replacing=nil
            switch result {
            case .success(let urls):guard let url=urls.first else{return};operation?.cancel();let ticket=UUID();operationID=ticket;busy=true;operation=Task{defer{if operationID==ticket{busy=false}};do{try await ingest(url,replacing:replace)}catch{if !Task.isCancelled{self.error=NativeLocalization.error(error)}}}
            case .failure(let failure):error=NativeLocalization.error(failure)
            }
        }
        .sheet(item:$viewing){item in NavigationStack{LocalMediaViewer(library:library,item:item){caption in run{try $0.setCaption(id:item.id,text:caption)}}}}
        .confirmationDialog("从此记录移除附件？",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),titleVisibility:.visible){
            Button("移除",role:.destructive){if let item=deleting{run{undo=try $0.remove(id:item.id)}};deleting=nil}
            Button("取消",role:.cancel){deleting=nil}
        }message:{Text("不会改动上游备份media字段，也不删除其他记录的附件。原文件留在本机，可撤销。")}
    }
    private func saveGuide(){
        let text=guideURL.trimmingCharacters(in:.whitespacesAndNewlines)
        guard text.isEmpty || (text.count<=2048 && URL(string:text)?.scheme=="https" && URL(string:text)?.host != nil && URL(string:text)?.user==nil && URL(string:text)?.password==nil) else{error=NativeLocalization.string("请输入不带账号密码的HTTPS链接");return}
        guard var current=store.backup?.raw["customEx"]?.array?.first(where:{$0.object?["id"]?.string==ownerID})?.object else{error=NativeLocalization.string("动作已不存在");return}
        if text.isEmpty{current.removeValue(forKey:"url")}else{current["url"] = .string(text)}
        if store.perform({try $0.upsert(collection:"customEx",item:current)}){guideURL=text;error=nil}
    }
    private func open(){do{var root=URL.applicationSupportDirectory.appending(path: "OpenGymNative/LocalMedia", directoryHint: .isDirectory);let opened=try LocalMediaLibrary(directory:root);var policy=URLResourceValues();policy.isExcludedFromBackup=true;try root.setResourceValues(policy);library=opened;reload()}catch{self.error=NativeLocalization.error(error)}}
    private func reload(){items=library?.list(owner:owner) ?? []}
    @discardableResult private func run(_ body:(LocalMediaLibrary)throws->Void)->Bool{guard let library else{return false};do{try body(library);reload();error=nil;return true}catch{self.error=NativeLocalization.error(error);return false}}
    private func saveImage(_ bytes:Data,replacing:String?)throws {
        let jpeg=try NativePhotoCodec.jpeg(bytes);try Task.checkCancellation()
        guard ownerExists,let library else{throw GymError.invalidInput(NativeLocalization.string("对应记录已不存在或媒体库未就绪"))}
        try library.add(owner:owner,data:jpeg,kind:"image",replacing:replacing);reload();error=nil
    }
    private func ingest(_ url:URL,replacing:String?)async throws {
        let accessed=url.startAccessingSecurityScopedResource();defer{if accessed{url.stopAccessingSecurityScopedResource()}}
        let attrs=try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.contentTypeKey])
        guard attrs.isRegularFile==true,let size=attrs.fileSize,size>0,size<=LocalMediaLibrary.maxBytes else{throw GymError.invalidInput(NativeLocalization.string("文件须为普通文件且不超过50MiB"))}
        let data=try LocalMediaLibrary.readBounded(url,limit:LocalMediaLibrary.maxBytes);try Task.checkCancellation()
        if attrs.contentType?.conforms(to:.image)==true {try saveImage(data,replacing:replacing);return}
        guard data.count>=12,String(data:data.subdata(in:4..<8),encoding:.ascii)=="ftyp" else{throw GymError.invalidInput(NativeLocalization.string("仅接受MP4/MOV视频"))}
        let temporary=URL.temporaryDirectory.appending(path: UUID().uuidString+".mp4")
        try data.write(to:temporary,options:.atomic);defer{try? FileManager.default.removeItem(at:temporary)}
        let asset=AVURLAsset(url:temporary)
        let duration=try await asset.load(.duration).seconds
        guard duration.isFinite,duration>0,duration<=180 else{throw GymError.invalidInput(NativeLocalization.string("视频须不超过180秒"))}
        let generator=AVAssetImageGenerator(asset:asset);generator.appliesPreferredTrackTransform=true;generator.maximumSize=CGSize(width:1024,height:1024)
        let frame=try await generator.image(at:.zero).image
        guard let poster=NativeRender.jpeg(frame,quality:0.85) else{throw GymError.invalidInput(NativeLocalization.string("视频封面生成失败"))}
        try Task.checkCancellation();guard ownerExists,let library else{throw GymError.invalidInput(NativeLocalization.string("对应记录已不存在"))}
        try library.add(owner:owner,data:data,kind:"video",poster:poster,duration:duration,replacing:replacing);reload();error=nil
    }
}

struct NativeWorkoutMediaThumbnail:View {
    let workoutID:String
    var body:some View{LocalMediaOwnerThumbnail(owner:"workout:"+workoutID)}
}
struct NativeExerciseMediaThumbnail:View {
    let exerciseID:String
    var body:some View{LocalMediaOwnerThumbnail(owner:"exercise:"+exerciseID)}
}
private struct LocalMediaOwnerThumbnail:View {
    let owner:String
    @State private var library:LocalMediaLibrary?
    @State private var item:LocalMediaItem?
    var body:some View {
        Group {
            if let item{LocalMediaThumbnail(library:library,item:item)}
            else {
                Image(systemName: owner.hasPrefix("workout:") ? "figure.strengthtraining.traditional" : "photo")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(owner.hasPrefix("workout:") ? NativeHealthTone.training.color : Color.secondary)
                    .accessibilityLabel("没有本机封面")
            }
        }.task(id:owner) {
            item=nil;library=nil
            do {
                let root=URL.applicationSupportDirectory.appending(path: "OpenGymNative/LocalMedia", directoryHint: .isDirectory)
                guard FileManager.default.fileExists(atPath:root.path) else{return}
                let opened=try LocalMediaLibrary(directory:root)
                try Task.checkCancellation();library=opened;item=opened.list(owner:owner).first
            }catch{}
        }
    }
}
struct LocalMediaThumbnail:View {
    let library:LocalMediaLibrary?
    let item:LocalMediaItem
    @State private var preview:CGImage?
    var body:some View {
        Group {
            if let preview{Image(decorative:preview,scale:1).resizable().scaledToFill().overlay(alignment:.bottomTrailing){if item.kind=="video"{Image(systemName:"play.circle.fill").foregroundStyle(.white).padding(4)}}}
            else{Image(systemName:item.kind=="video" ? "video.slash":"photo.badge.exclamationmark").resizable().scaledToFit().foregroundStyle(.secondary).padding()}
        }.task(id:item.id) {
            preview=nil
            guard let library,let url=try? library.url(for:item,poster:item.kind=="video") else{return}
            let loaded=NativeRender.cgImage(contentsOfFile:url.path)
            guard !Task.isCancelled else{return};preview=loaded
        }
    }
}
private struct LocalMediaViewer:View {
    @Environment(\.dismiss) private var dismiss
    let library:LocalMediaLibrary?
    let item:LocalMediaItem
    let saveCaption:(String)->Bool
    @State private var caption=""
    @State private var player:AVPlayer?
    @State private var saveFailed=false
    var body:some View {
        VStack {
            if item.kind=="video" {if let player {VideoPlayer(player:player)}else{ContentUnavailableView("视频文件不可读取",systemImage:"video.slash")}}
            else{LocalMediaThumbnail(library:library,item:item).scaledToFit()}
            TextField("说明（最多500字）",text:$caption,axis:.vertical).padding()
            if saveFailed{Text("保存失败，说明草稿仍保留；请关闭后查看错误或重试。").foregroundStyle(.red)}
            Button {if saveCaption(caption){dismiss()}else{saveFailed=true}} label: {
                Text("保存说明").nativeActionTarget()
            }.buttonStyle(.borderedProminent).disabled(caption.count>500)
        }.padding().nativeNavigationTitle("本机预览").toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}}}
        .onAppear{caption=item.caption;if item.kind=="video",let url=try? library?.url(for:item){player=AVPlayer(url:url)}}
        .onDisappear{player?.pause();player=nil}
    }
}

enum NativePhotoCodec {
    static func jpeg(_ bytes:Data)throws->Data {
        guard bytes.count<=LocalMediaLibrary.maxBytes,let source=CGImageSourceCreateWithData(bytes as CFData,nil),let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],let width=props[kCGImagePropertyPixelWidth] as? NSNumber,let height=props[kCGImagePropertyPixelHeight] as? NSNumber,width.doubleValue>0,height.doubleValue>0,width.doubleValue*height.doubleValue<=40_000_000 else{throw GymError.invalidInput(NativeLocalization.string("图片无法识别或超过4000万像素"))}
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:2048,kCGImageSourceCreateThumbnailWithTransform:true]
        guard let cg=CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary),let jpeg=NativeRender.jpeg(cg,quality:0.88) else{throw GymError.invalidInput(NativeLocalization.string("图片编码失败"))}
        return jpeg
    }
}
