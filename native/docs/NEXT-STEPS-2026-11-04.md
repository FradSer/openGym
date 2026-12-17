# 2026-11-04 后续实施计划

依据：`PARITY-GAPS-2026-11-04.md`（18 项影响排序差距）与 `PARITY-2026-11-04.md`（已接线部分）。
本轮并行 workflow 正在接线若干"源码存在但未接线"模块；完成状态以最后全量 `swift test`、
`check-all.sh`、Xcode build 和 UI tests 为准，不以文件存在为准。

## P0：正确性与核心训练等价

| 项 | 要改的文件 | Given / When / Then | Done 判据 |
|---|---|---|---|
| 自动超级组 UI 推进 | `iOS/OpenGymNative/OpenGymNativeApp.swift`、`Sources/OpenGymCore/SetSemantics.swift`、`iOS/OpenGymNative/WorkoutControls.swift` | Given `sg="g1"` 两动作各 2 组；When 勾完动作 0 第 1 组；Then `active.cur` 到动作 1、轮末启动 `restSecFor` 的休息、重复勾选不重放导航 | 训练页去掉"不自动推进"文案；UI test 断言 cur 与休息 |
| 真实服务器读回与自动同步 | `iOS/OpenGymNative/SettingsCoachViews.swift`、`Sources/OpenGymCore/ServerSync.swift` | Given 服务器 rev=N；When 同步；Then GET rev/data 后 PUT 带 `baseRev=N`/`baseWid`，409 合并≤2 次，UI 显示真实结果 | `baseRev` 不再为 nil；本地 api 实例联调通过；token 不入导出 |
| PR / e1RM 呈现 | `Sources/OpenGymCore/WorkoutRepository.swift`、`iOS/OpenGymNative/WorkoutControls.swift` | Given 历史 1RM 100；When 8×90 完成；Then finish summary 显示 New PR / Best estimated 1RM，偏好公式生效 | `e1prs` 写入并有核心回归测试；统计曲线用 `OneRM.e1rmSeries` |
| Coach 应用/撤销/resolve | `iOS/OpenGymNative/NativeCoachViews.swift` | Given 2 条提案；When 应用 1 条；Then 原子写入、生成 undo、再撤销精确恢复，且仅本地成功后 POST resolve | 不改写训练历史；本地失败不谎称远端已处理 |
| 队列自动跨段 | `Sources/OpenGymCore/WorkoutRepository.swift`、`iOS/OpenGymNative/PlanLibraryViews.swift` | Given 队列 push/pull/legs；When Push 完训；Then `queueNext` 指向 pull 且首页今日例程同步 | "重开"与"推进"语义分离；weekTally 同步 |

进度（2026-12-17）："自动超级组 UI 推进"与"队列自动跨段"已完成，规则对齐上游 1.4.7，落点与验收证据见
`PARITY-2026-11-04.md` 的同日小节。P0 其余各项：

- 真实服务器读回与自动同步：读回与真实 `baseRev`/`baseWid` 已接（`PARITY-2026-11-04.md` 12:30 小节），自动同步仍未接。
- PR / e1RM 呈现、Coach 应用/撤销/resolve：已接（同一小节）。

## P1：数据与平台功能

| 项 | 要改的文件 | Given / When / Then | Done 判据 |
|---|---|---|---|
| CSV / Hevy / 测量语义写入 | `SettingsCoachViews.swift`、`NativeHevyImportView.swift`、`StatsBodyViews.swift` | Given 公式注入文本/自定义单位/复杂组；When 导出再导入；Then 往返逐字段一致且无静默列丢弃 | 启用导入按钮；`CSVTransfer`/`HevyImport` 外部引用非零 |
| 热身/金字塔生成 | `RepositoryEditing.swift` | Given 含 pyramid + warmupSets 的例程；When 开训；Then 生成正确目标与重量阶梯 | 移除 blanket 拒绝，仅拒绝真正不支持结构 |
| 恢复/疲劳模型 | 新增 `Sources/OpenGymCore/Recovery.swift`、`StatsBodyViews.swift`、`MiniBodyMap.swift` | Given 昨日大重量胸训；When 打开 Stats→恢复；Then 疲劳%/倒计时/肌群着色与上游同输入一致 | 去掉"模型未移植"占位；parity 测试 |
| Live Activity / 锁屏 / 声音 / 触感 | 新增 WidgetKit/ActivityKit extension、`WorkoutControls.swift`、`NativePlatformBridge` | Given 锁屏活跃训练；When 勾组/休息归零；Then 锁屏显示倒计时、一声 chime、一次触感、取消不误报 | 真机或模拟器锁屏证据；extension target 编译 |
| 动作媒体 / ZIP / 照片同步 | `ExerciseCatalogue.swift`、新增 `MediaZIP.swift`、`SettingsCoachViews.swift`、`StatsBodyViews.swift` | Given 180px ZIP；When 导入；Then 尺寸/路径白名单通过后落盘，400px 或 `../` 明确拒绝 | 不违反受限媒体许可；不复制大尺寸素材 |
| Watch / Health | 新增 watchOS target、`SettingsCoachViews.swift` | Given 手表配对；When 手机勾组；Then 手表快照一致，手表勾组回写手机，完训写 Health | 双向桥测试；权限拒绝路径 |

## P2：验收与呈现

| 项 | 要改的文件 | Given / When / Then | Done 判据 |
|---|---|---|---|
| 本地化 / RTL / Dynamic Type / VoiceOver | `NativeLocalization.swift`、各 View、`Localizable.xcstrings` | Given de/ar + AX5；When 冷启动；Then 文案翻译、RTL 翻转、无裁切、Duo 焦点顺序 sidebar→内容 | 真机截图与 UI 断言；1,501 未匹配 key 有显式回退 |
| iPhone Duo 真机姿态 / 保留区域 / Split View | `DuoLayoutUITests.swift`、`docs/IPHONE-DUO.md` | Given 真机 Duo + 另一 App 分屏；When 闭合→半开→展开→桌面→旋转；Then 布局与状态连续、折痕/摄像头避开 | 真机/DeviceHub 记录；不再把启动参数冒充物理铰链 |
| Admin 复核与入口守卫 | `NativeAdminViews.swift`、`SettingsCoachViews.swift` | Given admin 会话；When 禁用账户；Then ack 后自动 GET 复核才显示成功，非 admin 无入口 | 本地隔离 api 联调；无生产写 |

## 纪律

- 受限 180px 媒体许可：未经明确授权不复制 `catalogue/media/`，不喂给 AI 工具，不提交大尺寸。
- 真实账号、生产服务、外部发布与删除操作需另行授权；本计划只做本地隔离验证。
- 每个功能先在现有测试文件补 Given/When/Then，再改实现，最后跑受影响测试 + 全量检查。
