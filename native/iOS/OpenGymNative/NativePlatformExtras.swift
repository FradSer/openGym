// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import MapKit
import CoreLocation
import OpenGymCore

/// A foreground, explicitly requested single fix. Never requests Always authorization.
@MainActor
private final class NativePlaceLocator: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published var coordinate: CLLocationCoordinate2D?
    @Published var message: String?
    @Published var busy = false
    private var manager = CLLocationManager()
    private var waiting = false
    override init() { super.init() }
    func request() {
        cancel();coordinate=nil
        guard let usage=Bundle.main.object(forInfoDictionaryKey:"NSLocationWhenInUseUsageDescription") as? String,!usage.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{message=NativeLocalization.string("此构建尚未配置定位用途说明，不能请求权限；请使用手动坐标或地图。");return}
        manager=CLLocationManager();manager.delegate=self;manager.desiredAccuracy=kCLLocationAccuracyHundredMeters
        waiting=true; busy=true; message=nil
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedAlways,.authorizedWhenInUse: manager.requestLocation()
        default: waiting=false;busy=false;message=NativeLocalization.string("定位未获授权，可直接输入经纬度或在地图点选。")
        }
    }
    func cancel() {waiting=false;busy=false;manager.delegate=nil;manager.stopUpdatingLocation()}
    func locationManagerDidChangeAuthorization(_ manager:CLLocationManager) {
        guard manager === self.manager,waiting else{return}
        switch manager.authorizationStatus {
        case .authorizedAlways,.authorizedWhenInUse: manager.requestLocation()
        case .denied,.restricted: waiting=false;busy=false;message=NativeLocalization.string("定位被拒绝，不影响手动编辑。")
        default:break
        }
    }
    func locationManager(_ manager:CLLocationManager,didUpdateLocations locations:[CLLocation]) {
        guard manager === self.manager,waiting else{return};waiting=false;busy=false
        guard let location=locations.last,location.horizontalAccuracy >= 0,abs(location.timestamp.timeIntervalSinceNow)<120 else{message=NativeLocalization.string("没有取得有效的新位置，请重试或手动选择。");return}
        coordinate=location.coordinate;message=NativeLocalization.string("已获取一次当前位置，尚未保存。")
    }
    func locationManager(_ manager:CLLocationManager,didFailWithError error:Error){guard manager === self.manager,waiting else{return};waiting=false;busy=false;message=NativeLocalization.error(error)}
}

