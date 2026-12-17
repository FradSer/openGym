# 2026-11-04 React → SwiftUI 复刻差距审计（只读、穷尽式）

基准：上游 `frontend/src`（当前工作树）与 `native/`（当前工作树，含大量未跟踪新增文件）。
本文只写当前源码中可核实的差距，不复述 `UI-COVERAGE.md` / `PARITY-2026-11-04.md` 的完成声明。

## 审计方法与证据分级

- **"Swift 文件存在"不算功能成立。** 逐项检查：① 定义点；② 该定义在本文件之外是否被调用（`grep` 全仓 `*.swift`）；③ 调用是否接在真实 UI 动作/数据流上；④ 是否有可运行验证。
- **已验证的说法**（有可核实的日志/源码）：
  - `docs/swift-test.log`：`swift test`，**385 tests / 26 suites passed（后续接线切片新增用例后）**（2026-11-04 05:55）。这些是纯 Swift core 单元测试，输入为合成 `JSONValue`，不覆盖 SwiftUI 运行时、UIKit/Apple SDK 回调、真实网络。
  - `docs/native-model-verification.log` + `scripts/check-all.sh`：5,632 目录记录、plan 转换、HomeSchedule/HomeVisualData/Report 的 7/8/5 条真实源码断言、本地化 schema、`swiftc -frontend -parse` 全 iOS Swift 语法通过。**语法解析不是 Apple SDK 类型检查，也不是构建。**
  - `docs/VERIFICATION-REPORT.md` 记录一次更早的 **113 tests / 16 suites** 与一次 `xcodebuild ... BUILD SUCCEEDED`；`docs/PARITY-2026-11-04.md:46` 记录一次 iPhone Duo 目标的 `BUILD SUCCEEDED`。**这两条只有文档自述，仓库内没有对应的 xcodebuild 输出日志。**
  - 审计当时 `iOS/OpenGymNativeUITests/DuoLayoutUITests.swift` 只有 **2 个 `func test`**；后续已扩展为 6 个确定性测试，主线程最终 `xcodebuild -only-testing:OpenGymNativeUITests/DuoLayoutUITests test` 为 **6/0 failures**（见 `docs/PARITY-2026-11-04.md`）。
  - `iOS/screenshots/*.png`（11 张，2026-11-01/02）为 iPhone 18 Pro 模拟器的功能截图，**无一张 iPhone Duo 姿态截图落盘**；`docs/IPHONE-DUO.md:60` 的 `simctl io ... screenshot --display=1/3` 是文档自述，仓库内无截图文件可复核。
  - `native/docs/localization-coverage.json` 实测：`staticChineseCandidates 1688`、`matchedCount 159`、`ambiguousCount 28`、`unmatchedCount 1501`、`exerciseNameCounts` 18 包。
- **未验证的说法**：真实服务器联调、Apple 真机/物理铰链、`reservedRegions` 真实数值、外屏附件回调、与其他 App 的 Split View、锁屏/后台切换、VoiceOver 焦点顺序、Dynamic Type 全量、RTL、通知实际送达、HealthKit 真实读写、WebAuthn 真机、Hevy/AI 真实鉴权。以上一律记作"平台能力未验收"。
- **关键反向发现**：`PARITY-2026-11-04.md:8-30` 列出 10 个"并行复刻"的 core 模块。实测其中 **6 个在自身定义文件与测试文件之外零引用**：`OneRM.swift`、`CSVTransfer.swift`、`HevyImport.swift`、`WarmupPyramid.swift`、`CoachProposal.swift`，以及 `SyncMerge.swift`（仅 1 处，见 `SettingsCoachViews.swift:223`）。`ServerSync.swift`（3 处）、`WorkoutFlow.swift`（9 处）、`WorkoutHistory.swift`（6 处）、`Progression.swift`（5 处）确有接线。即该表的"复刻"多数是**孤立源码 + 单元测试**，不是产品功能。

状态分类严格使用：`已接线` / `源码存在但未接线` / `UI 存在但数据未接` / `完全缺失` / `平台能力未验收`。

---

## 差距清单（按用户影响从高到低）

### 1. 真实服务器集成 + cookie 会话 + 媒体同步
- **上游**：`frontend/src/lib/api.js:20-29`（同源 cookie 为主体，配对方用 `Bearer`）、`frontend/src/store/useStore.js` 的 `pushState`/`pullState`（debounce 自动推、409 自动合并重试）、`frontend/src/App.jsx:180-183`（每次登录同步 push 订阅）、`frontend/src/components/ServerSync.jsx`、`frontend/src/lib/api.js:195-228`（`apiUpload` 媒体上传）、`frontend/src/views/Settings.jsx:389`（离开服务器时导出）。
- **原生现状**：**源码存在但未接线 + 平台能力未验收**。`SettingsCoachViews.swift:209-237` 是唯一真实写入路径：用户主动点"手动上传本机状态"→ `ServerSync.push` → 409 时 `SyncMerge.mergeStates` → `replaceState`。`ServiceContracts.swift:30-32` 允许 `GET/PUT /api/data`。但：`baseRev: nil, baseWid: nil`（`:222`）不从 `/api/data/rev` 读取修订号；`NativeServerSession`（`:348-407`）是 `.ephemeral` URLSession + 内存 token，**明确不是 cookie 会话**，登录/配对只在账户页手动发请求；`NativeSyncTransport`（`:411-427`）只覆盖 `/api/data`，无 GET 读回、无自动同步、无定时/后台推送、无媒体上传。:`44` 页面自己写着"真实服务器联调尚未完成"。
- **用户可见后果**：两台设备不会自动同步；用户必须手动点上传，且每次都是全量覆盖式 PUT，无读回合并审阅；WebAuthn/cookie 登录后本机状态不会自动接管；自定义动作照片/视频永远不会上服务器，换设备即丢。`PARITY-2026-11-04.md:55-58` 已承认此边界。
- **最小下一步**：改 `native/iOS/OpenGymNative/SettingsCoachViews.swift`（`pushState`、`NativeServerSession`）与 `native/Sources/OpenGymCore/ServerSync.swift`、`ServiceContracts.swift`。先接 `GET /api/data/rev` + `GET /api/data` 读回，`baseRev`/`baseWid` 用真实值；把 `.ephemeral` 换成持久 `URLSession` 并接 `HTTPCookieStorage`/`URLCredential`；在 `TrainingStore.perform` 成功后加 debounce 自动 push；媒体走 `apiUpload` 等价的 multipart。
  - **Given/When/Then**：Given 本机与目标服务器各有不同 `exWeights` 且服务器 rev=N；When 用户在设置页点"同步"并触发一次上传；Then 客户端 GET rev 得到 N、PUT 带 `baseRev=N`，服务器返回 200 或 409→`mergeStates` 重试≤2 次，双方字段按 stamp 取新值，UI 显示真实 rev 与合并次数，且 `active` 与 token 均不写入导出 JSON。

