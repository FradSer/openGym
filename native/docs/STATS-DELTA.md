# 统计、身体记录、会员卡原生迁移

上游固定 commit：`b6cfe2bbd3f099523ffbf2677438864e9a09a06f`。源码位于 `iOS/OpenGymNative/StatsBodyViews.swift`，不包含 React / WebView。测试只用代码与合成结构，未读取真实健康记录。

## 实际已实现的原生交互

| 上游 | 对应视图 / 交互 | 数据处理 |
|---|---|---|
| Stats | NativeStatsView，1月/3月/1年/全部、动作筛选、Charts容量/最大重量/估算1RM/相对体重/Max组次数/平均RIR/每周量/每组次数趋势、组数/训练次数、PDF报告生成预览分享 | 读取历史普通工作组；排除warmup，明确不声称完整负荷算法 |
| Home 体重卡 / bwSheet | NativeBodyweightView，趋势、按日期新增/编辑、删除确认 | `bodyweight[{d,w,t}]`；使用 profile kg/lb；同日冲突拒绝，写成功后关表单 |
| Measurements / MeasurementLog | NativeMeasurementsView，日期、19个内置指标、自定义指标新增/启用/重命名/同类型单位更换/删定义保留历史、趋势、编辑、删除确认 | `measurements[{d,t,...,other}]`，内置长度cm、自定义mass kg；in/lb显示转换；%限制0...100；0仅%/none有效；保留未知原字段和orphan custom |
| ProgressPhotos | NativeProgressPhotosView，PhotosPicker最多8张、选择日期、本地缩图、两张滑块遮罩前后对比、删除确认 | 本地Application Support/photos，JPEG最多2048边；独立`nativeProgressPhotos`索引，不写错上游server media结构 |
| CheckIn | NativeCheckInView，VisionKit实时扫码/照片识别QR、名称编辑、二维码显示、记住上次使用、移动顺序、删除确认 | `gymCards[{id,label,value,fmt}]`与`lastGymCardId`，不留会员卡原始照片，不允许手输code |
| Muscles | NativeMusclesView 原创Swift Shape正/背人体示意图，18肌群点选、别名归一化、相关动作→真实详情；NativeTrainingDistributionView组数图 | 复用真实ExerciseCatalogue（含customEx）；人体示意图不复制媒体，不是医学图或上游18肌肉加权负荷模型 |
| StructuralBalance | NativeStructuralBalanceView，所有上游模板切换、动作替换/恢复、普通组Epley参考比率 | 原模板完整复制自structuralBalanceTemplates.js；保留`balanceTemplate` / `balanceOverrides`的带时间戳格式；缺安全可算数据时不评分 |

## 肌群状态分区
新增 NativeRecoveryView，Stats入口可达：平衡/恢复/力量三个原生分段，7/30/90天/全部筛选、18肌群选择、主要与次要肌群相关工作组计数图、最近训练日期、原始训练明细→动作详情、图例。次要肌群未加0.4权重，多个肌群可引用同一组，界面说明不可加总。恢复百分比/倒计时/保留力量等级明确“模型未移植，不提供估计”，不显示伪0%/绿灯。

## 明确未完成 / 部分等价