struct NativeGymPlaceEditor: View {
    let places: NativeGymStore
    let original:NativeGymPlace?
    @Environment(\.dismiss) private var dismiss
    @StateObject private var locator=NativePlaceLocator()
    @State private var name=""
    @State private var latitude=""
    @State private var longitude=""
    @State private var radius=100
    @State private var note=""
    @State private var mapVisible=false
    @State private var camera:MapCameraPosition = .region(MKCoordinateRegion(center:CLLocationCoordinate2D(latitude:20,longitude:0),span:MKCoordinateSpan(latitudeDelta:100,longitudeDelta:100)))
    @State private var query=""
    @State private var results:[MKMapItem]=[]
    @State private var search:MKLocalSearch?
    @State private var searchID=UUID()
    @State private var searching=false
    @State private var error:String?
    private var coordinate:CLLocationCoordinate2D? {
        guard let lat=Double(latitude),let lng=Double(longitude),lat.isFinite,lng.isFinite,(-90...90).contains(lat),(-180...180).contains(lng) else{return nil}
        return .init(latitude:lat,longitude:lng)
    }
    var body:some View {
        Form {
            Section("地点资料") {
                TextField("名称",text:$name)
                TextField("纬度",text:$latitude).keyboardType(.numbersAndPunctuation)
                TextField("经度",text:$longitude).keyboardType(.numbersAndPunctuation)
                Stepper("范围 \(radius) 米",value:$radius,in:50...500,step:10)
                TextField("提醒文案",text:$note,axis:.vertical)
            }
            Section("选择位置") {
                Button(LocalizedStringKey(locator.busy ? "正在定位…" : "使用一次当前位置")){locator.request()}.disabled(locator.busy)
                if locator.busy {Button("取消定位"){locator.cancel()}}
                if let message=locator.message {Text(message).font(.caption)}
                if !mapVisible {
                    Button("打开 Apple 地图选择位置"){mapVisible=true;if let coordinate{center(coordinate)}}
                    Text("地图与地址查询会连接 Apple 地图服务；只有主动打开或查询才使用。不自动读取当前位置。").font(.caption)
                } else {
                    MapReader {proxy in
                        Map(position:$camera) {
                            if let coordinate {Marker(name.isEmpty ? "所选地点" : name,coordinate:coordinate);MapCircle(center:coordinate,radius:Double(radius)).foregroundStyle(.blue.opacity(0.15))}
                        }.frame(height:280)
                        .onTapGesture {point in if let value=proxy.convert(point,from:.local){select(value,recenter:false)}}
                    }
                    Text("点地图放置标记；也可上方输入精确坐标。拖动地图不会自动改变已选点。").font(.caption)
                    TextField("搜索地址 / 场馆",text:$query)
                    Button("查询 Apple 地图"){runSearch()}.disabled(query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || searching)
                    if searching {ProgressView();Button("取消查询"){cancelSearch()}}
                    ForEach(Array(results.enumerated()),id:\.offset){_,item in
                        Button {select(item.placemark.coordinate);if name.isEmpty{name=item.name ?? ""};results=[]} label:{VStack(alignment:.leading){Text(item.name ?? NativeLocalization.lookup("地点"));Text(item.placemark.title ?? "").font(.caption).foregroundStyle(.secondary)}}
                    }
                    Button("关闭地图"){cancelSearch();mapVisible=false}
                }
            }
            if let error {Section{Text(error).foregroundStyle(.red)}}
            if let error=places.error {Section{Text(error).foregroundStyle(.red)}}
            Section {Text("保存仅更新本机独立地点文件，不写入训练JSON，不注册地理围栏或通知。取消返回会丢弃未保存编辑。").font(.caption)}
        }.nativeNavigationTitle(original == nil ? "添加健身房" : "编辑健身房")
        .toolbar {
            ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}
            ToolbarItem(placement:.confirmationAction){Button("保存"){save()}.disabled(coordinate == nil || name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || !places.ready)}
        }
        .onAppear {if let original{name=original.name;latitude=String(original.lat);longitude=String(original.lng);radius=original.radius;note=original.text}}
        .onChange(of:locator.coordinate?.latitude){_,_ in if let coordinate=locator.coordinate{select(coordinate)}}
        .onChange(of:locator.coordinate?.longitude){_,_ in if let coordinate=locator.coordinate{select(coordinate)}}
        .onChange(of:query){_,_ in cancelSearch()}
        .onDisappear{cancelSearch();locator.cancel()}
    }
    private func center(_ point:CLLocationCoordinate2D){camera = .region(MKCoordinateRegion(center:point,latitudinalMeters:Double(max(radius*6,1000)),longitudinalMeters:Double(max(radius*6,1000))))}
    private func select(_ point:CLLocationCoordinate2D,recenter:Bool=true){latitude=String(point.latitude);longitude=String(point.longitude);if recenter{center(point)}}
    private func cancelSearch(){searchID=UUID();search?.cancel();search=nil;searching=false;results=[]}
    private func runSearch(){
        cancelSearch();let generation=UUID();searchID=generation;searching=true;error=nil
        let request=MKLocalSearch.Request();request.naturalLanguageQuery=query
        let operation=MKLocalSearch(request:request);search=operation
        operation.start {response,failure in Task {@MainActor in
            guard generation==searchID else{return};searching=false;search=nil
            if let failure{error=NativeLocalization.error(failure);return}
            results=Array((response?.mapItems ?? []).prefix(20));if results.isEmpty{error=NativeLocalization.string("未找到地点，可用地图点选或手动输入。")}
        }}
    }
    private func save(){
        guard let coordinate,!name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return}
        let value=NativeGymPlace(id:original?.id ?? UUID().uuidString,name:String(name.trimmingCharacters(in:.whitespacesAndNewlines).prefix(60)),lat:coordinate.latitude,lng:coordinate.longitude,radius:radius,text:String(note.prefix(120)))
        var next=places.places
        if let original {guard let index=next.firstIndex(where:{$0.id==original.id}) else{error=NativeLocalization.string("地点已不存在，未覆盖其他记录。");return};next[index]=value}
        else {guard next.count<20 else{error=NativeLocalization.string("最多保存20个地点。");return};next.append(value)}
        places.save(next);if places.error == nil{dismiss()}
    }
}

