# Linux 集成与交接

源码固定上游：`b6cfe2bbd3f099523ffbf2677438864e9a09a06f`，保留 AGPL 与文本目录 NOTICE；未改上游、未复制图片或视频。

执行 `bash scripts/check-all.sh`。本轮最终集成日志：90 个 Swift Testing 测试、15 suites 通过；5,632 动作目录及计划传输验证通过，7 条链接真实 HomeSchedule、8 条 HomeVisualData、5 条 ReportData 源码的断言通过；全部 iOS Swift 文件通过语法解析。详见日志与 UI-COVERAGE 的独立复核记录。

测试全部为合成数据、离线 fixture 或本地文件；未访问真实训练数据、账号、支付服务或 Apple 设备。源码中的服务器调用必须在未来 App 运行时由用户明确操作，测试不发实际请求。

## 层次
- `Sources/OpenGymCore`：存档、安全校验、训练生命周期/编辑/计时、单位转换、历史、服务/账户/Coach/Admin契约。
- `iOS/OpenGymNative`：原生SwiftUI页面与系统相机/打印/分享/认证适配，不含WebView。
- `scripts/Verification`：实际目录、计划、排程源码的Linux编译执行检查。
- `docs/UI-COVERAGE.md`：逐项源页面/弹窗与实现/差异/能力/Apple验收，不应只看页面数量判定完成。

## 必须保持的区别
语法解析不是Apple类型检查。当前没有已验证Xcode工程、IPA、模拟器或真机运行证据。未来按 `iOS/README.md` 集成全部源文件，再处理 Apple 编译诊断、签名、Associated Domains 与权限，逐页运行验收。

UI已从核心单页扩展到完整分区及账户/教练/管理流程，但不承诺所有上游交互等价。自动进阶/PR、提案应用/回滚、同步、Watch/Health后台、完整媒体导入、完整多语言/季节视觉与特殊Passkey约束仍有明确差异；不能把页面存在解读成后台功能完成。

本地化资源校验纳入check-all；159条唯一精确匹配字串复用21语言，18真实动作译名包。最终静态扫描1,685候选中1,498未匹配与28歧义仍中文，不宣称完整本地化。
