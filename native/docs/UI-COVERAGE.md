# UI migration coverage — independent source audit

Baseline: upstream commit `b6cfe2bbd3f099523ffbf2677438864e9a09a06f`; sources are `frontend/src` in the adjacent `opengym-upstream` checkout.

Snapshot: 2026-10-31 06:38 UTC (includes the 06:10 checkpoint and subsequent source additions). UI, data/algorithm/backend capabilities and Apple acceptance are independent columns. This is a recoverable engineering checkpoint, not full parity or Apple acceptance.

Localization entries below describe that historical checkpoint. Current English/Simplified Chinese resources, content boundaries, and simulator evidence are maintained in [LOCALIZATION.md](LOCALIZATION.md).

## v4复核说明（2026-10-31 08:56 UTC）

本轮从冻结v3归档独立复查，不重新声明此前上游页面计数为完整功能验收。表中“原生对应”包含部分实现或限制说明；Watch、Health数据、同步、定时提醒、教练提案执行等并未因有页面而实现。新增修复和实际102项核心测试结果见 [AUDIT-V4.md](AUDIT-V4.md)。

## Status rules

- **已实现**: local interaction has a real data path and explicit success/error/cancel behavior; does not imply Apple validation.
- **部分**: only a subset exists, or read-only rendering is present without expected mutation.
- **未实现**: absent or a placeholder/unavailable notice only. Disabled buttons/menus are not implementation.
- **Apple验收待做**: applies independently to every SwiftUI row: Apple SDK type-check/build, simulator/device flow, accessibility, layout, permission denial/background/lock-screen. Linux parsing is not iOS compilation.
- This verification did not publish, read personal data, authenticate to a live server or execute macOS. Optional backend capabilities cannot silently transmit information.

## Views and navigation