### 2. 自动超级组 UI 推进
> **2026-12-17 已关闭**：规则先对齐上游 1.4.7，再接入产品路径，落点与验收证据见 `PARITY-2026-11-04.md` 同日小节。
> 逐侧勾选（两侧之间的切换暂停）与"撤销完成"保留正在跑的休息也在同日补齐；仍有的差异只有计时动作的判定不含上游按动作目录判断有氧的 `isCardio`。
- **上游**：`frontend/src/lib/supersetFlow.js:14-160`；`frontend/src/views/Workout.jsx:20`（导入）、`:1830-1906`（`setProgressHighWater`→`nextUnfinishedUnit`→`supersetFlowStep` 更新 `s.active.cur`、`roundDone` 启动休息）、`:1026-1033`（`advanceAfterTimedRest` 休息结束自动推进）、`:1869-1871`（`collapseCompleted` 折叠后把 `cur` 移到下一单元）。
- **原生现状**：**源码存在但未接线**。`WorkoutFlow.swift:172` 已有 `supersetFlowStep`，`SetSemantics.swift:103-143` 的 `completeActiveSet` **只接了休息秒数计算**（`restSecFor` / `warmupRestSecFor` / `ownSetRest`），不更新 `active.cur`、不推进单元、不处理 `roundDone`、`advanceAfterTimedRest`。全仓对 `supersetFlowStep`/`stepUnitIndex`/`nextUnfinishedUnit`/`advanceAfterTimedRest` 的调用**只在 `Tests/OpenGymCoreTests/WorkoutFlowTests.swift`**。`OpenGymNativeApp.swift:331` 页脚与 `:341` 明示"不会自动完成组或推进超级组"；`:299-305` 只有手动"上个动作/下个动作"按钮和 `move()`（`:299`）。`HomeSchedule`/`SetSemantics` 接了 `WorkoutFlow.queueOf` 等 9 处，但那是队列/休息，不是训练内导航。
- **用户可见后果**：做 A1/A2 超级组时，勾完 A1 组不会跳到 A2，必须手动点"下个动作"；组间倒计时归零不会自动前进；`collapseCompleted` 折叠后当前动作不跟着走。超级组训练节奏完全靠手动。
- **最小下一步**：改 `native/iOS/OpenGymNative/OpenGymNativeApp.swift`（`ActiveWorkoutView` 的完成按钮 → `store.perform` 后调用推进）与 `native/Sources/OpenGymCore/SetSemantics.swift`（`completeActiveSet` 内接 `WorkoutFlow.supersetFlowStep` 写 `active["cur"]`）；休息归零推进接 `WorkoutControls.swift` 的 `NativeRestControls`。
  - **Given/When/Then**：Given 活跃训练含 `sg="g1"` 的两个动作、各 2 组、`cur=0`；When 勾完动作 0 第 1 组；Then `active.cur` 变为 1 且滚动到该动作，`roundDone` 时启动 `restSecFor` 计算出的休息；再勾完动作 1 第 1 组应回到 `cur=0`；全部组完成后弹结束确认，重复勾选已完成组不重放导航（对齐 `Workout.jsx:1858` 的 `!progress.isNew` 分支）。

### 3. 队列轮换自动跨段推进
> **2026-12-17 已关闭**：读取规则对齐上游 1.4.7 的 `queue.ts` / `day-pick.ts`，完训时按 `rotation.js` 重开或推进，"开始新轮""停止当前轮"改走同一套规则；落点与验收证据见 `PARITY-2026-11-04.md` 同日小节。仍未移植：同步合并后的 `refillIfComplete`，以及编辑轮换定义时的即时推进。
- **上游**：`frontend/src/lib/queue.js:55-209`（`queueOf`/`queueDone`/`queueNext`/`queueView`/`weekTally` 与 DONE RULE）、`frontend/src/lib/rotation.js:258` `startNewPass`、`frontend/src/lib/history.js:505`（`queueNext` 参与记录归类）、`frontend/src/views/Plan.jsx:24,77-123,379-381`。
- **原生现状**：**源码存在但未接线 + 完全缺失（跨段）**。`WorkoutFlow.swift:258` 有 `queueNext`、`:209-321` 有 `queueOf`/`queueView`/`weekTally`；`HomeSchedule.swift:14-45` 与 `HomeAuxiliaryViews.swift:22-29` 接了只读队列与周计数。`PlanTransfer.swift:244` 有 `startNewPass`。但 `PlanLibraryViews.swift:266,278-284` 的"开始新轮"明确"从第一阶段重开"，且 `:278` 原文："**自动跨段推进尚未移植；重开按钮从第一段开始，不冒充下一段**"；`queueNext` 在完成训练时无人调用。
- **用户可见后果**：一轮 PPL 走完 Push 后，队列不会自动指向 Pull，周计划/首页"今日有效例程"停在旧段或需人工重开；`weekTally` 的 done/planned 与实际推进脱节。
- **最小下一步**：改 `native/Sources/OpenGymCore/WorkoutRepository.swift`（`finishRecordedWorkout` 成功后调用 `WorkoutFlow.queueNext` 写 `queue`/`rotation` 完成窗口）与 `native/iOS/OpenGymNative/PlanLibraryViews.swift`（把"重开"与"推进到下一段"分开）；复用 `WorkoutFlow` 现有 DONE RULE。
  - **Given/When/Then**：Given 轮换 `["push","pull","legs"]`、当前段 push 且 push 的例程今日已完成；When 结束该次训练；Then DONE RULE 判定后 `queueNext` 指向 pull，首页"今日有效例程"与 `weekTally.done` 同步 +1，且"重开"按钮仍显式从第一段开始、不静默改写历史。

### 4. PR / 估算 1RM 呈现与自动进阶
- **上游**：`frontend/src/lib/onerm.js:170-200`（`e1rmSeries`/`best1RM`/`is1RMRecord`，8 公式）、`frontend/src/sheets.jsx:42`（导入）、`:1071-1080` 1RM 工具、`:1198-1251` 历史曲线 PR 标记、`:2806`（历史行 PR 徽章）、`:3686-3690` `FinishSummary` 的 PR 数 + "New PR"/"Best estimated 1RM" 列表、`:2692` 编辑记录时重算 PR；`frontend/src/lib/finish-workout.js:69` `buildCompletedWorkout`；`frontend/src/views/Workout.jsx:1363` 完训后写下次处方。
- **原生现状**：**源码存在但未接线 + UI 存在但数据未接**。`OneRM.swift`（7 公式 + `is1RMRecord`/`e1rmSeries` 等）**零外部引用**；`WorkoutRepository.swift:141-164` 的 `recordPRs` 只做"本次最大重量 > 历史最大重量"的**重量 PR**，`:139` 注释明确"estimated-1RM record is computed by OneRM but is **not** written as a weight PR here"；`LoadToolsViews.swift:78` 与 `StatsBodyViews.swift:58` 用的是**旧的 `LoadCalculators` / `PerSetProgress`**（Epley 单公式、≤12 reps），不是 `OneRM.swift`。`WorkoutCompletionView`（`WorkoutControls.swift:106-119`）只有"训练已保存"+ 分享卡片，**无 PR 徽章、无 e1RM 新纪录、无下次处方**；`HomeAuxiliaryViews.swift:146,188` 明示"未计算新PR / 新PR/进阶建议未计算，不声称创纪录"。`Progression.nextPrescription` 只在 `RepositoryEditing.swift:160-205` **开训时**生成起步组接线，完训时推进 `exWeights` 后无下一周期处方回写。
- **用户可见后果**：用户破纪录后看不到任何提示，finish summary 没有 PR 区块；8 公式 1RM 偏好设置（`SettingsCoachViews.swift:47` 存 `oneRmFormula`）在统计/1RM 曲线里不生效；每次开训都从同一处方起步，重量不会按 linear/Greyskull/double/triple 规则自动进阶。
- **最小下一步**：改 `WorkoutRepository.swift`（`recordPRs` 调 `OneRM.is1RMRecord` 产出 `e1prs`）、`WorkoutControls.swift`（`WorkoutCompletionView` 渲染 PR/新 e1RM 列表，对齐 `sheets.jsx:3686-3690`）、`StatsBodyViews.swift`（1RM 曲线切到 `OneRM.e1rmSeries`）、`LoadToolsViews.swift`（8 公式）；完训路径接 `Progression.applyPrescription` 回写下一处方。
  - **Given/When/Then**：Given 历史某动作 1RM 估算 100 kg、`oneRmFormula="brzycki"`；When 完成一组 8×90 kg；Then finish summary 显示"New PR"与"Best estimated 1RM"，`WorkoutReadView` 该动作带 PR 徽章，统计曲线按 brzycki 而非 epley 出点；编辑该历史记录后 PR 标记重算并清除过期项（对齐 `sheets.jsx:2692`）。

