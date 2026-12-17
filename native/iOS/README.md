# SwiftUI native iOS app

`OpenGymNative.xcodeproj` builds the SwiftUI app as a separate iOS 17+ target. The existing Capacitor app remains available; this target does not share its app container or automatically migrate its data. The native app has five destinations: Today, Plans, Progress, Exercises and Settings. Progress contains History and Stats; starting or resuming a workout is an explicit action. See [the coverage audit](../docs/UI-COVERAGE.md) for functional gaps and [DESIGN.md](DESIGN.md) for the SwiftUI interface contract.

Body maps preserve all 333 upstream SVG paths and viewBoxes for male/female front/back views in [BodyMapGeometry.json](Resources/BodyMapGeometry.json). A pure SwiftUI `Path` parser renders the geometry from [body-paths.js](../../frontend/src/lib/body-paths.js), derived from Melih Colpan's MuscleMap under MIT; see [NOTICE.md](../../NOTICE.md). The diagrams retain the original outlines and muscle-region mapping.

On macOS, open the Xcode project or build for an installed simulator:

```sh
xcodebuild -project native/iOS/OpenGymNative.xcodeproj -scheme OpenGymNative \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  CODE_SIGNING_ALLOWED=NO build
```

Run the Swift core and simulator navigation tests from the repository root:

```sh
swift test --package-path native
xcodebuild -project native/iOS/OpenGymNative.xcodeproj -scheme OpenGymNative \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  CODE_SIGNING_ALLOWED=NO -parallel-testing-enabled NO test
```

The target uses a separate bundle identifier (`ch.opengym.native`) and does not carry production signing, Associated Domains, HealthKit entitlements, Watch targets, or exercise media. Configure and validate those explicitly before device distribution. [Simulator screenshots](screenshots/) include earlier empty-state captures and `02-home-demo-data.png`, captured on iOS 27.2 with synthetic plans, workouts and bodyweight in an isolated simulator. These are demonstration data, not a user's records; the screenshot does not establish feature parity.

The project sets `ONLY_ACTIVE_ARCH=YES` for Debug, inherited by the app and UI tests. This aligns their architectures with the local Swift package when a specific simulator is selected. Previously, the app also compiled x86_64 while OpenGymCore only provided arm64, causing `built for incompatible target`; a command-line architecture override hid that configuration error. The commands above intentionally use the project's settings. Release retains the platform's full architecture set.

The package and app both target iOS 17. Do not copy modules from `native/.build` into Xcode's simulator products; host and simulator modules are different build artifacts.

## Original source handoff

The sections below preserve the imported project's implementation notes. Its original Apple-toolchain instructions predate the Xcode project and simulator verification above.

## Apple 工具链就绪后的接入（原始交接说明）
1. 在 Xcode 创建 iOS 17+ SwiftUI App。不要保留模板重复的 @main。
2. 添加本仓库根目录为本地 Swift Package，给 app target 链接 OpenGymCore。
3. 将 **OpenGymNative/ 下所有 .swift 文件** 加入同一个 app target（不仅 App 文件）。
4. 将 `Resources/Localizable.xcstrings`、`Resources/en.lproj/InfoPlist.strings`、`Resources/zh-Hans.lproj/InfoPlist.strings` 加入App target本地化资源，`Resources/ExerciseNames.json`、`Resources/ExerciseInstructions.json` 加入Copy Bundle Resources；不要把大JSON当Swift源码。中英文资源、动态状态、动作分类与错误共用所选语言；覆盖和上游原文边界见 [LOCALIZATION.md](../docs/LOCALIZATION.md)。
5. 当前界面使用 SwiftUI、Charts、PhotosUI、MapKit、AVKit；图片/PDF由ImageIO、CoreGraphics与SwiftUI ImageRenderer处理，应用内文档预览显示相同SwiftUI页面，相机由AVFoundation与Vision处理。无UIKit/PDFKit包装视图；UIApplication和授权窗口锚点仅用于系统服务。无需外部UI package。
6. Build 后进行真机/模拟器验证。源码包当前不带伪造已验证的 .xcodeproj 或签名配置。
7. 若启用相机、通知或健康等能力，必须先配置对应usage description/entitlement和拒绝流程；不能因存在设置页视为能力已生效。

## 已有数据路径
- TrainingStore 主线程单写入者 → WorkoutRepository 原子存档。
- 训练、例程、自定义动作、日期安排、个人设置、体重测量、会员卡都走明确存档操作和错误显示。
- 高级录组保留原始未知字段；未知模式拒绝，不静默按普通组改写。
- 照片由用户 PhotosPicker 主动选取，在本机独立存放；JSON 不含图像字节。
- 远端服务不自动连接；凭据仅内存、请求仅用户触发、HTTPS且拒绝跨源重定向。服务UI不代表后端联调完成。

## 验证级别

The original Linux checks only established Swift syntax and core behavior. On 2026-11-04, Xcode 27.2 clean and incremental simulator builds passed in the default DerivedData directory, including rebuilding OpenGymCore. The core suite passed 385 tests. Focused UI checks covered Duo content-tab navigation, AX5 tab availability, the iPhone start chooser, and text/graphical report generation, SwiftUI page previews and dismissal. A 14-page long-text PDF check verified complete content and upright rendering. The body/muscle illustrations retain their pre-change shapes, colors and layout.