| Upstream source | UI实现 | Actual coverage / missing UI interaction | 数据/算法/后端能力 | Apple验收 |
|---|---|---|---|---|
| `views/Home.jsx` | 部分 | HomeWorkoutViews.swift/HomeDashboardView：日历/当天记录、最新体重、累计次数/组、最近历史、自由开始/继续；已有HomeSchedule今日有效例程/队列及目标体重/变化率、日备注；新增近12周按真实次数热图；新增真实体重曲线/目标线、肌群筛选日历与原创MiniBodyMap | 本地汇总和只读有效计划推算；无自动跨段队列推进 | 待做 |
| `views/Workout.jsx` | 部分 | OpenGymNativeApp + HomeWorkoutViews：库选择、新增/修改/删除普通/计时/有氧/递减/rest-pause/双侧记录，显式完成两侧、三级note、动作顺序/删除、rest+30/skip、结束/取消；实际组计时暂停/恢复/按实际时长完成、布局、撤销/追加例程/动作替换/keep/负荷工具；不含自动superset推进/PR/进阶 | 持久计时UUID绑定、事务完成；无自动进阶/PR或自动归零完成 | 待做 |
| `views/FocusView.jsx` | 部分 | ActiveWorkoutView 单动作筛选；不是上游完整卡片滑动/plate/处方/跳过完成交互 | 共用录组core；上游卡片/推进未等价 | 待做 |
| `views/History.jsx` | 部分 | NativeHistoryView + HistorySessionEditor：日期/名称/动作ID筛选排序、休息日note、详情、重复/编辑/删除、草稿取消确认、补录默认追加/显式同日替换确认、PNG卡片分享；无全量媒体分享 | 本地修改/重复/删除可用；无服务器合并 | 待做 |
| `views/Plan.jsx` | 部分 | PlanLibraryViews/PlanTransfer：routine CRUD/复制/排序、周/日期分配、轮换队列重开/停止/完成状态、真实plan v1预览选取追加/周替换、4套starter及器械profile适配预览；打印/ShareLink源码已接；无自动跨段推进 | 真实bundle/starter/队列局部逻辑；复杂处方自动执行未实现 | 待做 |
| `views/RoutineEdit.jsx` | 部分 | RoutineDetailView/EntryEditor：动作增删替换排序、重命名、sg分组、基础目标/休息/note；已有图标/进阶策略/减量/热身/备选动作配置编辑；已有金字塔/强化等配置UI；无进阶执行或金字塔生成算法 | 配置持久化可用；进阶/金字塔算法未实现 | 待做 |
| `views/Library.jsx` | 部分 | ExerciseCatalogue + ExerciseBrowser/Detail：5632目录、英文instructions/desc、搜索筛选/收藏/分页、详情历史/alias/note、加入routine/custom CRUD、equipment profile联动/负荷工具；媒体/动画/多语言未迁移 | 真实元数据可用；无媒体下载/智能替换 | 待做 |
| `views/Stats.jsx` | 部分 | StatsBodyViews：范围、8指标切换（容量/top/Epley1RM/相对bw/failure reps/RIR/周组数/每组线）、身体入口、原生文本及图形PDF范围/选项/分页预览分享；无完整恢复疲劳/计划对照引擎 | 有限真实指标并说明过滤边界；完整恢复/疲劳和器械语义缺失 | 待做 |
| `views/Muscles.jsx` | 部分 | NativeMusclesView：原创正/背18肌群点选→真实tg/sm别名筛选→详情；NativeTrainingDistributionView组数图；没有加权恢复地图 | 真实主/次肌群目录筛选及简单计数；无加权/恢复模型 | 待做 |
| `views/StructuralBalance.jsx` | 部分 | NativeStructuralBalanceView：上游参考表、有限普通组估算、切换模板/替换动作；不支持完整器械/单侧/辅助/自重语义，非诊断 | 有限估算；完整器械语义缺失 | 待做 |
| `views/Measurements.jsx` | 部分 | NativeMeasurementsView：按日增改删/冲突/曲线，自定义新增/启用/改名/同类单位/删除定义，保留孤立历史字段；无全量同步归一化 | 本地CRUD/单位转换；无sync merge | 待做 |
| `views/ProgressPhotos.jsx` | 部分 | NativeProgressPhotosView：PhotosPicker导入、本机JPEG存储、事务删除/重试、双图slider遮罩对比；旧服务器媒体不下载，JSON不含图片 | 独立本机照片；无原blob同步/打包备份 | 待做 |
| `views/CheckIn.jsx` | 部分 | NativeCheckInView：卡列表/排序/编辑/删除、QR照片识别/生成、AVFoundation帧经SwiftUI Image显示并用Vision实时识码、权限拒绝/取消、lastGymCardId；支持部分CoreImage条码格式，未知格式保留不伪造；亮度未处理 | QR照片与实时识码源码已写；支持格式原生生成，非全部条码；真实相机能力需实机验收 | 待做 |
| `views/Settings.jsx` | 部分 | SettingsCoachViews：子页/搜索、偏好保存、equipment、JSON/CSV、问卷、平台状态；许多选项仅存储不生效，见子页矩阵 | 配置保存与有限功能联动；不能等同全部生效 | 待做 |
| `views/WatchSettings.jsx` | 部分 | NativePlatformSettings：手动连接检查、手表显示偏好/状态/错误；无真实watchOS训练界面 | WCSession激活源码已写；无训练快照或watchOS target | 待做 |
| `views/GymReminder.jsx` | 部分 | 本地地点CRUD与授权状态入口；NativeGymPlaceEditor既有地点编辑、MapKit显式开启/查询/点选、一次定位及取消 | 本地保存，位置权限请求；无地理围栏调度 | 待做 |
| `views/Login.jsx` | 部分 | NativeAccountView：密码登录/注册/找回、App配对和通行密钥一次码区分、账户安全、Passkey系统认证/创建/重命名/删除 | 真实ASAuthorization请求源码及协议fixtures；非空excludeCredentials明确拒绝，需AASA/Associated Domains/RP；真实认证未测 | 待做 |
| `views/MobileOnboarding.jsx` | 部分 | NativeRootView首次启动gate+NativeFirstRunView四步/跳过/导入/账户/权限入口；完成事务保存 | 本地状态机与OnboardingPolicy测试；不自动授权或连接 | 待做 |
| `views/PermissionSteps.jsx` | 部分 | NativePlatformSettings：Health/通知/定位主动请求、usage key缺失和拒绝状态、测试通知取消 | 原生系统API源码已写；无健康数据读写/正式提醒排程；取消测试通知generation源码已复核 | 待做 |
| `views/CoachSetup.jsx` | 部分 | NativeCoachSetupView运行方式/模型/数据类别本地草稿；NativeAdminCoachView provider/model/baseURL/凭据/限额显式表单 | 草稿不激活执行器；管理员手动服务请求，无本地provider引擎/真实联调 | 待做 |
| `views/CoachIntake.jsx` | 部分 | NativeCoachSettings本地问卷保存及隐私说明；非完整consent+远程生成流程 | 仅本地问卷；不授权上传 | 待做 |
| `views/CoachChat.jsx` | 部分 | NativeCoachViews结构化聊天历史/提案/复盘/问卷/cadence/cohort、逐次披露确认后手动AI请求 | 提案仅本地审阅不应用不resolve；无自动调度或训练同步；身份切换取消清状态、同群阈值与分享变更隐藏旧统计已源审 | 待做 |
| `views/Admin.jsx` | 部分 | NativeAdminViews typed用户概览/详情/历史导出、邀请/审计分页、角色/禁用/删除/所有权显式确认 | typed服务协议；不替代后端授权校验，真实服务未测 | 待做 |
| `views/AdminCoach.jsx` | 部分 | NativeAdminCoachView typed运行概览/provider/model/凭据连接断开/限额/模型列表/最近运行 | 显式协议请求与ack检查，未真实访问AI或服务器 | 待做 |

