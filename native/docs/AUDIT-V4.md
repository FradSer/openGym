# v4 独立复查：发现了真实问题并修复

2026-10-31；只使用 dot Debian 13 云电脑。未使用 macOS、云 Codex、真实账号、生产服务、发布或签名。

## 结论

**v3 原有绿灯不代表无缺陷，更不代表全部 SwiftUI 功能已完成。** 本轮从 Library v3 冻结归档重新恢复（SHA256 `09d028d2d4dc77d4680c2ded4c24281c75a4b764382d59b6d4f53764aa3495ce`），重新安装官方 Swift 6.4.1 Debian 13，先复现原有90 tests/15 suites通过，再独立审源码、修复和回归。

## 发现与修复

1. **训练加入例程丢模式**：活动训练只取reps/weight，time/cardio重开变成普通次数组。现在活动/历史共用受验证转换，保留秒别名、分钟/速度/坡度/负重、对称左右侧；未知模式、混合/复杂追加组拒绝简化。校验所有组，不仅第一组。
2. **同日替换丢本机媒体关联**：原实现创建新训练ID，但媒体owner为 `workout:<id>`。现在明确替换保留原ID及已有media/note，不读取或删除真实媒体。
3. **单位切换静默改未知数据**：异常例程ex变空数组、未知体重目标变0，部分复杂组未转换却改全局单位。现在未知相关结构原子拒绝、原状态和磁盘保持不变；合法null处方仍可转换；按推断模式区分时间与重量增量。
4. **历史双侧完成状态不一致**：只切父done，子侧仍计容量。现在同步双方完成/取消并移除取消时间戳；核心历史提交拒绝不一致。
5. **偏好/备注丢未知字段**：日期备注、哑铃默认含义现做局部字段更新；杆重和嵌套对象未知格式拒绝覆盖。新增专用核心方法，UI接线。
6. **进度照片中断与保真**：异步选择现在在启动时捕获日期、数据和仓库快照，离页取消，await后检查代际与快照，避免旧结果跨数据集写入。共用文件传输先限50MiB与4000万像素下采样；目录写入前设置排除系统备份，失败不继续。未知/混合/重复ID索引只读，禁止添加、删除和trash清理。取消不撤回已完成保存的照片。此项为源码修复，Apple行为尚未运行验证。
7. **覆盖矩阵不准确处**：原训练隐藏TabBar根本未写，不能只是“待验收”。现添加 `.toolbar(.hidden, for: .tabBar)`，但隐藏/返回恢复仍待Apple验收。

## 真实验证

- 冻结v3另解压后新增两项反例：time加入例程错误、未知单位结构未拒绝，**两项均真实失败**。`audit-v3-reproduction.log` 是故意测试旧版本的红灯，不是v4失败。
- v4 `bash scripts/check-all.sh`：**102 tests / 16 suites通过**（较v3新增12项），实际目录5632条、计划导入导出模型、7项排程、8项图形数据、5项报告断言、本地化schema均通过。
- **30个 iOS Swift文件仅语法解析通过**。没有 Apple SDK 类型检查、iOS build、模拟器/真机、布局/VoiceOver、权限拒绝、系统备份、PhotosPicker离页行为运行证据。
- 双只读审查分别复核核心数据和UI/API；撤回了“大数字Int必崩”的未经证实猜测：JSON解码已限制±(2^53−1)，该反例不可达。

## 官方API核验

- [SwiftUI toolbar(_:for:)](https://developer.apple.com/documentation/swiftui/view/toolbar(_:for:))：hidden与tabBar组合可用，iOS16起，满足工程iOS17目标。
- [AVAssetImageGenerator](https://developer.apple.com/documentation/avfoundation/creating-images-from-a-video-asset)：异步image(at:)返回图像与actualTime，现调用形式合法。
- [Passkey attestationPreference](https://developer.apple.com/documentation/authenticationservices/asauthorizationpublickeycredentialregistrationrequest/attestationpreference)：属性存在。

API抽查正确不是整个SwiftUI类型检查通过。

## 未完成范围

所有界面源文件采用SwiftUI，无React/WebView；**不等于所有原UI/功能已完整重写**。Watch目标/传输、Health数据读写、自动通知/围栏、Live Activity、训练同步、Coach提案应用/回滚、自动进阶/PR/热身/超级组推进、第三方CSV/Hevy语义写入仍缺失或部分实现。完整本地化、图标资产、原媒体/动画也不齐。限制说明页、只读预览和保存但不生效的偏好不能计作功能完成。

本轮未做全量形式化验证。Linux能继续补源代码和纯模型测试，不能替代最终Apple编译和真实交互验收；没有承诺可安装成品或IPA。