### 5. Coach 提案应用 + 远端 resolve
- **上游**：`frontend/src/views/CoachChat.jsx:30`（`applyChangeSet`/`applyCreatedPlan`/`resolvePending`）、`:333-345`（`accept` 应用计划 + `resolvePending({accepted:['plan']})`）、`:413-434`（逐条 accept/reject + `resolvePending`）、`:190-202` 撤销、`:595` debrief resolve；`frontend/src/lib/coach.js` 与 `lib/coach-api.js`。
- **原生现状**：**源码存在但未接线**。`CoachProposal.swift:103 apply`、`:172 resolveBody`、`:181 rollback` **零外部引用**。`NativeCoachViews.swift:168-218` 的 `NativeCoachProposalView` 只把用户勾选写进 `nativeCoachReviews` 本地草稿；`:202` 原文："**仅保存本地选择/拒绝状态。未迁移安全计划应用、回滚快照与远端 resolve；不会标记计划已应用或远端已处理**"；`:212` 确认框写"远端待处理状态不会改变"。`ServiceContracts.swift:31` 虽允许 `/api/coach/pending/resolve`，UI 不发该请求。`PARITY-2026-11-04.md:59` 承认。
- **用户可见后果**：教练给出的计划/重量/目标修改，用户点"应用"后本机计划**不变**、服务器待处理提案也不清除，下次刷新同一提案反复出现；没有撤销快照，无法回滚。
- **最小下一步**：改 `native/iOS/OpenGymNative/NativeCoachViews.swift`（`NativeCoachProposalView.save`）与 `native/Sources/OpenGymCore/CoachProposal.swift`（接 `apply` / `CoachUndo` / `resolveBody`）；事务顺序为 `store.perform { replaceState(applied) }` 成功后才 `server.request("/api/coach/pending/resolve", ...)`，失败保留本地快照供撤销。
  - **Given/When/Then**：Given 一个含 2 条变更的待处理提案与一份本机备份；When 勾选 1 条并点"应用"；Then 本机 `replaceState` 原子写入仅该 1 条变更、生成可回滚 undo 快照、UI 显示"已应用 1 / 拒绝 1"，且仅在本地成功后才 POST `/api/coach/pending/resolve`；再点"撤销"时 `CoachProposal.rollback` 还原到应用前状态，期间已记录的新训练不被改写。

### 6. 动作媒体 / 动画包 / ZIP
- **上游**：`catalogue/media/`（**13,109 个文件**，180px 受限媒体）、`frontend/src/components/Animations.jsx:11` 与 `lib/anim-packs.js`（下载/卸载动画包）、`frontend/src/views/Settings.jsx:304-314`（`doExportZip` 打包 JSON + 全部媒体）、`:917`（"Export with photos & videos (.zip)"）、`:944`（`.json,.zip` 导入）、`frontend/src/components/Media.jsx` / `WorkoutMedia.jsx` / `WorkoutThumb.jsx`。
- **原生现状**：**完全缺失 + UI 存在但数据未接**。`find iOS -type f \( -name '*.png' ... \) ! -path '*screenshots*'` = **0 个**媒体资源；`ExerciseCatalogue.swift:2` 自述 "Generated metadata only ... No media"，5,632 条只有文本元数据。`SettingsCoachViews.swift:495` 对 `.zip` 只校验 PK 头后回 "**尚未实现受限媒体的安全解包与重定位；文件未导入**"；`:194` 页面"尚未移植"列出"媒体 ZIP 解包"。`NativeMediaViews.swift` 只管理**用户自行导入的本机 JPEG/MP4**，与目录媒体、服务器 blob 无关（`PARITY-2026-11-04.md:62`）。
- **用户可见后果**：动作库全是纯文字，无动作示范图/动画；从上游导出的带媒体 ZIP 备份在原生端无法恢复；用户自有媒体换设备即丢。
- **最小下一步**：先由发布机器按 `CLAUDE.md` 媒体许可约束决定是否合法复制 180px 媒体到 `native/iOS/Resources/`（**本审计不授权复制受限素材**），再改 `ExerciseCatalogue.swift`（按 id 解析 still/clip）、新增 `native/Sources/OpenGymCore/MediaZIP.swift`（安全解包 + 路径重定位 + 180px 尺寸校验）、`SettingsCoachViews.swift:495`（接导入写入）、`NativeExternalImport`（接 ZIP 分支）。
  - **Given/When/Then**：Given 一个含 `still/1234.png`（180px）与 `training.json` 的 ZIP；When 在"CSV / ZIP 文件导入预览"选中并确认；Then 每个媒体经尺寸/路径白名单校验后落盘到 app 私有目录、与 `customEx` id 关联，动作详情显示缩略图；对含 400px 图或 `../` 路径的 ZIP 明确拒绝且不写任何文件，原文件与本机备份保持不变。

### 7. 本地化（1,501 未匹配 key）
- **上游**：`frontend/src/locales/*.js`（21 语言、英文源 key）、`frontend/src/exercise-names/*.js`、`frontend/src/lib/i18n-core.js` / `i18n.js`、`frontend/src/App.jsx:160-167`（`effectiveLang` + `document.documentElement.lang` 实时跟随系统/配置语言）。
- **原生现状**：**UI 存在但数据未接 + 平台能力未验收**。`native/docs/localization-coverage.json` 实测 1688 候选中 **159 精确匹配 / 28 歧义 / 1501 未匹配**；`native/docs/LOCALIZATION.md` 明示 `Text(String)`、动态拼接、服务端文本**不会**因 xcstrings 自动本地化，且"未运行 Xcode 资源编译、Apple Bundle 运行加载、真实界面语言切换或 RTL 视觉验收"。`NativeLocalization.swift` 全文 19 行，只做 `locale()` 与 `ExerciseNames.json` 查表；`OpenGymNativeApp.swift:15` 用 `.environment(\.locale, ...)` 只影响 `Locale` 格式化，**不翻译中文硬编码字符串**。`SettingsCoachViews.swift:47` 的语言选项标题自己写着"语言（部分文案已翻译）"。
- **用户可见后果**：切成 en/de/ar 后界面仍几乎全中文；动态标题、错误文案、辅助说明不翻译；1,501 条 key 没有译文且未标注为"未翻译"，用户无法区分"已翻译"与"漏翻译"。
- **最小下一步**：改 `native/iOS/OpenGymNative/NativeLocalization.swift`（加显式 `LocalizedStringKey` 查表 helper）、逐文件把硬编码 `Text("...")` 改为查表；用 `scripts/localization-build.mjs` 产出全量 key 映射并消除 28 个歧义（带上下文）；`native/iOS/Resources/Localizable.xcstrings` 已在 `project.pbxproj:19,40` 的 synchronized Resources 组内，需真机编译确认 Bundle 加载。
  - **Given/When/Then**：Given 偏好 `lang="de"` 且在真机切换系统语言为德语；When 冷启动并进入首页/训练/设置；Then 所有可见静态文案为德语、缺失 key 回退英文而非静默中文，动作名按 `ExerciseNames.json["de"]` 显示、缺失 id 回退英文目录名；`ar` 下布局方向翻转且数字/英文名混排不截断（此项需真机 VoiceOver + RTL 验收）。