App route inventory (from `App.jsx:293–317`): `/home`, `/checkin` (conditional), `/plan`, `/plan/r/:id`, `/workout`, `/stats`, `/history`, `/library`, `/muscles`, `/structural-balance`, `/progress-photos`, `/measurements`, `/settings`, `/settings/:page`, `/coach`, `/coach/intake`, `/coach/proposal` redirect, `/coach/setup`, `/admin` guarded, unknown-route home fallback. Login/onboarding/permissions gate route rendering. Native now has 6 independent NavigationStack tabs; settings owns data import/export. Backend/admin/permission screens are not automatically equivalent routes.

Cross-cutting route interactions: history editor exit-save guard, back destination/scroll restoration, active session persistence, tabs hidden during workout/coach/onboarding, global modal stack and toast/errors, deep links/device link, system theme/language changes. No parity claim yet.

## Settings subpages

Source: `views/settings-pages.js` lists the real page/search rows; flags change visibility by guest/web/mobile/iOS.

| Page | 状态 | Review target |
|---|---|---|
| `workout` | 部分：restSec、collapseCompleted、skipCompleted手动导航、keepAwake保存恢复、wc chips/muscleMap真实生效；其它仍部分 | rest/cluster/warmup timer, RIR/RPE, reference, layout/collapse/skip, weigh-in, awake, media |
| `alerts` | 部分：保存偏好，无声音/触感执行 | sound/vibrate/silent mode and test |
| `reminders` | 部分：保存偏好、主动权限与可取消测试通知；无正式提醒调度 | push/local permission, schedule and test |
| `plan` | 部分：计划页编辑固定周/轮转；非执行排程 | fixed week/rotation, week start, starter plan |
| `units` | 部分：语言等偏好、kg/lb数值转换（不支持barWeights覆盖时拒绝）；非完整单位/语言呈现 | language, English names, kg/lb, decimals, speed, 1RM, warmup volume |
| `equipment` | 部分：逐规格plates/DB无库存与预设/barDefaults/equipProfiles草稿编辑；负荷工具片数/余量已接，无完整训练自动步进 | plates/dumbbells/bars/profiles/filter |
| `look` | 部分：偏好保存；theme/accent已接根view；不含完整首页定制 | theme/accent/icon/body diagram/figure/check-in/body weight/status |
| `coach` | 部分：结构化问卷/旧对话/提案/复盘/逐次披露后手动AI请求；无自动调度 | provider/key/model/privacy |
| `watch` | 部分：WCSession连接/状态与偏好；无watchOS target | Watch connection/settings |
| `data` | 部分：JSON导入导出/普通组CSV/重置/文件夹即时快照、外部CSV预览；ZIP/CSV语义映射写入/自动定期备份未实现 | JSON/ZIP import/export, CSV/PDF, external app/Hevy, backup folder, media, reset |
| `about` | 部分：版本/许可链接；平台升级未实现 | version/license/source/update/platform links |
| `account` | 部分：NativeAccountView密码/Passkey/恢复/配对/邮箱/退出删除；非空exclude等受限 | sync/passkeys/password/device linking/signout/delete/disconnect/admin |
| `advanced` | 部分：偏好保存但多数不生效 | workout fine tuning |
| `gym` | 部分：本地地点，无地理围栏 | gym list/location/reminder |
| `gym-edit` | 部分：MapKit点选/查询、一次定位、编辑/取消；无地理围栏 | location editor |
| `themes` | 部分：Halloween原生横条装饰及auto/on/off、workout/colors；原图层动画未复刻 | seasonal choices/workout/colors |