struct NativeAppIconSettings:View {
    @State private var current=UIApplication.shared.alternateIconName
    @State private var busy=false
    @State private var message:String?
    private var icons:[String] {let root=(Bundle.main.infoDictionary?["CFBundleIcons"] as? [String:Any]) ?? [:];return ((root["CFBundleAlternateIcons"] as? [String:Any]) ?? [:]).keys.sorted()}
    var body:some View {
        Form {
            Section {Text("只改变这台设备的主屏幕图标，不同步偏好。系统会显示自己的确认；不下载或生成替代图标。").font(.caption);LabeledContent("当前",value:current ?? NativeLocalization.lookup("默认"))}
            Section("已在应用包配置的图标") {
                if !UIApplication.shared.supportsAlternateIcons {Text("此构建或设备不支持备用图标。")}
                else {
                    Button("使用默认图标"){set(nil)}.disabled(busy || current == nil)
                    ForEach(icons,id:\.self){icon in Button {set(icon)} label:{HStack{Text(icon);Spacer();if current==icon{Image(systemName:"checkmark")}}}.disabled(busy || current==icon)}
                    if icons.isEmpty {Text("当前源码包尚无App Icon资源和CFBundleAlternateIcons配置。请在Xcode加入有权使用的图标资源后，此列表自动显示真实可选项。").font(.caption)}
                }
                if busy {ProgressView("等待系统结果")}
                if let message{Text(NativeLocalization.lookup(message))}
            }
        }.nativeNavigationTitle("应用图标")
    }
    private func set(_ name:String?){
        guard !busy,UIApplication.shared.supportsAlternateIcons,name==nil || icons.contains(name!) else{return};busy=true;message=nil
        UIApplication.shared.setAlternateIconName(name){failure in Task {@MainActor in busy=false;current=UIApplication.shared.alternateIconName;message=failure.map { NativeLocalization.error($0) } ?? NativeLocalization.lookup("系统已确认图标变更；主屏幕可能稍后刷新。")}}
    }
}

struct NativeSeasonDecoration:View {
    let backup:OpenGymBackup?
    var workout=false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var settings:[String:JSONValue]{backup?.raw["seasonal"]?.object ?? [:]}
    private var enabled:Bool {
        let choice=settings["halloween"]?.string ?? "auto"
        let inSeason=Calendar.current.component(.month,from:Date())==10
        return (choice=="on" || (choice != "off" && choice != "on" && inSeason)) && (!workout || settings["halloweenWorkout"]?.bool != false)
    }
    var body:some View {
        if enabled {
            HStack(spacing:8){Image(systemName:"moon.stars");Text("万圣节时节").font(.caption);Spacer();Image(systemName:"sparkles")}
                .foregroundStyle(settings["halloweenColors"]?.bool == true ? Color.orange : Color.secondary)
                .padding(10).background(.thinMaterial,in:RoundedRectangle(cornerRadius:12))
                .accessibilityLabel("万圣节装饰")
                .animation(reduceMotion ? nil : .easeInOut(duration:0.2),value:enabled)
        }
    }
}