### 8. Apple Watch + Health
- **上游**：`frontend/src/lib/watch-sync.js`（658 行）、`lib/health-sync.js`（360 行）、`lib/health-connect.js`、`views/WatchSettings.jsx`、`App.jsx:389-410`（`startWatchSync` + `bindWatchAppActions` 的 start/weighIn/healthDeleted/patchSet/openWorkout 双向桥）。
- **原生现状**：**UI 存在但数据未接 + 平台能力未验收**。`SettingsCoachViews.swift:266-273` 的 Apple Watch 区块只有 `WCSession` 激活状态与 11 个 `@AppStorage` 偏好开关，`:272` 原文"这些选项仅留在本机；**原生 watchOS 目标/训练快照传输尚未实现，未发送到手表**"。`:274-278` Health 只调 `requestAuthorization`，`:277` "仅请求权限，不读取或写入健康记录……后台同步尚未实现"。仓库内**无 watchOS target**（`iOS/README.md:22` 明确 "no Watch targets"）。`NativePlatformBridge`（`:300-327`）只发 `session.activate()`，无 `sendMessage`/`updateApplicationContext`/`transferUserInfo`。
- **用户可见后果**：手表上看不到进行中训练、不能在手表勾组/称重；训练不会写入 Apple Health；心率/体重读不回；所有 Watch 显示偏好开关无任何效果。
- **最小下一步**：新增 `native/watchOS/` target 与 `WatchConnectivity` 双向协议；改 `SettingsCoachViews.swift`（`NativePlatformBridge` 加 `updateApplicationContext` 训练快照与 `sendMessage` tick 回写）、`WorkoutRepository.swift`（训练状态变更时推快照）、`NativeAccountViews`/`Info.plist`（HealthKit entitlement + 用途说明），并接 `HKWorkout` 写入与 `HKQuantityType` 读取。
  - **Given/When/Then**：Given 配对手表且本机有活跃训练；When 在手机勾完一组并等待 ≤2 s；Then 手表快照的已完成组数与手机一致；在手表勾组后手机 `active.entries[i].sets[j].done` 与休息截止时间同步更新；结束训练后 Apple Health 出现一条 `HKWorkout`，删除该历史时对应 Health 记录被移除（对齐 `App.jsx:403` `healthDeleted`）。

### 9. Live Activity / 锁屏
- **上游**：`frontend/src/lib/live-activity.js`（324 行，`buildLiveActivity`、4 KB 裁剪、`applyLiveEvents`、ActivityKit 插件）、`lib/widgets.js`（163 行）、`App.jsx:412-421`（`startWidgetSync` + `startLiveActivitySync`）。
- **原生现状**：**完全缺失**。`grep -rniE 'ActivityKit|LiveActivity|ActivityAttributes|WidgetKit|DynamicIsland' --include='*.swift' iOS/OpenGymNative Sources/OpenGymCore` 除注释外**零命中**。`OpenGymNativeApp.swift:331` 页脚"未实现……Live Activity"；`WorkoutControls.swift:28` "未实现锁屏提示"；`WorkoutInteractionViews.swift:85` "锁屏或后台不保证提示"。项目无 Widget/Live Activity extension target。
- **用户可见后果**：锁屏、灵动岛、桌面小组件看不到当前动作/剩余组数/休息倒计时；手机锁屏后训练信息完全不可见，必须解锁进 App。
- **最小下一步**：新增 `native/iOS/OpenGymLiveActivity/`（WidgetKit + ActivityKit extension，`` ActivityAttributes `` 含 upcoming sets/rest deadline），把 `lib/live-activity.js:114` 的 `buildLiveActivity`/4 KB 裁剪规则移植为 Swift；改 `OpenGymNativeApp.swift`/`SetSemantics.swift`（`completeActiveSet`、休息起止时 `Activity.update`），配 `Info.plist` `NSSupportsLiveActivities`。
  - **Given/When/Then**：Given 活跃训练且手机锁屏；When 勾完一组触发休息；Then 锁屏 Live Activity 在 1 s 内显示下一动作与倒计时，倒计时归零显示"Ready"但不自动勾组（对齐 `WorkoutControls.swift:28`），结束/放弃训练后 Activity `end` 并从锁屏消失；长动作名场景 payload ≤4 KB。

### 10. 通知 / 声音 / 触感
- **上游**：`frontend/src/lib/push.js`（Web Push/VAPID）、`lib/sound.js:91-187`（`beep`/`chime`/`vibrate`/`setPlayOnSilent`/`setNativeBuzzer`）、`lib/rest-alert.js`（255 行，iOS 原生 buzz 插件）、`lib/gym-reminder.js`（296 行，地理围栏）、`lib/nudge-check.js`、`App.jsx:116-126,180-183`、`views/GymReminder.jsx`、`views/Settings.jsx:1253-1322`。
- **原生现状**：**UI 存在但数据未接 + 完全缺失（产物）**。`SettingsCoachViews.swift:279-285` 只有"读取授权状态/请求权限/发送 5 秒后本地测试通知/取消测试通知"，`:285` 原文"测试通知独立于训练日提醒；**未实现上游提醒排程或远端推送**"。全仓无 `AVAudioPlayer`/`AudioServices`/`UIImpactFeedbackGenerator`/`CHHapticEngine`/`AVAudioSession`（`grep --include='*.swift'` 零命中）：`sound.js` 的 chime、rest-alert 的原生 buzz、`setPlayOnSilent`、silent 模式振动都无对应实现。`NativePlatformBridge:319-323` 的测试通知是唯一可排程通知，且是手动触发。`TimerFlash`/`RestTimer` 只是前台 banner（`WorkoutInteractionViews.swift:85`）。`UI-COVERAGE.md:59-60` 记为"部分：保存偏好，无声音/触感执行"。
- **用户可见后果**：休息结束、计时归零、训练日提醒、健身房到达提醒都不响不震；`alerts` 设置页的声音/振动开关只存值不生效；后台/锁屏完全无提醒。
- **最小下一步**：新增 `native/Sources/OpenGymCore/…`（或直接 iOS 层）`RestAlert.swift`（AVAudioSession + `AVAudioPlayer` chime + `UINotificationFeedbackGenerator`），改 `WorkoutControls.swift`（`NativeRestControls` 归零时触发）、`SettingsCoachViews.swift`（按 `soundOnSilent`/`vibrate`/`vibrateOnSilent` 读取偏好并应用）、`NativePlatformBridge`（`UNCalendarNotificationTrigger` 训练日排程 + `CLCircularRegion` 地理围栏，含权限拒绝路径）。
  - **Given/When/Then**：Given 授权通知、`sound=true,vibrate=true`、休息 5 s；When 勾组后切到后台并等待 5 s；Then 系统收到本地通知 + 一声 chime + 一次触感（静音模式按 `soundOnSilent` 决定），取消训练或跳过组时对应 pending 通知被移除、不误报完成；未授权时明确提示而非静默。

