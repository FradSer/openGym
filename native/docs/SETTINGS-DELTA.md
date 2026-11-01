# 设置、账户、教练与管理员：当前迁移边界

基准：上游 `b6cfe2bbd3f099523ffbf2677438864e9a09a06f`。此文描述源码能力，不等于 Apple SDK 类型检查、iOS运行或真实服务器联调完成。未访问真实账号、调用模型、读取健康数据或申请系统权限。

## 原生入口与真实交互

| 入口 | SwiftUI 实现 | 行为与边界 |
|---|---|---|
| Settings / settings-pages | `NativeSettingsView` / `NativePreferencePage` | 搜索、页面导航、偏好编辑；嵌套wc/reminder/seasonal合并，提醒时间原生选择器。theme/accent/showWeightCard已接根/首页；部分高级偏好只保存，不能当作声音/动画/后台效果已实现 |
| Equipment | `NativeEquipmentSettings` | 装备profile创建删除选择、barDefaults/plates/dumbbells正确形状与时间戳；单位切换走核心转换，拒绝不支持覆盖 |
| Data / ImportSummary | `NativeDataSettings` | JSON真实文件导入导出/读前大小限制/替换确认/原子快照/有active禁止覆盖；普通组CSV文本分享与公式注入防护 |
| Backup folder | 原生目录选择 | 临时security-scoped目录授权、独立命名JSON原子保存、成功/失败状态；没有持续后台备份 |
| Hevy / CSV / ZIP | `NativeExternalImport` | 来源→文件→真实CSV解析/行列/动作/前5行预览→错误取消。JSON可提交；CSV动作映射/时区/复杂组未完成，禁止写入；ZIP识别后明确未解包。无Hevy API请求 |
| Account/Login/Passkeys | `NativeAccountViews.swift` | 密码登录注册找回、配对、账户安全、原生AuthenticationServices challenge/options/verify、Passkey列表管理与证明、确认/取消/错误；共享内存会话。依赖Associated Domains和服务器RP配置，未在Apple设备验证；不自动同步训练 |
| CoachChat/Intake/Setup/Review/Debrief | `NativeCoachViews.swift` | 结构化问卷、会话、任务状态、提案预览与选择、历史/周期/群体比较及设置入口；真实服务接口但不自动调用。提案决定保存本地草稿，不冒称计划应用/远端已接受；模型调用费用与数据共享需App内明确确认 |
| Admin | `NativeAdminViews.swift` | 真实结构化用户列表/角色/训练中/7天活跃/禁用数量、搜索、用户详情及训练历史、邀请未使用/已使用、分类审计与cursor分页；不是JSON占位页 |
| Admin用户操作 | `NativeAdminUserView` | 基于已读取身份/角色显示操作，服务器再次授权；禁用/启用、管理员角色/所有权、密码/恢复码、删除均二次确认。一次码锁定sheet+明确关闭/分享；JSON只作为显式导出按钮，不是主界面 |
| AdminCoach | `NativeAdminCoachView` | 从服务器读取provider/model/auth/runtime/jobsToday/recent/caps，真实卡片与表单；提供商/模型/限额/凭据提交、模型列举、明确错误和取消；不自动执行付费推理测试 |
| GymReminder | `NativeGymSettings` | 地点CRUD/经纬度校验/范围/数量限制，独立文件排除备份、不入训练JSON；无地图选点与自动地理围栏 |
| MobileOnboarding | 原生入门及FirstRun gate | 初次使用明确本地/导入/账户路径，复用真实导入与权限入口；进入确认而非自动授权 |

## Apple平台接口（仅源码）

`NativePlatformSettings/Bridge`：WatchConnectivity手动激活/配对安装状态及本机显示偏好；HealthKit用途说明预检与授权请求（不读取/写入健康数据）；通知授权/状态/5秒本地测试/取消；CoreLocation使用期间授权及系统设置跳转。通知任务使用唯一ID+generation防取消后旧任务重建。

仍需Apple工程capability、用途说明和真机验收。没有原生watchOS训练快照传输、Health同步、持续提醒排程、后台定位。不能把状态页或授权入口当作后台功能已验收。

## 服务会话和响应安全

- `NativeServerSession.fetch`：显式调用才请求；HTTPS+route allowlist、内存Bearer/ephemeral Cookie、拒绝重定向、流式响应硬限2MiB；原始JSON只返回调用者，公开result脱敏。
- 账户切换先disconnect；options→verify保留同一ceremony会话。新会话同步替换旧URLSession。`cancelRequest`取消独立network Task、generation防旧响应污染；取消不承诺已提交的远端变更回滚。
- `ServiceContracts` 已支持实际账户/Passkey/设备/教练/管理员路径，错误/非JSON明确失败，令牌与challenge/凭据不出现在显示摘要。
- `AdminPresentation` 对用户身份/角色、详情、邀请、审计、Coach状态做typed解析；缺列表/身份拒绝，坏历史行披露跳过数量，未知审计事件保留原名字。
- 标准变更要求明确 `ok:true`；恢复/密码重置要求完整name/code/expires；邀请创建按真实invite对象验证。模型列表拒绝混合非字符串和重复值，不部分成功。

## 剩余真实能力差异

完整同步冲突合并；本机BYOK完整安全持久存储；AI提案应用/回滚及部分任务自动轮询；watchOS实际训练、Health同步、后台提醒/地理围栏；媒体ZIP解包/Hevy直接API和完整CSV映射；持续自动备份；全语言翻译、季节效果、部分高级训练偏好。详见总覆盖矩阵，入口/草稿不能冒充产品等价。

## 已做验证

SwiftUI文件语法解析；Linux纯Swift服务契约、CSV、AdminPresentation离线fixture测试。最新实际总数以 `docs/swift-test.log` 为准（多人并行扩展，不在此冻结过时总数）。所有fixture均合成；无真实服务请求。独立review已检查原子存档、schema、取消/换账号、通知竞态、CSV公式注入和管理员成功回执边界。

## 地图、导入与用户媒体补充
- 地点编辑可手填/主动Apple地图点选/地址查找/单次定位；缺usage说明先拒绝，取消后旧manager回调不污染新请求，未注册围栏。
- 原生备用图标仅读取Bundle实际alternate配置；源码包未含这些资源，不展示假可用图标。
- Halloween auto/on/off与训练/配色开关接原生轻量装饰；未复制原动画素材。
- JSON导入先展示真实数据量、日期与覆盖/冲突摘要；仍是替换不是合并。CSV只提供真实字段/样本/映射预览，绝不声称写入。
- 图形报告在Stats/History/Data可进入，真实ImageRenderer→PDF，超量拒绝不截断。
- 自有媒体使用独立本机旁车；范围、元数据、删除保留字节与不纳入训练JSON均明确。不下载受限上游媒体。

- Hevy原生API key/分页进度/选择/详情读取预览已接，仅未来用户明确读取时发固定HTTPS GET；本轮未访问。没有语义写入，不以禁用的导入功能冒充完成。
- 杠铃片逐规格对数/恢复标准、哑铃实际preset/独立none标志/清除自定义与五种杆默认编辑已接；危险修改明确确认、草稿取消不写。