- Stats 上游完整的疲劳/恢复、肌肉权重、计划量对照、强度等级、周导航、全套1RM公式尚未移植；当前真实提供Epley≤12次，力量只读取已确认普通负重含义。相对体重优先当次bw否则此前最近记录；Max取failure组次数，RIR混合RPE转换且每次至少5条评分；每组趋势支持重量、次数及按所选公式估算1RM，排除热身组、保留未完成组序号，重复动作连续编号；当前仅支持普通次数组，最多绘制前五组，双侧、递减组和休息暂停组尚未覆盖。当前不能称统计功能全部等价。
- Muscles 原生示意人体支持前后及18肌群；没有还原上游精细轮廓，未实现肌肉疲劳着色。动作分布页预览最多100条，人体探索页列出全部匹配动作。
- StructuralBalance 只计算可确认普通负重器械的次数组与非辅助的rep-count；不支持自重+负重、辅助、单侧、dbLoad each/total 含义转换、全部器械例外。保留所有参考表，但**不生成Balanced/Weak健康判定**。展示估算及目标，不伪装完整算法。
- Measurements 已有使用值的自定义字段只能同类型单位切换，删除定义保留历史并显示孤立字段。没有完整上游归一化/重复日期同步merge。
- ProgressPhotos 本地新图独立存储；无法显示/同步上游workout.media/dayPhotos远端blob；JSON备份不包含照片字节，跨设备恢复会显示缺图；无EXIF日期自动提取或删除撤销。滑块对比保持各图比例，不自动对齐身体。
- CheckIn 使用 SwiftUI 包装系统 VisionKit DataScanner，相机权限仅主动点击后申请；未配置用途说明、设备不支持、权限拒绝、扫描中断均有错误和照片识别后备。已支持Core Image原fmt生成QR、Code128（ASCII）、PDF417/Aztec（Latin-1），不支持的EAN/UPC等不转换、不伪显示，编辑保留原fmt。新扫描仍限上游支持的QR。码值识别与门禁可用性未做真机验证。

## 故障和中断处理
- 所有JSON修改都经repo原子持久化；失败保持表单或错误。
- 照片删除先改名为同目录 trash；索引提交失败则改名回滚，回滚失败明确报告保留路径且不将仍被索引引用的文件列入清理。索引成功才删除 trash；物理删除失败可通过界面重试清理，不声称永久删除成功。
- 保存照片时索引写失败尝试清理新文件；清理失败明确报告文件仍在本机，不能报告保存成功。
- QR识别带sheet session token，Cancel→打开另一张卡不会把旧异步结果写入新卡。
- 日期重复、非有限/超大数字、空测量拒绝；取消sheet不提交。

## 验证状态
`swift -frontend -parse iOS/OpenGymNative/StatsBodyViews.swift` 通过（Swift 6.4.1 Linux）。这是语法检查，**未进行 Apple SDK 类型检查、SwiftUI 渲染、Charts/PhotosPicker/Vision运行、系统权限或真机测试**。

## iOS 构建配置（尚未运行）
- 必须添加 `NSCameraUsageDescription`，例如“用于扫描并保存你主动选择的健身房会员卡二维码。”缺键时界面不请求相机，避免系统终止。
- PhotosPicker 不请求全相册权限，仅接收用户选择的条目。VisionKit 仅支持部分设备；相机拒绝不自动打开设置、不绕过权限。取消扫码会 stopScanning，移除 delegate；扫码值只填入待确认表单，不自动打开URL或提交会员卡。
- 使用 Apple 官方 [DataScannerViewController](https://developer.apple.com/documentation/visionkit/datascannerviewcontroller) 与 [delegate](https://developer.apple.com/documentation/visionkit/datascannerviewcontrollerdelegate) 契约实现。仍需 Apple SDK 编译及真机验证 start/stop/后台中断。

## 报告
统计页可生成本机 PDF 文本报告，按文字测量高度分页，含范围、选择动作、指标和实际点及算法边界；PDFKit预览，ShareLink由用户选择目的地。未调用外部分享服务，不含照片/会员卡。报告无图表嵌入，字体分页和系统分享须在 iOS 验收；Linux未执行UIKit生成。

## 数据语义保护补充
自定义指标历史item.unit与当前定义属于不同类型时，图表不取该值，列表显警告，编辑只读展示原始value/unit标记；保存保留该item全部原字段，不重标单位。已有混合类型记录无法在设置中改成单一类型；仍可导出原始备份。日期非法的导入记录不会被当成今天绘图。

Core Image条码生成依据Apple [Generator Filters](https://developer.apple.com/documentation/coreimage/generator-filters)及[Filter Reference](https://developer.apple.com/library/archive/documentation/GraphicsImaging/Reference/CoreImageFilterReference/)。ASCII/Latin-1无法无损编码的内容拒绝显示；原格式保留。