### 11. 恢复 / 疲劳模型
- **上游**：`frontend/src/lib/recovery.js`（560 行，`fatigueOf`/`strengthOf`/`anchorsByWorkout`/`resolveSetRir`）、`lib/recovery-view.js`（`fatigueStateOf`/`fatigueRecoveryMs`/`FATIGUE_READY_BELOW`）、`views/Stats.jsx:19,81,177,193-194,306-314`（BodyMap 疲劳着色、恢复倒计时、力量等级）。
- **原生现状**：**UI 存在但数据未接**。`StatsBodyViews.swift:955-1013` 的 `NativeRecoveryView` 有"平衡/恢复/力量"分段与真实工作组计数，但 `:1003-1004` 直接写死 `LabeledContent("疲劳百分比", value:"模型未移植，不提供估计")`、`("恢复倒计时","模型未移植，不提供估计")`，`:1011` "保留力量等级：模型未移植"；`:996` 明示不做上游 0.4 次要肌群权重。`TrainingActivityViews.swift:5,69` 明确"不是疲劳图"。仓库内无 `recovery.js` 等价实现。
- **用户可见后果**：Stats 的"恢复/力量"两屏是空的占位文字，没有疲劳百分比、没有"还需 X 小时恢复"、没有力量衰减曲线；用户无法判断某肌群是否可再练。
- **最小下一步**：新增 `native/Sources/OpenGymCore/Recovery.swift`（移植 `recovery.js` 的 set 级负荷→肌群疲劳、时间衰减、`strengthOf`/`STRENGTH_FLOOR`、`resolveSetRir`；`recovery-view.js` 的阈值与倒计时），改 `StatsBodyViews.swift:1000-1013`（接 `fatigueOf`/`fatigueRecoveryMs`）、`MiniBodyMap.swift` / `BodyMap` 等价视图（按 `FATIGUE_LEVELS` 着色），并在 `Tests/` 加 parity 用例。
  - **Given/When/Then**：Given 昨天一次大重量胸部训练、`now` 为 24 h 后；When 打开 Stats→恢复→胸；Then 显示 0–100 的疲劳百分比、"Ready/Recovering/Fatigued" 分级与 `fmtRecoveryIn` 倒计时，数值与上游 `fatigueOf(workouts, now)` 在同一合成输入上逐项一致；无记录时显示"无数据"而非 0% 绿灯。

### 12. PDF / CSV 报告
- **上游**：`frontend/src/lib/report-print.js:296-448`（`workoutPrintHTML`/SVG 图表/对比 delta/每组成绩单）、`lib/export-csv.js:20,123,131`（`WORKOUT_COLUMNS`/`workoutsCSV`/`bodyCSV` 含自定义测量列）、`lib/import-csv.js:1-27`（Strong/Hevy/openGym 别名 + 单位转换 + 第三方写入）、`components/ReportSheet.jsx:12-49`、`components/CsvExportSheet.jsx:22-71`、`views/Settings.jsx:917-920`。
- **原生现状**：**源码存在但未接线（CSVTransfer）+ UI 存在但数据未接（CSV）+ 已接线但功能受限（PDF）**。`CSVTransfer.swift`（精确表头、公式注入防护、`bodyCSV`、第三方别名）**零外部引用**；`SettingsCoachViews.swift:244-249` 的 `csv` 只有 `date,workout,exercise,weight,reps,unit` **6 列普通组**，走旧 `CSVExport.textCell`，`:25` 自述"CSV 仅包含已完成的普通标量组"；无 body/测量 CSV。`NativeExternalImport`（`:495`）对 CSV "**只支持预览**"，`:495` 明确"CSV 动作与模式映射未完成"。PDF 侧 `NativeReportCharts.swift:68-135` 确实用 `ImageRenderer` + `UIGraphicsPDFRenderer` + `PDFKit` + `ShareLink` 生成并预览，`NativeReportData.swift` 有真实过滤——**这是已接线**；但 `:46,72,159` 自述不含 PR/疲劳/完整器械模型、不是上游 `report-print.js` 的等价报告（无 SVG delta 对比、无每组成绩单白名单的完整等价）。
- **用户可见后果**：导出的 CSV 丢掉计时/递减/双侧/热身/RIR/测量与自定义列；第三方 CSV 与自家 body CSV 无法回导；PDF 是简化图表而非上游"每组成绩单"。
- **最小下一步**：改 `SettingsCoachViews.swift:244-249`（`csv` 换成 `CSVTransfer.workoutsCSV` / `bodyCSV`）、`NativeExternalImport`（`:495` 接 `CSVTransfer` 的 parse + 语义写入事务）、`NativeReportCharts.swift`（补 delta 对比与详细组白名单）；`CSVTransferTests.swift` 已有，补 product 层回归。
  - **Given/When/Then**：Given 含 `=1+1` 公式文本、自定义 `unit:'%'` 测量、dropset 组的一份本机状态；When 分别导出 workouts CSV 与 body CSV 再重新导入；Then 表头与 `WORKOUT_COLUMNS`/测量列名一致、公式前缀被中性化、复杂组不丢字段、往返后 `workouts`/`measurements` 与原件逐字段相同；第三方 Hevy CSV 的 `weight_kg`/`distance_km` 别名被正确映射且不静默丢弃未知列。

### 13. Measurements 完整语义
- **上游**：`frontend/src/views/Measurements.jsx:9-25,50-101,112-166`（`measurementUnit`/`fromMeasurementDisplay`/自定义 cm|in|%|kg|lb|none、0.001 kg 往返、孤立历史字段保留、单位转换限制）、`lib/measurements.js`、`lib/export-csv.js:131` `bodyCSV`。
- **原生现状**：**UI 存在但数据未接**。`StatsBodyViews.swift:253-436` 的 `NativeMeasurementsView` 有按日增删改、自定义定义（`:436` 仅 `id/name/unit/enabled`）、同类单位切换（`:293`）、曲线；`UI-COVERAGE.md:33,227` 记"混合单位种类只读保留、排除图表"。但 `CSVTransfer.swift` 的 `CSVCustomReading`/`bodyCSV` 未接入（见第 12 项），无"每读数携带 unit 以在缺定义备份中保义"的等价写回，也无 `sync merge` 归一化（`UI-COVERAGE.md:33`）。
- **用户可见后果**：带测量值的备份导出 CSV 后自定义列丢失；跨设备合并时自定义测量字段可能被旧值覆盖；切换 kg/lb 后自定义 kg/lb 字段的显示语义与上游不一致。
- **最小下一步**：改 `StatsBodyViews.swift:253-436`（写读数时落 `unit` 字段、按 `CUSTOM_MEASUREMENT_UNITS` 校验转换）与 `SettingsCoachViews.swift`（接 `CSVTransfer.bodyCSV`）、`SyncMerge.swift`（`measurements`/`customMeasurements` 逐字段 stamp 合并已存在但需接 UI 审阅）。
  - **Given/When/Then**：Given 一个 `unit:'lb'` 自定义字段与一条 0.1 lb 精度的读数；When 切换资料单位 kg↔lb 再导出/导入 body CSV；Then 显示值按该字段固有单位不变、读数 round-trip 不漂移、列名带单位且能被自家表头识别回导；缺 `customMeasurements` 定义的备份仍能凭读数自带 unit 正确显示。