## Sheets and dialogs

The following inventory records every named UI-producing component/flow in `sheets.jsx`, not just exported helpers. Internal presentational helpers and data functions are excluded; source anchors permit checking exact behavior. Current statuses are conservative; UI-source checks are not runtime acceptance.

| Component / flow | Source | 状态 |
|---|---|---|
| `ConfirmDialog` | `sheets.jsx:87` | 已实现（局部）：系统确认覆盖导入/取消/删除；具体业务流程不全
| `MenuSheet` | `sheets.jsx:141` | 部分：原生菜单，只含已接入操作
| `StarterPlanChooser` | `sheets.jsx:213` | 部分：4套真实starter预览选择/重复复用/按profile适配；明确展示替换和移除数量
| `BwSheet` | `sheets.jsx:305` | 部分：按日体重编辑+NativeSessionWeighIn可选称重/跳过，不假记历史
| `WeighIns` | `sheets.jsx:405` | 部分：真实历史与删除
| `ImportSummary` | `sheets.jsx:452` | 部分：真实JSON记录/组/日期/ID冲突及整份替换确认；不是合并 |
| `HevyImportSheet` | `sheets.jsx:567` | 部分：NativeHevyImportView固定源GET分页/进度/类别/详情+CSV映射预览；无语义写入 |
| `GoalSheet` | `sheets.jsx:751` | 部分：HomeGoalsSection目标体重/变化率真实保存，无建议引擎 |
| `BarWeightEditor` | `sheets.jsx:786` | 部分：NativeLoadToolsView手动杆重/库存配重显示/余量
| `DbLoadPicker` | `sheets.jsx:869` | 部分：默认dbLoad配置；free/add/swap/routine新目标已stamp，cfg优先
| `StackEditor` | `sheets.jsx:886` | 部分：单动作档位增删/等差生成
| `BarWeightSheet` | `sheets.jsx:938` | 部分：NativeLoadToolsView按器械/单位默认杆重、快选/0无杆/恢复默认/保存；非所有loadKind语义 |
| `PlateInventorySheet` | `sheets.jsx:954` | 部分：每规格对数/自定义规格/标准恢复草稿+确认；共享PlateInventory默认6对/全零明确无片契约
| `DumbbellInventorySheet` | `sheets.jsx:984` | 部分：库存列表/no-dumbbells/空列表解除限制/上游单位预设，确认保存
| `BarDefaultsSheet` | `sheets.jsx:1037` | 部分：barDefaults保存
| `OneRM` | `sheets.jsx:1073` | 部分：8公式计算工具；非器械语义校正PR
| `ExerciseDetail` | `sheets.jsx:1129` | 部分：英文instructions/desc、alias/note、历史、负荷工具；无媒体
| `ExerciseHistory` | `sheets.jsx:1193` | 部分：动作历史列表、本次/上次实际已完成组对照
| `AddToRoutine` | `sheets.jsx:1263` | 已实现（本地）
| `CustomExForm` | `sheets.jsx:1300` | 部分：文本字段CRUD，无媒体上传
| `ExercisePicker` | `sheets.jsx:1464` | 部分：真实搜索/筛选，无上游全部智能替换策略
| `swapActiveWorkoutExercise` | `sheets.jsx:1611` | 已实现（本地）：动作替换确认/事务 |
| `swapActiveWorkoutToBackup` | `sheets.jsx:1631` | 部分：已配subs快捷选择+明确清组确认；不搬移备用动作处方 |
| `swapGroupSheet` | `sheets.jsx:1686` | 部分：同主要肌群前30项快捷选择；非上游完整器械/等价分组 |
| `EquipmentProfileSheet` | `sheets.jsx:1704` | 部分：本地档案CRUD
| `ProgressionFields` | `sheets.jsx:1770` | 部分：配置保存，不执行进阶 |
| `BackupsSheet` | `sheets.jsx:1867` | 部分：备选动作配置 |
| `ExConfig` | `sheets.jsx:1892` | 部分：基本及高级处方配置/进阶/金字塔字段编辑；不执行算法
| `glyphPicker` | `sheets.jsx:2384` | 部分：例程图标选择 |
| `EffortPicker` | `sheets.jsx:2411` | 部分：六档/精确RIR或RPE/清除/取消草稿、热身禁failure；无自动完成，待Apple运行 |
| `exportPlanFile` | `sheets.jsx:2484` | 已实现（本地）：真实plan v1导出 |
| `printWholePlan` | `sheets.jsx:2496` | 部分：原生文本预览/ShareLink/系统打印；打印待Apple验收 |
| `PlanImport` | `sheets.jsx:2515` | 部分：真实plan v1预览选取/追加ID/周替换
| `DayOverride` | `sheets.jsx:2549` | 部分：日期覆盖
| `DayNote` | `sheets.jsx:2621` | 未接线：编辑视图与核心写入方法没有产品路径，2026-12-17 作为死代码删除；只读展示不受影响 |
| `DayAssign` | `sheets.jsx:2660` | 部分：固定周分配
| `WorkoutDateEdit` | `sheets.jsx:2694` | 部分：历史草稿日期编辑；起始delta平移/未来时间拒绝回归已过
| `WorkoutDurationEdit` | `sheets.jsx:2730` | 部分：历史分钟编辑；起始delta平移/未来时间拒绝回归已过
| `WorkoutDetail` | `sheets.jsx:2763` | 部分：详情/重复/编辑/删除，无全量媒体分享
| `ShareWorkoutImage` | `sheets.jsx:2936` | 部分：ImageRenderer真实PNG卡片预览/ShareLink；非上游完整样式
| `Calendar` | `sheets.jsx:3028` | 部分：原生日历筛选/12周真实次数热图；非原全部日历交互
| `startFlow` | `sheets.jsx:3112` | 部分：自由开始，可单routine开始，已支持追加routine合并、开始前可选称重/跳过
| `repeatWorkout` | `sheets.jsx:3144` | 已实现（本地；core回归已过）
| `LogPastWorkout` | `sheets.jsx:3174` | 部分：默认追加/显式同日替换选择+确认
| `SameDayChoice` | `sheets.jsx:3224` | 已实现（本地）：明确选中同日记录并确认原子替换
| `AddRoutineToSession` | `sheets.jsx:3277` | 已实现（本地）：保留已完成记录追加例程 |
| `ExerciseNote` | `sheets.jsx:3331` | 已实现（本地）
| `SetNote` | `sheets.jsx:3390` | 已实现（本地）
| `SessionNote` | `sheets.jsx:3429` | 已实现（本地）
| `RenameWorkout` | `sheets.jsx:3456` | 已实现（本地）
| `SupersetSettings` | `sheets.jsx:3492` | 部分：routine sg分组，无执行推进
| `WorkoutComplete` | `sheets.jsx:3522` | 部分：完成统计/PNG分享/保留动作/下一计划；无PR/进阶预测
| `saveWorkoutEdits` | `sheets.jsx:3534` | 部分：原记录编辑清理陈旧指标
| `exitWorkoutEdit` | `sheets.jsx:3574` | 部分：草稿取消确认/禁止交互关闭
| `LastAndNext` | `sheets.jsx:3613` | 部分：下一计划/剩余队列+NativeLastAndNext实际组对照；无自动进阶建议 |
| `CardioDone` | `sheets.jsx:3638` | 部分：计时按实际时长完成及显式手动录入 |
| `KeepInRoutine` | `sheets.jsx:3655` | 已实现（本地）：目标例程选择/确认 |
| `FinishSummary` | `sheets.jsx:3675` | 部分：真实统计/下一计划/keep/分享；无PR建议 |
| `finishWorkoutSheet` | `sheets.jsx:3718` | 部分：结束确认/摘要/keep；无PR和自动进阶建议