On 2026-11-05, the Debug architecture mismatch was fixed in the project. Two actual Xcode builds passed, and Xcode showed the app running on iPhone Duo. A fresh DerivedData build for that simulator also passed without architecture or signing overrides. The earlier command-line `ONLY_ACTIVE_ARCH=YES` override had hidden the project configuration defect.

On 2026-11-05, actual Duo simulator folding and rotation exposed and fixed a reserved-region layout loop and an AX5 calendar overlap. The scoped navigation, draft/background, report, calendar and training-persistence checks, their reruns and limitations are recorded in [the Duo acceptance report](../docs/IPHONE-DUO.md). Synthetic training data was removed and the original training file was restored byte for byte.

On 2026-12-17, Xcode 27.3 built the app and UI tests for an iPhone 18 Pro simulator (iOS 27.2), `swift test` passed 311 tests in 27 suites and `scripts/check-all.sh` exited 0. Four UI tests passed there, each on a simulator with an empty store, and each leaves its synthetic workout behind:

- `testSupersetFlowMovesMarkerAndStartsRests`: in the Cards layout, ticking the first member of a superset moves the marker to its partner and starts no rest, finishing the group starts the rest into the next exercise, skipping that rest moves on by itself, and the session's last set starts no rest.
- `testPerSideSetIsTickedOneSideAtATime`: a per-side set offers a tick for each side, the set counts done only once both are ticked, no rest starts between the sides of a set with no break of its own, and undoing one side keeps the other.
- `testFocusToggleSwitchesFromItsLabelAndItsSwitch`: the focus switch in the workout options toggles from its label and from the switch itself, and focus shows the marked exercise only.
- `testFreestyleWorkoutPersistsAcrossRelaunchAndSavesToHistory`: a freestyle workout survives a relaunch, saves to History, and opens from there.

Each test needs the store erased before it (`xcrun simctl erase <udid>`), because the previous one leaves an active workout behind. On this simulator a switch's accessibility frame is its whole row and a tap on the label does not switch it; the focus row is the one whose label is tappable.

Later the same day the dead code and the redundant tests were removed (see [PARITY-2026-11-04.md](../docs/PARITY-2026-11-04.md)). All 21 UI tests were then run one by one on the slimmed files, with the store erased before each: 18 passed, 2 skipped themselves because they only run on an iPhone Duo, and `testActivityHeatmapAdaptsAndSelectsDays` passed on a second run after one failure that did not reproduce. Two Duo tests fail on this simulator, and they fail the same way on the last commit before the cleanup: `testUpstreamBodyMapSupportsBothViews` (on an erased simulator the chest list never shows "above head chest stretch") and `testEveryContentTabRendersItsScreen` (in landscape-left and landscape-right, tapping History does not show its screen; portrait passes).

These checks do not establish full feature parity, physical-camera/hinge behavior, all interactions, permission handling, background tasks, notifications, Health, Watch, accessibility, or lock-screen behavior.

## 后续验收重点
- 全导航、返回/取消、sheet重入、键盘遮挡、动态字体、深色/浅色、VoiceOver。
- 训练录组重复点击、复杂左右侧/递减/短休息、计时恢复、取消确认、完成后摘要。
- 历史编辑不产生新ID；取消不写入；补录同日默认追加或显式确认替换；日期平移不损坏组时间。
- 例程删除引用、计划导入冲突、队列已完成与未完成分支。
- 文件导入超限/坏格式/已有active；导出取消/冲突；iOS security-scoped URL。
- 照片保存和删除失败回滚、缺失文件、相册拒绝；会员卡内容和屏幕展示。
- 远端HTTP失败/非JSON/未授权、旧异步响应、不持久化token与密码。

用途说明示例位于 Info-usage-descriptions.plist，仅是待合并的配置片段，不是完整App Info.plist。HealthKit还需真实App entitlement，Watch还需伴随目标/签名/通信协议；不要将这个文件加入资源后假定平台能力自动启用。

Passkey需要为实际部署的RP域名配置Associated Domains、服务端apple-app-site-association及允许的原生App origin；必须使用同一真实RP/challenge并实机验收。本工程不会自动创建这些部署配置，也未实际创建或登录任何凭据。首次启动向导可明确跳过，不会自动请求权限或登录。

本机媒体使用独立LocalMedia旁车文件与索引，不包含在训练JSON内；备份/迁移须另保留该目录。地图/地址查询仅用户主动操作时连接Apple服务，不自动读取当前位置或注册围栏。备用图标界面读取真实Bundle的CFBundleAlternateIcons；当前未附图标资源，不能假定可切换。

设备链接：原生.onOpenURL只接标准HTTPS `?link=CODE`，先待处理提示，再用户明确核对，不自动请求或替换进行中的链接会话。预填server保留链接pathname（例如index.html不会擅自推断为另一个API基址）；用户可编辑核实，编辑会清一次码。Universal Links/AASA/App entitlement须实际部署并在Apple验证。