### 14. ProgressPhotos
- **上游**：`frontend/src/views/ProgressPhotos.jsx:43-58,78-178,209-274`（`dayPhotos`、服务器 `media.days`、before/after slider、事务删除/撤销、照片压缩）、`lib/day-photos.js`、`views/Settings.jsx:304` ZIP 打包。
- **原生现状**：**UI 存在但数据未接（同步）+ 已接线（本机）**。`StatsBodyViews.swift:441-578` `NativeProgressPhotosView` 有 `PhotosPicker` 导入、JPEG 本机存储、事务删除/重试（`:547` 回滚提示）、`:509-521` 双图 slider 遮罩对比——本机闭环**已接线**。`UI-COVERAGE.md:34` 与 `PARITY-2026-11-04.md:62` 明确："旧服务器媒体不下载，JSON 不含图片"、无原 blob 同步/打包备份。
- **用户可见后果**：照片只在本机，换设备/重装即丢；服务器侧既有进度照片完全看不到；导出 JSON 不含照片，ZIP 导出又未实现（第 6 项），实际没有可携带的备份路径。
- **最小下一步**：改 `StatsBodyViews.swift:441-578`（写 `dayPhotos` 等价索引并把文件纳入 `exportBackup` 或 ZIP）、`SettingsCoachViews.swift`（`doExportZip` 等价）、`SettingsCoachViews.swift:209`（PUT 前/后处理 `media.days` GET 下载），与第 1/6 项共用媒体通道。
  - **Given/When/Then**：Given 2 张本机进度照片与一个含 1 张服务器照片的账户；When 完成一次同步并导出 ZIP；Then 本机 2 张 + 服务器 1 张都在包内，重装导入后照片、日期、对比 slider 位置一致；删除一张时文件 rename→索引提交→清理且失败可重试，不产生孤立文件。

### 15. CheckIn 二维码相机
- **上游**：`frontend/src/views/CheckIn.jsx:195-237`（`scanCode()` 原生 ML Kit / 浏览器 `CameraScan`、照片导入、格式白名单 `canRenderFmt`）、`components/CameraScan.jsx:13`、`components/QrCanvas.jsx`、`lib/scan.js` / `scan-web.js`。
- **原生现状**：**平台能力未验收（源码已接）**。`StatsBodyViews.swift:640-646` 有"相机扫描二维码"、`:674-692` 检查 `DataScannerViewController.isSupported`/`isAvailable` + `AVCaptureDevice` 授权、`:917-949` `NativeQRScanner`（VisionKit `DataScannerViewController` + `.barcode(symbologies:[.qr])`）、`:688-691` `VNDetectBarcodesRequest` 照片识别、`:592-601` CoreImage QR/Code128/PDF417/Aztec 生成、`:619` 明确未知格式只读不伪造。这是本清单里**最接近"已接线"**的一项，但 `UI-COVERAGE.md:35,153` 记"亮度未处理 / 非全条码 / 系统能力需 Apple 运行验收"；`iOS/README.md:35` 要求相机用途说明与拒绝流程的**真机**验证，仓库内无对应截图/测试。
- **用户可见后果**：真机上若 `NSCameraUsageDescription` 缺失、`DataScanner` 在低光/反光门禁屏不可靠、或 EAN/UPC 会员码被拒，用户当场无法签到；目前只有代码，没有一次真机扫卡验证。
- **最小下一步**：改 `native/iOS/Info.plist`（确认 `NSCameraUsageDescription` 入 target，现仅 `Info-usage-descriptions.plist` 片段）、`StatsBodyViews.swift:640-692`（补低光/权限拒绝/取消的显式回退到照片识别），并补一个 `OpenGymNativeUITests` 用例与真机记录。
  - **Given/When/Then**：Given 一张打印 QR 会员卡且在真机首次点"相机扫描"；When 授权弹窗选"允许"并对准卡片；Then 1 s 内回填 `value`+`fmt`、生成可显示 QR、保存卡片；选"拒绝"时明确提示并可改用照片导入；低光 3 s 无结果时提示而非卡死；EAN 码被拒且原格式保留不伪转 QR。

### 16. Admin 动作
- **上游**：`frontend/src/views/Admin.jsx:84-125,211-272,340`（delete/disable/role/owner/recovery/invites/audit）、`views/AdminCoach.jsx:72-111,455-483`（config/models/test/connect/disconnect）、`App.jsx:316`（`user?.admin` 路由守卫）。
- **原生现状**：**UI 存在但数据未接（真实联调）+ 已接线（typed 手动请求）**。`NativeAdminViews.swift:26-153` 确实用 `NativeServerSession.fetch` 发真实 `/api/admin/*` 请求并 `AdminMutationReceipt` 校验 ack，`AdminPresentation.swift`/`ServiceContracts.swift:30-31` 有 typed 解析与路径白名单——**源码已接**。`UI-COVERAGE.md:45-46` 记"typed 服务协议；不替代后端授权校验，**真实服务未测**"；`PARITY-2026-11-04.md:59` "Coach/Admin 页仍以本地审阅和手动请求为主……真实同步尚未在 UI 接线"；`AdminCoach` 的 `test`（`:94` 150 s 超时）、CLI token connect 均无联调证据。无 `user?.admin` 等价的原生路由守卫（Admin 入口在设置里，未复核服务器会话角色）。
- **用户可见后果**：管理员无法确认"禁用/删除/转移所有权"是否真正生效（页面已写明"操作未能核实，请先刷新"）；一次性恢复码/重置码的展示与过期依赖服务器 ack，未验证；凭据可能发到错误服务器（仅靠 endpoint 文本）。
- **最小下一步**：改 `NativeAdminViews.swift`（每个 mutation 后自动 `load()` 复核而非仅提示手动刷新、按 `/api/me` 的 `admin` 布尔控制入口可见性）与 `SettingsCoachViews.swift:367-394`（`guardURL` 强制 HTTPS + 显式确认目标主机）；补一次对本地 `api/server.js` 的联调测试（不作生产写）。
  - **Given/When/Then**：Given 本机起一个隔离 `api/` 实例与 admin 会话；When 点"禁用账户 X"；Then POST 返回 ack 后自动 GET `/api/admin/user?id=X` 复核 `disabled=true` 才显示成功，失败/取消时原状态不变且不重复提交；生成重置码时只显示一次并带过期时间；非 admin 会话看不到入口。

### 17. Dynamic Type / VoiceOver / RTL
- **上游**：`frontend/src/App.jsx:167,352-375`（`document.documentElement.lang`、`aria-hidden`/`inert` 的边缘返回预览）、`index.css` 的 rem/缩放、各视图 `aria-label`；`views/Stats.jsx:109,126` 疲劳条有 `role="img"` + `aria-label`。
- **原生现状**：**平台能力未验收 + 完全缺失（RTL）**。全仓 `accessibilityLabel/Hint/Element` 约 20 处（`grep --include='*.swift'`），散落在 `TrainingActivityViews.swift:38-39`、`WorkoutInteractionViews.swift:149`、`MiniBodyMap.swift:35-36`、`StatsBodyViews.swift:521` 等；**无** `dynamicTypeSize` 观察、**无** `@ScaledMetric`、**无** `flipsForRightToLeft`/`layoutDirection` 处理（`LOCALIZATION.md` 明说"阿拉伯语还需明确设置 SwiftUI 布局方向并检验混合数字/英文名称……未运行……RTL 视觉验收"）。`IPHONE-DUO.md:66` 把"VoiceOver 在双窗格的焦点顺序"列为未验。`DuoLayoutUITests.swift` 的注释**（不是断言）**提到"超大动态字体"，但源码两个 test 都不测字体/RTL/朗读顺序；`IPHONE-DUO.md:62` 却写该 suite"覆盖……超大动态字体"——**文档声明与源码不符**。
- **用户可见后果**：超大字号下 `Picker`/图表/固定 `frame(width:555)` 的 PDF 预览与固定高度行会被裁切；VoiceOver 在 Duo 双窗格的朗读顺序不可控；阿拉伯语界面方向不翻转，混排数字与英文动作名错位。
- **最小下一步**：改 `native/iOS/OpenGymNative/` 各 View（把固定 `.frame(height:)` 改 `@ScaledMetric`、给 `Chart`/`Picker`/chip 补 `accessibilityLabel`+`accessibilityValue`+`accessibilitySortPriority`）、`OpenGymNativeApp.swift`（按 `lang` 设 `.environment(\.layoutDirection, ...)`）、`DuoAdaptation.swift`（双窗格 `.accessibilityElement(children:.contain)` 顺序）；在 `DuoLayoutUITests.swift` 增加真实 `dynamicTypeSize`/RTL/VoiceOver 断言，并**修正 `IPHONE-DUO.md:62` 的过度声明**。
  - **Given/When/Then**：Given 系统 `Dynamic Type = AX5` 且语言 `ar`；When 打开首页、训练页、PDF 预览并开启 VoiceOver；Then 所有文字与按钮可完整读到、无裁切、RTL 下导航/图表轴翻转且数字不镜像，Duo 展开时焦点顺序为 sidebar→内容而不是跨窗格乱跳；XCTest 里把上述作为断言而非注释。