Additional view-local sheets: Measurements → ManageMeasurements/MeasurementLog; ProgressPhotos → AddPhotosSheet/PhotoView/ProgressCompare; CheckIn → CardSheet/CameraScan; CoachChat → CadenceSheet/CohortSheet/HistorySheet/ProposalDetail/ReviewCard/DebriefCard; Login/account device-link redemption. Measurements/ProgressPhotos/CheckIn 局部已实现，见上表；Coach提案仅本地JSON审阅与待实施草稿；device link显式协议表单已有，未做真实联调。

## Reusable component inventory

Each component below needs either a native equivalent or an explicit not-applicable decision. Source existence alone is not completion.

| Source | Current status / counterpart |
|---|---|
| `components/Animations.jsx` | 未实现：未包含媒体包 |
| `components/AppIconRow.jsx` | 部分：真实Bundle配置枚举/UIKit变更回执；尚无备用图标资源 |
| `components/BackupFolderRow.jsx` | 部分：目录选择+即时JSON快照；非定期备份 |
| `components/BodyMap.jsx` | 部分：原创Swift Shape正/背交互18肌群；非原解剖图和负荷着色 |
| `components/CameraScan.jsx` | 部分：Vision照片+VisionKit QR实时识码；支持/权限/取消路径已写，非全条码 |
| `components/ChatInput.jsx` | 部分：本地草稿，手动AI请求/取消本机等待；不能声称取消服务端推理 |
| `components/CoachConsentSheet.jsx` | 部分：逐次provider披露/immutable intent确认；无后台同意 |
| `components/CsvExportSheet.jsx` | 部分：普通已完成组CSV；非全部测量/媒体/高级组导出 |
| `components/CustomMedia.jsx` | 部分：用户自有本机JPEG/MP4/MOV/封面/说明/替换/撤销；无服务器媒体同步 |
| `components/CustomMediaField.jsx` | 部分：自定义动作本机媒体及HTTPS指南文字链接；不嵌网页/不下载旧blob |
| `components/DeleteAccount.jsx` | 部分：显式服务器操作/确认；未做真实联调 |
| `components/DurationWheel.jsx` | 部分：NativeDurationWheel分钟/秒草稿、清零/确认/取消，实际组计时独立 |
| `components/Elapsed.jsx` | 部分：TimelineView/持久计时；非所有背景系统行为 |
| `components/ErrorBoundary.jsx` | 部分：本地文件读取失败保留数据+重试 |
| `components/ExerciseAliases.jsx` | 部分：动作别名/note管理与搜索 |
| `components/ExerciseViewToggle.jsx` | 部分：cards/list/compact真实显示、focus选择；非完整手势 |
| `components/Heatmap.jsx` | 部分：TrainingActivityHeatmap近12周按日期真实次数/可点选；非疲劳图 |
| `components/Icon.jsx` | 部分：系统SF Symbols用于原生导航/动作图标，非原全部自定义矢量资产 |
| `components/LineChart.jsx` | 部分：Swift Charts真实8指标/身体曲线；非原全部交互 |
| `components/LostAccess.jsx` | 部分：找回/reset显式表单；非完整原页面 |
| `components/Media.jsx` | 部分：独立本机进度照片，不支持原远端blob |
| `components/MiniBodyMap.jsx` | 部分：原创18区域正/背Shape，计划/训练肌群显示；非疲劳解剖图 |
| `components/Modals.jsx` | 部分：原生sheet/dialog覆盖本地已实现流程 |
| `components/MuscleExplorer.jsx` | 部分：正/背肌群选择→目录主次肌群筛选；无图形权重/完整恢复模型 |
| `components/Passkeys.jsx` | 部分：ASAuthorization创建/认证流程与账户管理已写；非空excludeCredentials拒绝，系统运行待验 |
| `components/PasswordAuth.jsx` | 部分：手动服务请求，未验真实登录/会话 |
| `components/QrCanvas.jsx` | 部分：CoreImage QR及支持的条码格式；未知格式只读保留 |
| `components/QueueRow.jsx` | 部分：轮转队列重开/停止/完成状态；无自动跨段/教练队列 |
| `components/ReportSheet.jsx` | 部分：文本及原生图形PDF/范围/内容选项/详细组白名单/分页；非全器械负荷模型 |
| `components/RestTimer.jsx` | 部分：持久化deadline/TimelineView/+30/skip；无声音/通知/锁屏 |
| `components/Seasonal.jsx` | 部分：Halloween轻量装饰真实接Home/Workout；原蜘蛛/witch/蝙蝠图层动画未复刻 |
| `components/ServerSync.jsx` | 部分：手动状态/显式协议请求，不同步或自动merge |
| `components/SessionMuscles.jsx` | 部分：WorkoutMuscleOverview已完成动作主要肌群条目计数，非加权容量 |
| `components/Stepper.jsx` | 部分：原生Stepper/输入，非器械可加载量步进 |
| `components/SwipeCards.jsx` | 部分：单动作focus/横向切换手势/前后按钮；非全部卡片推进语义 |
| `components/SwipeRow.jsx` | 部分：List swipeActions删除/复制 |
| `components/SyncBanner.jsx` | 部分：本地未连接说明，非实时sync状态 |
| `components/TabBar.jsx` | 已实现（本地导航）：6个独立NavigationStack tabs；训练页已有.toolbar(.hidden, for: .tabBar)源码；隐藏/返回恢复仍待Apple验收 |
| `components/TimerFlash.jsx` | 部分：前台休息归零banner，不闪烁；skip不误报完成，后台不保证 |
| `components/Toast.jsx` | 部分：repo保存成功后NativeSaveToast/自动关闭+错误alert；非所有业务toast |
| `components/WeightRate.jsx` | 部分：目标变化率输入保存；非趋势预测 |
| `components/WorkoutChips.jsx` | 部分：相邻超级组chips/完成与partial sides状态/scroll选择；不自动执行处方 |
| `components/WorkoutMedia.jsx` | 部分：每训练最多6本机附件/真视频播放/封面/说明/移除撤销；原文件保留未清理 |
| `components/WorkoutScrollAnchor.jsx` | 部分：前后动作按钮显式scrollTo锚点；未自动superset推进 |
| `components/WorkoutSettingsSheet.jsx` | 部分：即时layout/default rest/collapseCompleted/skipCompleted/keepAwake/chips/muscleMap真实生效；非全部训练偏好 |
| `components/WorkoutThumb.jsx` | 部分：本机媒体缩略图/视频封面入口；不下载旧远端媒体 |
| `components/ui.jsx` | 部分：系统组件对应大部分基础视觉，未Apple验收 |

