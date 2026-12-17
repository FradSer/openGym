# openGym Native — SwiftUI migration

This directory contains an experimental, independent SwiftUI refactor imported from the v4 source archive. It is not a feature-complete replacement for openGym. The existing Capacitor iOS app remains available and uses a separate app container; importing an existing backup into the native app is an explicit replacement, not automatic migration or sync.

An Xcode project and simulator smoke test have been added. See [iOS/README.md](iOS/README.md) for build and test commands and [iOS/screenshots](iOS/screenshots/) for simulator captures. The original Linux-only handoff and its historical limitations follow.

## 当前可用源码
- 五个 SwiftUI 系统入口：Today、Plans、Progress、Exercises、Settings；Progress 包含 History 与 Stats，开始或继续训练使用明确操作按钮。覆盖清单列出24个上游页面、16类设置、59个命名sheet/流程，对应中含部分实现及限制说明页，不能据此声称全部 UI 功能已重写完成。能力不等价、资源差异及平台状态详见 [逐项 UI 覆盖矩阵](docs/UI-COVERAGE.md)。
- 原子本地存档、恢复、JSON 导入导出；原备份顶层就是 store.S 对象，不是额外 store/S wrapper。
- 普通/计时/有氧/双侧/递减/休息暂停录组、编辑/撤销/删除、历史修改/重复/补录、例程启动/合并、计划和个人设置。
- 勾组后超级组自动轮换：轮内不休息并移到搭档，轮末按组内最长休息，组完成按过渡休息；休息结束或被跳过时，卡片与专注布局自动进入下一个有剩余的动作。
- 完训后队列自动推进：本应用管理的轮次在一轮完成时换成下一轮（循环有休息日或重复时进入下一段），重做已完成的节次则从它重开；教练写入的队列不改写。
- 5,632 条动作文本元数据、搜索、筛选、自定义动作与例程编辑；不附上游受限媒体。
- 体重曲线、肌群日历、围度、照片本地保存/对比、会员卡、原生肌群图、统计及图形PDF报告源码。
- 训练/自定义动作的用户本地照片视频、封面和撤销；地图地点编辑、原生备用图标配置接口、季节装饰。
- 首次启动本地/导入/服务器选择与可选权限向导；原生账户、Passkey、Coach与Admin结构化业务界面已提供，具体适配边界以覆盖矩阵为准。
- 单位实际数值转换、负荷/1RM计算工具；HTTPS服务请求契约、离线fixture测试。界面有状态不代表服务已联调。

## 在 Linux 复现
在项目根目录运行：
    bash scripts/test.sh

其他 Linux 工具链可指定：
    SWIFT_BIN=/path/to/swift/usr/bin bash scripts/test.sh

当前安装为官方 Swift 6.4.1 / Debian 13 x86_64。脚本仅把缓存放工作区，无 sudo，无 HOME 安全修改。
合成 CLI 演示（请选择新目录）：
    .build/debug/opengym /tmp/my-opengym-demo/state.json demo
    .build/debug/opengym /tmp/my-opengym-demo/state.json status
    .build/debug/opengym /tmp/my-opengym-demo/state.json export /tmp/my-opengym-demo/backup.json

iOS build and simulator instructions are in [iOS/README.md](iOS/README.md). No signed IPA has been produced.

## 数据与兼容边界
- 一切未知 JSON 字段尽量保留；未知训练模式拒绝修改，不静默转成普通组。
- 任意精度/字节无损不在承诺范围。Double 数字超过 ±(2^53−1) 或 Decimal 比较发现变值时拒绝；建议保留原备份。
- 原备份导入替换而非合并，已有 active 时拒绝覆盖。10 MiB、20,000 历史、500 动作/500 组上限。
- 同存档单写入者，无多进程锁或服务端同步冲突引擎。文件损坏不重置；写盘成功才更内存。
- 自动进阶、设备语义完整容量、PR引擎未整体移植。新结束记录 topW=null、prs=[]；历史编辑清理过期指标，单位转换删除过期vol缓存而不伪造。
- 例程从明确计划数值生成组，不假装自动处方。自动热身/复杂处方不支持时拒绝并提示手动录组。
- kg/lb转换包含记录、例程、体重与目标；测量canonical单位不变，每单位片/哑铃库存不变。存在器械杆重覆盖时拒绝自动转换，防止把20kg标准杆错当44lb。
- 双侧组逐侧勾选：左右各有一个勾选按钮，两侧都完成后这一组才算完成，撤销一侧不影响另一侧。只完成一侧的记录可以保存，原有单侧完成状态保留。
- 历史开始时间更改平移组时间戳，缩短时长若覆盖不了原组时间会拒绝。补录不能结束于未来，同日默认追加；只有选择明确原记录并再次确认才原子替换。
- 休息与计时不依赖后台tick，但不代表锁屏通知/Live Activity/Watch/Health后台能力已完成。
- 照片与用户训练媒体文件独立于训练JSON，备份不含其字节；LocalMedia旁车排除系统备份，须另行保留该目录。私有地点另存且排除备份。没有健康数据加密/合规承诺。
- 真实远端请求仅App用户主动发起，内存凭据、HTTPS、拒绝重定向；本轮未读取真实账号/健康数据、未请求生产服务。

## 验证证据
docs/swift-test.log 是实际 Swift Testing 输出，前段 XCTest 的0测试不代表未运行，最终测试数以日志末尾为准。
所有 iOS Swift 文件可在 Linux 做语法解析；纯Foundation目录/计划逻辑另可编译检查。
The integrated project has now passed an Apple SDK simulator build and a limited iPhone navigation smoke test. Physical-device behavior, permissions, background execution, accessibility and lock-screen features still need validation.

## 来源与许可
上游 DuarteSantos8/openGym 固定 commit：
b6cfe2bbd3f099523ffbf2677438864e9a09a06f

保留 [LICENSE](LICENSE)（AGPL-3.0-or-later）及 [NOTICE.md](NOTICE.md) 中第三方文本数据许可。未复制训练图片/GIF/视频。详细来源见 [docs/PROVENANCE.md](docs/PROVENANCE.md)，分区差异见 docs 下各 DELTA 文件。

Run `bash scripts/check-all.sh` from `native/` for core tests, pure-model verification and SwiftUI syntax parsing. This script does not build or run the iOS app; use the Xcode commands above for that.

v4 自检最后Linux验证：102 tests / 16 suites、5,632动作目录与计划模型、7排程/8体重/5图形报告断言、本地化资源校验、30个iOS Swift文件语法解析。完整日志和独立审查结论见docs/UI-COVERAGE.md。

## v4 独立复查
重新从Library v3归档恢复后验证，修复训练加入例程的模式丢失、历史替换媒体关联、单位换算未知结构、双侧完成一致性、嵌套偏好保真、进度照片取消/备份/未知索引保护，并补训练隐藏标签栏源码。详见 [本轮审计](docs/AUDIT-V4.md)。