### 18. iPhone Duo 真机铰链 / 保留区域 / 与其他 App 的 Split View
- **上游**：无对应（这是原生新增平台能力），参照 `docs/IPHONE-DUO.md` 引用的 Apple《Designing for iPhone Duo》。
- **原生现状**：**平台能力未验收**。`DuoAdaptation.swift:245-431` 确实接了 `reservedRegions(kind:.division/.occlusion)`（`:278`）、`splitArrangementAxis`（`:294`）、`onHingeChange`（`:319,346`）、`ArrangementView`（`:309,312`）、`toolbarVerticalBehavior`（`:332-333`）、`sceneAccessory`/`ExternalNonInteractiveAccessory`（`:402-403`），且 `OpenGymNativeApp.swift:157-163` 只在 `hingeAvailable && posture != .closed` 时切宽布局、状态对象在条件分支外。**源码接线扎实**。但：`IPHONE-DUO.md:65-66` 自列未验项——"真机物理铰链、真实 `reservedRegions` 数值、外屏附件在真机的可用性回调、**Split View 与另一 App 并排**、锁屏与后台切换、VoiceOver 在双窗格的焦点顺序"；`PARITY-2026-11-04.md:48-49` 的宽布局证据是 `-OPENGYM_DUO_POSE fullyOpen` **启动参数**（同一状态机，不是真实 `onHingeChange` 回调）；`DuoLayoutUITests.swift` 两例只测闭合紧凑布局，且注释承认"XCTest 多次重启不保证自定义 NSArgumentDomain 参数送达"；仓库内**无任何 Duo 姿态截图文件**可复核 `--display=1/3` 的结果。`docs/IPHONE-DUO.md:62` 声称 suite 覆盖"完全展开、半展开、桌面、超大动态字体"，与 2 个 test 的源码不符。
- **用户可见后果**：折痕/屏下摄像头真实数值下内容可能被遮挡；姿态切换时若 `onHingeChange` 在真机给出不同 `hinge == nil` 时序，宽/紧凑布局可能闪回；与其他 App 并排的窄分屏未经实测，标签/工具栏压缩行为未知；外屏附件在真机可能根本不出现。
- **最小下一步**：不改实现，先补验收：在 `iOS/OpenGymNativeUITests/DuoLayoutUITests.swift` 增加由系统姿态驱动的用例（或 `XCTAttachment` 截图落盘到 `iOS/screenshots/`），在真机/DeviceHub 实测 `reservedRegions` 数值并写回 `IPHONE-DUO.md`；补与其他 App Split View 的场景；**修正 `IPHONE-DUO.md:62` 和 `PARITY-2026-11-04.md:48-49` 中把启动参数/源码检查表述为测试覆盖的措辞**。
  - **Given/When/Then**：Given 真机 Duo 与另一 App 各占一半 Split View；When 从闭合→半开→完全展开→桌面姿态切换并旋转；Then `onHingeChange` 每次驱动正确布局、`selectedTab`/导航栈/滚动位置不重建（状态在分支外），`reservedRegions` 返回的折痕与摄像头 frame 被 `safeAreaPadding` 避开且截图可复核，窄分屏收成单栏时 `DuoLayoutState.section` 保留；外屏只读展示进行中训练名与已完成组数且不写状态。

### 附：其余"源码存在但未接线"的孤立模块（影响面小于以上，但需登记）
- `WarmupPyramid.swift`（金字塔/热身阶梯/杆片哑铃/递减/双侧）：**零外部引用**。`UI-COVERAGE.md:28` "无进阶执行或金字塔生成算法"；`PlanTransfer.swift:154-160` 能**保存** `warmupSets`/`pyramid`/`intensifier` 字段但开训不生成对应组。改进：`RepositoryEditing.swift:145-205` 的 `routineWorkout` 接 `Pyramid.target(at:)` / 热身阶梯生成。
- `HevyImport.swift`（分页/字段映射/语义预览）：**零外部引用**；`NativeHevyImportView.swift:35` 的"导入到 openGym"按钮 `.disabled(true)` 且文案直写"语义写入尚未支持"，`:84,106` "未执行本地单位转换"。改进：接 `HevyImport.SemanticConversion` 到 `store.perform` 事务。
- `SyncMerge.swift`：`SettingsCoachViews.swift:223` 是唯一接线点（手动上传的 409 分支）；自动读回/双向合并审阅仍未接（见第 1 项）。

---

## What is genuinely complete（不偏颇的收尾）

以下是本次审计中**确有接线证据**的部分，不是"有文件就算"：

1. **本地训练闭环**：`WorkoutRepository` 单写者 + temp/atomic 持久化；`SetSemantics.completeActiveSet` 显式完成普通/计时/有氧/递减/rest-pause/双侧组、持久计时 UUID 绑定、暂停/恢复跨重启、事务完成与取消（`OpenGymNativeApp.swift:285-431`、`SetSemantics.swift:103-143`、`WorkoutControls.swift`）。`WorkoutHistory.buildCompletedWorkout` 已接进 `WorkoutRepository.finishRecordedWorkout`（`:122-125`），写真实 `topW`、`prs`（重量 PR）、`vol`、`routineIds`、superset 清理、`exWeights`（`:89-100`）。
2. **开训处方与进度**：`Progression.nextPrescription` / `applyPrescription` 已接进 `RepositoryEditing.swift:160-205` 的 `routineWorkout`，4 套 starter 计划、器械 profile 适配、plan v1 导入导出（`PlanTransfer.swift`）有真实源码断言（`native-model-verification.log`）。
3. **队列只读与休息计算**：`WorkoutFlow.queueOf/queueDone/queueView/weekTally` 已接进 `HomeSchedule.swift:14-45`、`HomeAuxiliaryViews.swift:22-29`；`restSecFor`/`warmupRestSecFor`/`ownSetRest` 已接进 `SetSemantics.swift:127-141`（超级组最长休息、热身阶梯休息）。
4. **本机媒体/照片/签到**：用户自有 JPEG/MP4 附件（`NativeMediaViews.swift`、`:147` 视频封面）、进度照片导入/事务删除/双图 slider（`StatsBodyViews.swift:441-578`）、QR 生成 + VisionKit 实时识码 + 照片识码 + 权限/取消路径（`StatsBodyViews.swift:592-691,917-949`）——源码完整，仅缺 Apple 真机验收。
5. **图形 PDF 报告**：`NativeReportCharts.swift:68-135` 的 `ImageRenderer` + `UIGraphicsPDFRenderer` + `PDFKit` 预览 + `ShareLink` 是真实接线的本机产物，附范围/内容选项/分页与显式边界说明；`NativeReportData.swift` 有 5 条真实源码断言。
6. **统计与本机测量**：8 指标 Swift Charts（`StatsBodyViews.swift:35,58,141`）、`PerSetProgress` 有边界的 1RM 估算、肌群分布/热图/体重曲线/目标线（`StatsBodyViews.swift`、`TrainingActivityViews.swift`、`HomeVisualViews.swift`）、自定义测量本地 CRUD 与单位校验（`StatsBodyViews.swift:253-436`）。
7. **账户/管理 typed 请求**：`NativeServerSession`（`SettingsCoachViews.swift:348-407`）与 `NativeAdminViews.swift:26-153` 用显式路径白名单、ack 校验、generation 防串扰、取消不谎称回滚；`ServiceContracts.swift` 有 `ServiceContractsTests.swift`。Passkey/设备链接协议表单与 `OnboardingPolicy` 首次启动有测试。
8. **iPhone Duo 布局源码**：`DuoAdaptation.swift` 的 `ArrangementView`/`onHingeChange`/`reservedRegions`/垂直工具栏/外屏只读附件，状态置于条件分支外，闭合时保持 `TabView`；`OpenGymNativeApp.swift:157-163` 切换条件保守。
9. **可复核的自动化证据**：`swift test` **385 tests / 26 suites passed（后续接线切片新增用例后）**（`docs/swift-test.log`）、`check-all.sh` 的 5,632 目录/plan/本地化 schema/全 iOS Swift 语法解析（`docs/swiftui-parse.log`）、`native-model-verification.log` 的 7+8+5 条真实源码断言、2026-11-04 新增 18 张截图（4 原版 web + 6 原生 iPhone + 8 iPhone Duo 姿态）、`DuoLayoutUITests` 的 6 个确定性姿态用例（最终 6/0 failures）。