## Regression gate / highest-risk interactions

1. Every mutation uses repository transaction, persists before observable success, and error leaves prior state intact. Export before any destructive reset/import/delete.
2. Unsupported imported active workout remains exportable and cancellable; cancellation never removes history. Unknown fields and metrics preserved; no reinterpretation of timed/side/drop/cluster/superset as reps.
3. Navigation back/cancel from editors does not silently write; repeat taps do not create duplicate workouts. Historical editor avoids creating another record accidentally.
4. kg/lb and km/h/mph are conversions, not label changes; assisted-machine strength direction differs. Null/missing is not zero. Dates and timestamps have separate meaning.
5. Calendar day duplicates/backfill/measurement conflicts require explicit policy. Routine edits preserve identity and unknown fields.
6. Imported preferences do not masquerade as actually enabled permission/backend/network features. Fake key-test/sync/chat success is prohibited.
7. Charts need actual filtered/calculated data and empty/error states; body image placeholders are not muscle maps.
8. Media license and personal-photo storage/export/delete constraints remain explicit; no exercise images copied without license review.
9. Every sheet: open → cancel/back → reopen; invalid entry → correction; save failure; repeated submit; destination after dismiss.
10. Final gate: Linux core tests, full Swift syntax parse, manual cross-file symbol/API audit; separately list Apple SDK/device checks never run.

