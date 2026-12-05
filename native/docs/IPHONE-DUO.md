# iPhone Duo 适配与验收

更新：2026-11-06。工具链：Xcode 27.2 / iOS Simulator SDK 27.2 / Swift 6.4.2。原 Duo：`com.apple.CoreSimulator.SimDeviceType.iPhone-Duo`，UDID `6BA1532F-4960-411D-B9BA-CD6D9E0C5A5E`；本轮按钮审计使用独立 QA Duo，见下节。

## 实现与目标

`TrainingHome` 在所有姿态共用一个系统 `TabView`，各内容 tab 使用独立 `NavigationStack`。选中 tab 和 sheet 状态位于姿态条件分支之外；App 不读取启动环境变量来切换布局。
`DuoAdaptation.swift` 接入外接显示器只读附件、保留区域测量与系统垂直工具栏修饰符。预期由系统处理折叠、旋转和导航布局；这些源码结构不能替代实际状态转换验收。

Duo 两个内建面板属于 Integrated 显示器。Closed 时外侧内建屏承载正常、可交互的主界面， 不应将它视作只读附件。`ExternalNonInteractiveAccessory` 是外接显示器 / AirPlay 的补充内容， 系统决定其呈现时机；主应用必须独立保持完整功能。此次 Duo GUI 检查未验证外接 / AirPlay 附件呈现。 参见 Apple 的 [ExternalNonInteractiveAccessory](https://developer.apple.com/documentation/swiftui/externalnoninteractiveaccessory) 与 [sceneAccessory(content:)](https://developer.apple.com/documentation/swiftui/view/sceneaccessory(content:))。

`iOS/DuoReference/` 是裸 `TabView` 对照应用。历史截图曾显示系统右侧竖排 tab bar，据此移除了自定义网格侧栏、姿态胶囊和空白分栏。该观察不证明每种姿态均显示相同布局。

## 原生设计与上游人体图更新（2026-11-05）

最新界面采用 Today / Plans / Progress / Exercises / Settings 五个稳定入口；History 与 Stats 放入 Progress，Start / Resume 为明确操作。录组、完成摘要优先，配置渐进披露；30 / 90 天范围使用独立文案 key，已修复此前 Jan / Mar 误译。
人体图使用 `frontend/src/lib/body-paths.js` 的男女正背原始 **333 条路径及 viewBox**，资源为 `Resources/BodyMapGeometry.json`；共享 SwiftUI Path 渲染器替换缩略图和探索页的简化人形。资源精确比对及 standalone parser **1263 条断言通过**。
来源为 MuscleMap / Melih Colpan，MIT 许可保留在 NOTICE；源字节与本地 `upstream/main` 和 `cd77cfdd84accb32887af2aea3f6544ba79ae5f4` 中的对应文件相同。几何与比例保留，颜色使用原生语义色，不声称网页逐像素相同。
最终正常项目 `build-for-testing` 通过，无架构或签名覆盖；Duo 最新视觉回归 **3 / 3 通过**（人体正背与肌群筛选、12 周网格、五入口及 Progress 双页截图）。
网格普通 / AX5 均访问 84 日，实际内容宽 318pt，分别 6 / 4 列，点击区域至少 44pt、配置间距至少 8pt（AX 坐标舍入断言下限 7pt）。Duo 公开旋转未改变容器，相关子检查 SKIPPED。
新版完整本地闭环 **1 / 1 通过，230.492 秒**：通过 UI 新建计划并明确选择不进阶，3 × 10 × 20kg、完成 / 撤销 / 再完成、两次冷启动、600 kg·次总结、History / Stats / Home 回顾；8 个独立存档检查点全通过。
已有计划和记录保持原值；保留新 QA `Duo Apple design QA 8D54E27A`，最终共 2 个 QA 计划、2 条 QA 训练，active=nil。最后只读视觉测试后训练文件逐字节不变。
Phone 暗色 **2 / 2 通过**：四张男女正背图及筛选、五入口和 Progress 双页；稳定 AX 窗口 440×956 / 956×440。横屏截图捕获异常未作视觉通过证据，倒置子检查 SKIPPED；体型偏好测试后 CAS 逐字节还原原存档。
首轮固定负荷测试继承默认线性进阶而生成 22.5kg，属于既有行为；保留该失败回执，补充开始旁的目标调整说明，再以 UI 明确选择 Off 完整复测。人体测试滚动容器定位失败也保留，修复测试后通过；不据此声称 App 崩溃。
证据：[完整结果与源码哈希](../iOS/screenshots/apple-design-2026-11-05/results.json)、[上游人体图实测](../iOS/screenshots/apple-design-2026-11-05/duo-bodymap-male-front.png)、[完整流程压缩录屏](../iOS/screenshots/apple-design-2026-11-05/full-flow.mp4)。原始 `.xcresult`、快照与录屏位于 `/tmp/opengym-apple-design-20261105/`。
本轮不覆盖新 Duo 铰链 / Mac GUI 转换、真机、VoiceOver、后台锁屏、权限、外接显示或云服务；此前各章节仅证明各自修订，不能当作完整套件或全部功能验收。

**12 周频率图后续重设计（2026-11-06）**：采用零次细横线、1 / 2 / 3+ 次短活动柱，浅色底与细框表示选中；保留 84 日自适应、44pt 点击与最小 8pt 间距。Phone 浅色 overview 和深色普通 / AX5 日期 census **2 / 2 通过**，后者两种字号均访问 84 日，376pt 内容宽分别 7 / 5 列；旋转显式跳过。非零次数与增强对比度另有明确标注的生产组件示意渲染，不冒充设备训练数据。测试存档逐字节不变、显示模式已还原；Duo 有进行中训练，未安装或重启其 App。见[本轮结果与截图](../iOS/screenshots/heatmap-redesign-2026-11-05/results.json)。

## Health 风格整合验收（2026-11-06）

本修订将分类 SF 图标、少量 Hero 局部 halo、24pt 不透明卡片和系统玻璃 chrome 应用于五入口及训练保存 / 回顾；保留业务、用户 tint 和 AX / Reduce Transparency。新建例程改原生 Form，Start 标签拥有真实 44pt 点击区域，Exercises 原生搜索常显。普通项目 `build-for-testing` 通过；333 条路径 / 四个原始 viewBox 与本地化静态校验通过，既有未翻译项仍在，不声称全语言完备。
最终聚焦回归合计 **5 / 5 通过，0 failures / 0 skipped tests**：Phone 完整流程 1 项、Duo 浅色只读详情 1 项、Duo 深色 3 项。Phone 的 **8 / 8 host gate** 是独立存档断言，不计入 XCTest 用例总数。
Phone 完整流程 **1 / 1，729.168 秒**：UI 新建计划并选择 Off，3 × 10 × 20kg，完成 / 撤销 / 再完成、两次冷启动、600 kg·次总结及 History / Stats / Home 回顾，原计划目标保留。耗时包含 UI 自动化等待和证据采集，不作为正常交互性能结论。
Duo 浅色只读详情 **1 / 1，73.892 秒**：计划、目标、历史、目录动作 `0025` 的搜索与详情、人体探索页和外观偏好。Duo 深色 **3 / 3**：普通字号 frequency overview、AX5 七天日历 / 系统导航、AX5 五入口及 Progress 双页截图；本轮没有重新做 84 日 census。
失败尝试原样保留：首轮五入口截图通过但详情路径误选 Home 快捷入口；Phone 三次 alert 新建未执行，经改用 sheet / 原生 Form 修复；另有 Start 被遮挡 / 滚动辅助、截图 10 秒超时及 Home 误选横向滚动容器的失败。最终通过不改写这些结果，也不把测试定位失败一概认定为 App 缺陷。
Duo 训练文件与本轮 baseline **逐字节一致**，SHA-256 `b409987dc92054ab00481313493e9665da21b3f4d572dd89461fa989c624e9b4`，2 plans / 2 workouts / active=false；系统显示已还原浅色，并移除 AX5 启动参数后重启。Phone 原为空存档，现保留明确 QA 数据 **4 plans / 3 workouts / active=false**，未覆盖原数据。
证据：[完整结果与源码范围](../iOS/screenshots/health-style-2026-11-06/results.json)、[首页浅色](../iOS/screenshots/health-style-2026-11-06/duo-today-light.png)、[首页深色 AX5](../iOS/screenshots/health-style-2026-11-06/duo-today-dark-AX5.png)、[Phone 保存总结](../iOS/screenshots/health-style-2026-11-06/phone-training-saved-light.png)。原始测试、快照和失败回执保留于 `/tmp/opengym-health-design-20261106/`。
本修订未验证新的 Duo 姿态 / 方向转换、真机、VoiceOver、后台 / 锁屏、权限、外接显示或云服务；旧章节只证明各自修订，不能合并成全 App / 全组合验收。Health 是视觉参考，不表示新增医疗测量或恢复评分。

## 按钮全量源码审计（2026-11-06）

全量静态清单按原文件去重：38 文件、原有 511 处交互声明（402 Button）；新增配重替换确认两枚操作后，最终为 513 处（404 Button、85 NavigationLink、12 Menu、7 ShareLink、3 PhotosPicker、2 EditButton）。ForEach 按源码声明计一次，数字不等于运行时实例或逐一点击数量；分组人工审查范围及 Apple HIG 依据见[静态审计](../iOS/screenshots/button-audit-2026-11-06/static-audit-results.json)。
统一自定义 label 内的真实 44pt 点击区域、同排 borderless 操作隔离、AX 字号纵排、选中/禁用状态及危险/取消角色；保留原生 List/Form/toolbar。配重覆盖先用系统确认，Cancel 或 Duo 弹窗外部关闭均不写入；最大字号体重日期裁切已改原生三列滚轮，绑定/范围/保存保持。上游 333 条人体路径与四个原始 viewBox 精确校验通过，按钮契约见 [DESIGN.md](../iOS/DESIGN.md)。
独立 QA Duo `F7D48930-B977-4CBC-9CFF-9AFCB5FF1087`、实际窗口 466×678：四个不同聚焦用例各有通过回执，涵盖浅色普通/AX5 边缘点击与禁用保存、深色 AX5 五入口及 Progress 双页、15/20kg 独立预设和取消替换、3×10×20kg 完整训练与两次冷启动；8 个存档 gate 通过。两个混合 bundle 仍为 Failed，保留懒加载与原生弹窗定位失败，不能称单次 4/4 全套通过。完整流程在局部日期修复前冻结构建运行，最终日期由修复后目标用例验证；详见[结果/源码/截图](../iOS/screenshots/button-audit-2026-11-06/results.json)。原 Duo 5 plans / 2 workouts / active=true，训练文件与本轮起点逐字节相同（SHA-256 `a33037a1…ba754`），未安装或重启其 App；QA 保留 1 plan / 1 workout、active=false 和唯一 10kg 档位，显示恢复浅色与普通字号。运行仅重点抽检，未逐一触发全部声明，也未执行真实远程管理员/破坏操作；真机、VoiceOver、权限/云服务、后台锁屏及新铰链/方向矩阵未验。

## 本机确认的 SDK 接口

`SwiftUICore.framework/.../arm64-apple-ios-simulator.swiftinterface`：

| API | 起始版本 | 用途 | 当前 App |
|---|---|---|---|
| `GeometryProxy.reservedRegions(kind:options:layoutDirectionBehavior:)` | 27.1 | 查询 `.division`（折痕）与 `.occlusion`（屏下摄像头） | 使用 |
| `ReservedRegion { id, kind, frame, margins, isActive }` | 27.1 | 保留区域几何；只使用 active | 使用 |
| `.toolbarVerticalBehavior(.automatic / .disabled)` | 27.1 | 允许系统垂直工具栏 | 使用 |
| `.toolbarVerticalCompressionBehavior(.prefersTabBar / .prefersToolbarItems)` | 27.1 | 垂直空间不足时的压缩优先级 | 使用 |
| `.sceneAccessory { }` | iOS 27.0 | 声明系统按需呈现的补充场景 | 使用；呈现未验 |
| `ExternalNonInteractiveAccessory` | iOS 27.0 | 外接显示器 / AirPlay 非交互内容 | 使用；呈现未验 |
| `ArrangementView { } secondary: { }` | anyAppleOS 27.1 | 系统双窗格容器 | 不调用（交给系统 `TabView`） |
| `.arrangementViewStyle(.automatic / .split / .overlay)` | 27.1 | 让系统选择布局 | 不调用 |
| `.splitArrangementLayoutRatio(...)` / `.overlayArrangementEdge(_:)` | 27.1 | 分栏比例 / 停靠边 | 不调用 |
| `EnvironmentValues.splitArrangementAxis` / `.toolbarVerticalEdge` | 27.1 | split 轴 / 垂直工具栏边 | 不调用（系统自行处理） |
| `DeviceHinge { status, angle }` / `DeviceHingeContext` + `.onHingeChange` | 27.1 | 铰链状态与变化回调 | 不调用（系统管理姿态） |
| `CameraCaptureAccessory` | iOS 27.1 | 相机附件场景 | 不调用（与本应用无关） |
| `SceneAccessoryContent.onAvailabilityChange` | 27.1 | 附件可用性变化 | 不调用 |

UIKit 头文件 `UIHinge.h` / `UIHingeInteraction.h` / `UIViewReservedRegion.h` / `UIArrangementViewController.h` / `UISplitArrangement.h` / `UIOverlayArrangement.h` 提供底层接口。 接口存在和源码调用只证明接入方式，不证明运行时几何、状态保留或全部姿态已经验证。

## 前轮姿态验收证据

持久证据：[测试摘要与清理回执](../iOS/screenshots/duo-2026-11-05/test-results.json)、 [铰链记录](../iOS/screenshots/duo-2026-11-05/hinge-receipts.txt)。摘要保存原始结果、范围说明和源码哈希。 完整 `.xcresult` 与日志位于 `/tmp/opengym-duo-qa-20261105/`。GUI 操作控制实际 Simulator 铰链状态， 临时 SDK 日志 `hinge-receipts.log` 确认 **Closed 0° / Partially Open 128.636° / Open 180°**。 诊断日志代码现已从 App 源码移除；该日志属于临时诊断构建，不是最终正常构建的测试结果。

- 原 Open 基线：`open-baseline.xcresult`，1 项通过，17.7 秒，窗口 951 × 669。
  当时宿主 GUI 可见 Home，但导出附件为黑色；黑色附件不构成视觉通过证据。
- 实际部分展开后通过 Device Hub **Rotate Right**，复现内容宽度在 669 与 0 间持续震荡，
  见 `hinge-before-fix.log`。窗口非零或旧 UI 检查通过，均未排除该缺陷。
- 已修复：折痕按短轴而非长边计算；通过 `onGeometryChange` 观察保留区域；在 padding 外测量，
  避免测量结果反过来改变测量空间。仍由系统负责折痕分区，额外边缘 padding 不代表独立验证了中央避让。
- 修复后 `region-fix-baseline.xcresult`：1 项通过。实际 GUI 在三种铰链状态各完成四方向 Home
  检查，Home 可见；快速旋转后未再观察到零宽震荡，折痕 active 的记录中 appliedWidth 为 40。
  这覆盖 **Home 的 3 × 4 状态方向组合**，不代表全部功能均覆盖这 12 个组合。
- 修复后有非黑色截图：`partial-fixed-inner.png`、`closed-fixed-outer.png`，可作相应画面的视觉证据。
- 第二处实际缺陷：AX5 下七列星期文字相挤，今天的 32pt 圆圈小于放大的日期文字。
  已仅在辅助功能字号切换为自适应网格，日期圆圈用 `ScaledMetric` 随文字放大；普通字号保留横排。
  独立查看修复后截图，星期之间有间隔、今天日期位于圆圈内；末行延伸到视口下方需滚动访问。
  仓库证据：[修复前](../iOS/screenshots/duo-2026-11-05/ax5-calendar-before.png)、
  [修复后](../iOS/screenshots/duo-2026-11-05/ax5-calendar-after.png)。两图方向不同，不作像素比较。

`DuoLayoutUITests.swift` 原有 **7 个测试**：当前模拟器导航、内容 tab、旋转期间草稿与取消返回、
设置 sheet、Start 流程、统计导出菜单、AX5 字体导航。现新增热力图用例，共 **8 个测试**；
下列原 7 项套件回执均属于热力图更新前的修订，不代表当前 8 项全套通过。测试不使用环境标签驱动姿态。

完整测试进度须区分代码版本与选择器问题：

- 修复前 `partial-matrix.xcresult`：7 项通过；不能证明后来实际旋转暴露的几何缺陷已排除。
- 旧 `open-matrix.xcresult`：6 项通过，草稿检查遇到系统英文 **Cancel** 选择器问题。
- `closed-fixed-matrix.xcresult` 在系统 More 选择器问题后中断；实际垂直 More 的 AX 标签是
  **更多**、identifier 为 **ellipsis**。随后测试选择器已修复，中断运行不能算通过。
- 最终 Open 深色 `open-calendar-final-dark.xcresult`：**7 / 7 通过，TEST SUCCEEDED**。
  AX5 断言已加强：七个唯一日期按钮均能通过滚动访问，日期控件无重叠。
- Closed 浅色 `closed-final-light.xcresult`：**6 通过 / 1 失败**；失败发生在 Home 键触发后台的
  测试等待超时，未据此证明 App 缺陷。改为显式 `SpringBoard.activate` 后，严格检查实际后台状态、
  草稿保留与取消返回的聚焦重验 `closed-background-confirm.xcresult`：**1 / 1 通过**。
  原完整运行仍记为失败，聚焦重验不改写原结果。
- `workout-fold.xcresult`：**1 / 1 通过，183 秒，TEST EXECUTE SUCCEEDED**。在进行中训练里
  通过实际 GUI 完成 Closed → Partial → Open 与旋转检查点，验证完成组、撤销、再次完成、
  杀进程重启恢复、结束保存到 History。该流程是一次跨状态检查，不是每个方向的完整训练矩阵。
- 最终 Partial 浅色 `partial-final-light.xcresult`：**7 / 7 通过，TEST EXECUTE SUCCEEDED**。
- Open 后台聚焦重验 `open-background-confirm.xcresult`：**1 / 1 通过，TEST EXECUTE SUCCEEDED**，
  严格检查实际后台、草稿保留与取消返回；不只发出 Home 键请求后假定已后台。
- 临时 QA 数据清理完成：完整比对并以 CAS 防止覆盖并发变化，仅移除本轮 QA ID 与新增的
  空 `exWeights` / null `nativeSetTimer` 标记。`training.json` 恢复为原始字节；重启应用后再次确认
  SHA-256 为 `3946dae0a598dbf239f2af4bcce7cc68b7153a43082b9ed7c36b62dfa4fb8aee`，
  **0 workouts / 0 active**。清理回执保存在上述 `test-results.json`。
- 实际 GUI Controls → Lock 后观察到 03:39 锁屏，经 Home 唤醒、再次 Home 解锁，回到同一
  App PID **53263** 的 Home，存档哈希不变。这仅覆盖无密码、无进行中训练的基本锁屏恢复；
  带密码解锁和 active workout 锁屏计时未验证。证据：[锁屏](../iOS/screenshots/duo-2026-11-05/lock-screen.png)、
  [恢复 Home](../iOS/screenshots/duo-2026-11-05/lock-resumed-home.png)。

## 热力图更新前的实际状态矩阵

| 实际状态（SDK 角度） | 实际 GUI 方向覆盖 | 已观察范围 | 最终完整功能验收 |
|---|---|---|---|
| Open（180°） | 四方向及快速旋转 | 修复后 Home 可见，无零宽震荡 | 正常构建深色 7 / 7、后台聚焦 1 / 1 通过；额外组合未穷尽 |
| Partially Open（128.636°） | 四方向及快速旋转 | 修复后 Home 可见；内屏截图非黑色 | 最终浅色 7 / 7 通过；跨姿态训练探查通过 |
| Closed（0°） | 四方向及重新展开 | 修复后外侧内建屏主界面 Home 可见；截图非黑色 | 浅色 6 通过 / 1 等待超时；后台草稿聚焦重验通过 |

各状态最终 Home：[Open](../iOS/screenshots/duo-2026-11-05/open-home-final.png)、
[Partial](../iOS/screenshots/duo-2026-11-05/partial-home-final.png)、
[Closed](../iOS/screenshots/duo-2026-11-05/closed-home-final.png)。它们是 Home 截图，不能证明全部流程。

以上套件覆盖 tab 浏览、导航返回、草稿、Start、报告预览与关闭、AX5；训练另有跨姿态探查。
这些有限检查不能推广为所有流程在全部姿态 × 方向 × 主题组合通过，键盘细节与其他交互仍未穷尽。方向与姿态由实际 GUI 操作和独立 SDK 记录确认，
不能仅凭测试请求方向推断界面已旋转。桌面 / 帐篷摆放不等于独立铰链状态。

## 训练频率热力图更新（范围内回归）

当前 `LazyVGrid` 按容器宽度动态改变列数，84 天按时间逐行排列；“近 12 周”表示日期范围，不是固定周列。
每格独立点击区域至少 44pt，内部图形 22pt；没有整图 338pt 上限或横向滚动。针对间距太小的反馈，
行列间距改为 `max(8, ScaledMetric(.caption, base: 8))`，随动态字号放大且不小于 8pt。
选中摘要显示日期与筛选后次数，共用原绑定；新增次数 key 提供 21 种语言。筛选 Menu 保留 AX5 换行，
肌群状态、人体图、统计和训练数据不变。旧 [heatmap-results.json](../iOS/screenshots/duo-2026-11-05/heatmap-results.json)
及 [heatmap-compact-results.json](../iOS/screenshots/duo-2026-11-05/heatmap-compact-results.json) 仅证明已替换版本。
最终 App 源码的 Duo 当前 Closed 聚焦回归 **1 / 1 通过**，包含普通字号和 AX5：84 日可访问、44pt 点击区域、
最小 8pt 间距（AX 坐标断言容差下限 7pt）、端点与 22pt 图形外的边缘点击。实际内容宽 318pt，普通字号 6 列、AX5 4 列。
Duo 公开旋转请求未改变尺寸，记为 SKIPPED。GUI 工具报 `Sky Computer Use native pipe startup failed`，
重置后仍失败；operator `live.xcresult` 在首个宽屏检查点超时，后续折叠 / 宽屏检查未通过验收。
官方 `simctl` 切换内建屏模式报 `No mode found with scale factor 3.0 that supports size 2034x1398`，
屏幕保持 1398 × 2034 像素，不能当作完成尺寸转换。
备选 iPhone 18 Pro Max 的公开旋转实际改变窗口；首轮测试读取导航栏下被裁切 cell 的 `isHittable`，
抛出 `invalidActivationPoint`，未据此确认 App 缺陷。该次 AX 快照 cell 为 `(482,-6.3,47.3,44)`，窗口 956 × 440，
导航区域 y=24…78、tab 区域 y=376…440。测试改为检查完整可见区域并使用短距离重叠拖动，App 未因此改动。
Phone 最终复测 `promax-verified-summary.json`：**Passed，1 / 1 通过，0 failures / 0 skipped tests**。
普通字号的内容宽 / 列数为 **376pt / 7 → 768pt / 14 → 376pt / 7**，AX5 为 **376pt / 5 → 768pt / 11 → 376pt / 5**；
每个检查点均验证 84 日，同字号阶段保持同一实例，选中的 11 月 4 日在旋转往返后保留。
Phone 原始 PNG 由 **1320 × 2868 → 2868 × 1320 → 1320 × 2868 像素**；
`XCUIScreen` 图片点尺寸相应为 **440 × 956 → 956 × 440 → 440 × 956**，支持旋转后容器重排；
旋转动画中的瞬时 frame 不作稳定窗口尺寸结论，也不将 Phone 结果当作 Duo 折叠证据。
Duo 与 Phone 测试源码哈希分别以 `997dd67b…` / `79033b5a…` 开头，仅调整采样和可见性检查，App 源码冻结未变。
Phone 首轮失败、第二轮主代理中断均不算通过；最终回执单独保留。Duo 已通过 `simctl launch` 前台启动，
原始截图确认普通字号 Home 可见，但 Mac 宿主 GUI 工具未恢复。
临时日志：`/tmp/opengym-heatmap-dynamic-20261105/`；持久证据：
[结果与源码哈希](../iOS/screenshots/duo-2026-11-05/heatmap-dynamic-results.json)、
[Duo 普通字号](../iOS/screenshots/duo-2026-11-05/heatmap-dynamic-narrow.png)、
[Duo AX5](../iOS/screenshots/duo-2026-11-05/heatmap-dynamic-AX5.png)、
[Phone 横屏](../iOS/screenshots/duo-2026-11-05/heatmap-dynamic-wide.png)。
仅涉及 8 个用例中的聚焦回归，不代表完整套件或所有组合通过。黑色 XCUIScreen 附件不作视觉证据。
空存档无其他肌群选项，其实际筛选交互未验；没有为验证新增训练数据。

## Duo 计划 → 训练 → 回顾完整 UI 流程（2026-11-05）

前轮 Duo 窄屏本地流程：`review-verified.xcresult` **Passed，1 / 1，0 failures / 0 skips，283.246 秒**。
原 68 个 App / Core / 配置源码文件未改，仅扩充既有测试；测试 SHA-256 为 `937f9537…dd805`（完整值见回执）。
通过 UI 新建例程 `Duo QA full flow F2FE5440`，展开搜索选择目录动作 `0025`，保存 **3 组 × 10 次 × 20kg** 并从例程启动。
第一组完成 → 撤销 → 再完成；用官方 `simctl terminate` 并断言 `XCUI.notRunning` 后冷启动，恢复同一 active 和 restDeadline。
完成余下两组并保存，总结显示 **3 组、600.0 kg·次**；Done 后 History 保留三组 20kg × 10 次。
Stats 显示 1 次训练、3 组及 600 容量柱；Home 当日 1 次训练；再次冷启动后 History 唯一 1 条，计划仍为 3 × 10 × 20kg。
8 个 observer 检查点均通过：plan-saved、active-one-set、active-resumed、training-saved、history-review、stats-review、home-review、final-persisted。
前 5 次未通过尝试分别保留：搜索需展开、List 懒加载、长滚动、只读 StaticText 不应要求 isHittable、LabeledContent 合并值采样，
以及一次 XCTest terminate 超时（无新增诊断报告）；这些尝试不算通过，也不据此确认产品缺陷。
最终保留 **1 个 QA 计划、1 条 QA 训练，active=nil** 供回顾；前 5 次自己的 QA 数据均经 CAS 精确清理恢复基线。
本页此前零记录 / 原始存档哈希属于前轮验收，不代表此次保留结果后的当前存档。
**该轮发现的显示问题**：Stats 的 30 / 90 天范围文案 `1月` / `3月` 被现有英文 catalog 译为 **Jan / Mar**，误导为月份；见 `StatsBodyViews.swift:119`。
该轮为冻结源码的完整实测，当时未修复此误译；现已在本页设计更新中修复。未安排或触发周日程，测试名 Scheduled 不证明日程触发。
证据：[完整回执](../iOS/screenshots/duo-2026-11-05/full-flow-results.json)、[完整流程录屏压缩版](../iOS/screenshots/duo-2026-11-05/full-flow.mp4)、
[保存总结](../iOS/screenshots/duo-2026-11-05/full-flow-training-saved.png)、[历史](../iOS/screenshots/duo-2026-11-05/full-flow-history-review.png)、[统计](../iOS/screenshots/duo-2026-11-05/full-flow-stats-review.png)。
原始录屏、快照与 `.xcresult` 保留于 `/tmp/opengym-full-flow-20261105/`。仅证明当前窄屏本地闭环，不覆盖全部姿态、周排程、云同步或真机。

## 历史记录纠正

- `iOS/screenshots/duo-current-2026-11-04/opengym-{closed,fullyOpen,partiallyOpen,tabletop}-outer.png` 的文件名与旧测试四种条件源自标签。App 未消费 `OPENGYM_DUO_POSE`，这些标签没有驱动 Simulator 铰链变化。因此删除“四姿态全部通过、内容无裁切”的旧结论。
- 旧文档的“9 tests / 0 failures”属于历史测试集报告，包含标签启动检查；不能当作实际四姿态 验收，也不能代表当前 8 项测试的结果。
- 历史 build、核心测试、静态解析结果仅支持各自当时修订及范围，不证明本轮姿态、方向、视觉 或交互矩阵通过；当前结果以本页列出的最终回执为准。

## 验证边界

模拟器 GUI 操作可证明模拟器状态转换；不能证明物理铰链、真实折痕 / 摄像头保留区域、 外接显示器 / AirPlay 附件实际呈现、实际多 App 分屏、后台与锁屏恢复、相机或 VoiceOver 的设备行为。 这些仍需真机证据。黑色截图、文件名、启动变量、源码注释和 SDK 签名均不能替代可见交互证据。

SDK 签名以本机 `.swiftinterface` 与头文件为准；本文保留接口清单用于检查调用范围，不据其推断未观察到的系统行为。