**一句话边界**：core 纯逻辑与本机数据路径是真实且有测试的；本审计时"复刻"的 10 个新 core 模块中 5 个是孤立源码，后续接线 workflow 已开始把 CSVTransfer / HevyImport / CoachProposal / OneRM / WarmupPyramid 接入产品路径（见 `PARITY-2026-11-04.md` 与本轮最终全量验证结果），但所有 Apple 平台能力（Watch/Health/Live Activity/通知/声音/触感/真机 Duo/RTL/VoiceOver）与所有真实服务器/媒体同步都**没有可复核的运行验证**。上表每项都给了接线点、UI 后果与 Given/When/Then 验收场景，按此逐项关闭即可把"源码覆盖"变成"用户可用"。

## 完整性复核补充

本节补充主清单容易漏记的整条用户旅程与横切能力，均由当前源码核对；状态沿用上述五类。

1. **回到上次位置的导航语义**（`frontend/src/lib/nav.js`、`back.js`、`views/Workout.jsx:981`、`sheets.jsx:3574`）：上游有 back destination、scroll restoration、history editor 退出保存守卫、全局 modal 栈/toast。原生 `NavigationStack` 每个 tab 独立，但没有等价的 `back` 路由恢复与编辑草稿退出守卫的完整覆盖；`UI-COVERAGE.md:50` 也把它列为 cross-cutting 未验收。状态：**UI 存在但数据未接**。最小下一步：在 `HistorySessionEditor`、`SettingsCoachViews` 的 sheet 路径补 Given 编辑草稿 / When 点返回 / Then 明确取消或保存且不写盘。
2. **键盘/安全区/焦点**（`frontend/src/lib/use-sheet-keyboard.js`、`viewport-guard.js`、`native-keyboard.js`）：上游有 sheet 键盘遮挡、iOS 键盘视口保护；原生只依赖 SwiftUI 默认行为，`DuoAdaptation.swift` 有 `reservedRegions` 但没有键盘避让测试。状态：**平台能力未验收**。最小下一步：在 Duo 展开与窄分屏下用 AX5 + 键盘弹出的 UI 测试断言输入框可见。
3. **后台/前台恢复链路**（`frontend/src/lib/boot.js`、`update.js`、`mobile.js`、`sw-lazy.test.js`）：上游有冷启动 watchdog、更新安装、WebView 存储被回收后的文件恢复、PWA 离线启动。原生 `WorkoutRepository` 是原子文件存档，但没有等价冷启动损坏提示重试、更新迁移与后台恢复的测试矩阵。状态：**部分已接线 / 平台能力未验收**。最小下一步：补 `OpenGymNativeUITests` 的 terminate→relaunch→active 恢复断言。
4. **练习动作智能替换与别名**（`frontend/src/lib/exercise-aliases.js`、`similar-exercises.js`、`sheets.jsx:1686` swapGroupSheet）：上游有别名、拼写纠错、相似动作、器械分组替换；原生 `ExerciseCatalogue`/`ExerciseAliases` 有基础别名与搜索，但 `UI-COVERAGE.md:101,104,243` 明确"无上游全部智能替换策略"。状态：**源码存在但未接线**。最小下一步：把同名主要肌群 + 器械 profile 过滤接进 `ExerciseDetailView` 的替换动作。
5. **打印/分享/PDF 成绩单白名单**（`frontend/src/lib/print-doc.js`、`report-print.js:296`、`sheets.jsx:2496`、`3530`）：原生有图形 PDF 与 PNG 卡片分享，但主清单第 12 项只覆盖 PDF 数据；上游还有整份计划打印、每组成绩单字段白名单、CSV/PDF 系统分享路径。状态：**UI 存在但数据未接**。最小下一步：给 `NativePlanPrintPreview` 与 `WorkoutShareView` 补一次真实 `UIPrintInteractionController`/ShareLink 运行截图。
6. **设备链接与 Passkey 真机流程**（`frontend/src/lib/device-link.js`、`api.js:344-375`、`views/Login.jsx`）：原生 `DeviceLinkRoute`/`PasskeyContracts`/`NativeAccountViews` 有协议表单与 fixtures，但 `iOS/README.md:35` 要求 Associated Domains、AASA、真机 WebAuthn；`UI-COVERAGE.md:39,173,247` 记非空 `excludeCredentials` 明确拒绝。状态：**平台能力未验收**。最小下一步：在隔离 RP 实例上做一次注册→登录→设备链接，不碰生产账号。
7. **受限媒体与动画包下载边界**（`frontend/src/lib/anim-packs.js`、`anim-quality.js`、`android-asset-packs.test.js`）：主清单第 6 项覆盖 ZIP 与目录媒体，但未列"release machine 上的大尺寸动画包下载/卸载/质量档位"及其许可约束；`CLAUDE.md` 明令仓库/CI/web 镜像只能有 180px，且不喂给 AI 工具。状态：**完全缺失 + 授权边界**。最小下一步：先在文档写明合法来源与尺寸门禁，再决定是否实现下载器；本轮不复制任何受限素材。
8. **同步冲突写入侧 parity**（`api/sync-stamps.js`、`frontend/src/lib/sync-stamps-parity.test.js`）：主清单第 1 项覆盖客户端读回；`SyncMerge.swift` 曾有 `stampChange`/`stampEdits`/`stampRestore` 等 writers，只由 Swift 单测覆盖，未与 `api/sync-stamps.js` 做跨语言差分；服务器对未 stamped 旧客户端另有 `stampPut` 路径。2026-12-17：这些 writers 在原生没有任何调用方，已作为死代码删除。状态：**完全缺失**。最小下一步：原生要写 stamps 时重新移植，用既有随机种子 fixtures 跑 Swift↔Node 输出逐字段比对，再决定 PUT 是否总带 `stamped:true`。