## Final independent verification — 2026-10-31 06:38 UTC

Reviewer actually ran `bash scripts/check-all.sh` on the frozen source: **exit 0; 90 tests in 15 suites**, catalogue/plan linked-model verification, **7 HomeSchedule + 8 HomeVisualData + 5 NativeReportData actual-source assertions**, localization exact-source/schema checks and all iOS Swift source syntax passed. Catalogue: **5,632 unique records**; localization: **159 exact static keys, 18 exercise-name packs**, with **1,498 unmatched and 28 ambiguous candidates** explicitly untranslated.

No known P1 source-review blocker remains. The inventory mismatch and all previously reported active-review items are closed in source and applicable tests. No Apple SDK typechecking/build, simulator/device/visual/lifecycle/permission acceptance or real server/Hevy/AI authentication was performed. A Linux parser pass does not establish SwiftUI type correctness or iOS runtime success.

Evidence files: `docs/native-model-verification.log`, `docs/swiftui-parse.log`, `docs/localization-coverage.json`; reproducible command `bash scripts/check-all.sh`. Core tests and model checks use synthetic data/local files, not the user's accounts.

Checkpoint history (superseded by the final run): 06:10 = 43 tests; 06:21 = 65 tests; 06:29 = 78 tests. These are recovery milestones, not additional current blockers or claims of Apple acceptance.

## Closed review findings

- Unknown mode/unit validated before normalization; unsupported imported active workouts remain exportable/cancellable without history loss.
- Historical timestamps shift by start delta; date-only edits retain exact sub-minute duration; future timestamps rejected. Same-day replacement is explicit and transactional.
- Timers bind workout/unique set IDs across reordering, reject deleted targets, persist pause state; finish/cancel/import clear stale timer. No fabricated elapsed completion.
- iOS 26 glass button style now has an iOS 17-compatible availability fallback; compact layout honors saved fallback.
- Photo delete uses rename→index commit→cleanup with rollback/retry; QR callbacks use sheet-generation tokens and retain original formats.
- Mixed custom measurement unit kinds stay read-only, retain their original objects, and are excluded from charts; ordinary metrics filter unsupported entry semantics and invalid dates.
- Server disconnect/bootstrap/logout replace ephemeral URLSession; captured transport plus generation checks prevent stale identity/results. Remote cancellation is not falsely reported as rollback.
- Notification cancellation uses unique ID/generation; CSV formula-leading text is neutralized with core regression coverage; file import checks size first.
- Plan imports validate custom objects/substitute references, convert warmup weights and remap custom IDs. Configuration editing never claims progression execution.
- Closed inventory cross-module P1: no numeric plate keys means the upstream standard six pairs, while numeric keys with all zero counts mean no plates. Shared resolver/tests reject malformed outer containers.
- Private media reads are bounded, cleanup failure names residual files, failed undo/caption saves retain drafts, and media is excluded from system backup before the library becomes usable.
- Report preview/export limits fail explicitly without silent truncation; earlier-record comparison requires known positive timestamps.
- Location requests check usage descriptions and bind callbacks to the current manager; cancellation cannot adopt a prior request.
- Device links queue for explicit review without replacing existing flows or authenticating automatically. Optional session weigh-in does not copy old weight or fabricate weight-history entries.

## Remaining source UI vs capability gaps

**Final source reachability conclusion (06:37):** The inventory contains **24 upstream view categories, 16 settings categories, 59 named sheets/flows and 47 reusable components**. Every inventoried view/settings category and named sheet/flow now has a reachable native counterpart or an explicitly constrained native flow. No entirely missing view/settings/named-sheet entry remains in this inventory. This means source-level UI coverage, **not** complete behavior, visual equivalence, backend migration, or Apple acceptance.

**What remains is precisely separated:**
- Inventory controls now cover pair counts/custom sizes/standard reset, dumbbell no-equipment/empty-unrestricted/presets/text editing, bar defaults and explicit confirmation. Shared plate resolution distinguishes stamped default six-pair inventory from all-zero custom counts; malformed containers do not fall back to invented inventory.
- Hevy API-key/complete-pagination progress/category/detail preview UI exists; actual semantic conversion/merge/write remains intentionally unavailable. A disabled write button is **not** counted as implemented import capability.
- Device-link strict URL parsing, pending banner, explicit confirmation, isolated account prefill and root route cleanup exist. Universal Link entitlement/AASA/platform invocation are untested; links never trigger automatic authentication.
- Localization completeness and remaining upstream prose gaps are tracked in [LOCALIZATION.md](LOCALIZATION.md); the older counts above apply only to the dated checkpoint.
- Alternate App Icon selection API/UI exists but this source bundle has no alternate-icon assets. Native Halloween decoration and exact season switches exist; original spider/witch/bat animation layers are not reproduced. Restricted catalogue image/animation assets are intentionally not copied. These are resource/visual gaps, not absent screens; user-owned local media UI exists.
- Card gestures/manual previous-next/scroll anchors, effort/duration pickers, chips, mini body maps, heatmap, weight curve, report range/content selectors, accounts, Coach review and typed Admin have concrete implementations. Passkey registration with nonempty excludeCredentials remains an explicit adapter limitation, not a missing form.

**Underlying capability gaps, even where UI exists:**
- Coach proposal application/rollback/remote resolve, complete conversation synchronization and automatic review scheduling; local review drafts are not applied plans.
- Automatic PR/progression/warmup/pyramid/intensifier execution, superset alternation and queue cross-segment advancement.
- Full fatigue/recovery/strength-decay and equipment-aware load semantics. Current limited metrics disclose omissions.
- Training sync/merge, server-media integration/ZIP restoration, third-party CSV or Hevy semantic import (preview is not import).
- watchOS app and workout transport, Health data read/write, recurring workout notification/geofence scheduling and Live Activity.
- Real server/AI interoperability and all Apple runtime acceptance.

Home schedule/goals/day notes, completion summary/next/keep/PNG sharing, actual persisted set timers, add-routine/swap/undo, real plan transfer/starter adaptation and load tools now have concrete source implementations. They are not still marked as placeholders, but none of those source checks establishes Apple runtime success.

