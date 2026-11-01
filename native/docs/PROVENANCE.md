# 来源与验证记录

## 上游固定点
- 仓库：https://github.com/DuarteSantos8/openGym
- commit：`b6cfe2bbd3f099523ffbf2677438864e9a09a06f`
- 原仓库保留在 `/workspace/shared/opengym-upstream`，未修改。
- 已读 CLAUDE.md、CONTRIBUTING.md；未发现 AGENTS.md。
- 上游 LICENSE 原样保留。项目声明 AGPL-3.0-or-later；NOTICE 的 App Store 特殊许可和媒体授权不视为可以自由复制媒体，因此本项目不带媒体。

## 真实数据依据
- `frontend/src/views/Settings.jsx`：下载的备份是 `JSON.stringify(useStore.getState().S)`，非额外 envelope。
- `frontend/src/store/useStore.js`：unit、restSec、workouts、active、routines、customEx 等默认字段。
- `frontend/src/lib/workout-model.js`：普通组 w/r/done/at 与 mode/type/phase；首阶段复杂类型只读；第二轮增加显式time/cardio/sides/drops/clusters编辑与完成，未知模式仍拒绝。
- `frontend/src/lib/finish-workout.js`：完成记录 d/start/end/routineIds/routineId/name/bw/entries/prs；结束时保留有完成组的 entry 内未完成行，移除 restSec/weightOrigin。
- 同文件 sessionEnd 普通次数分支：连续完成时间间隔超过 20 分钟后不延长整夜训练。原生额外拒绝不合法时间顺序。
- `frontend/src/lib/history.js`：不同器械最佳重量语义不同，因此本轮不计算 topW。
- Tests/Fixtures 为人工合成的结构兼容样例，不含真实健康记录，不证明所有历史版本或全部字段组合可用。

## 工具链
官方文档 https://www.swift.org/install/linux/debian/13/
实际下载并运行：
https://download.swift.org/swift-6.4.1-release/debian13/swift-6.4.1-RELEASE/swift-6.4.1-RELEASE-debian13.tar.gz

安装在可写工作区 `/workspace/shared/swift-toolchain/swift-6.4.1-RELEASE-debian13`，未 sudo、未修改系统 profile 或安全权限。
Swiftly 官方安装器在工作区初始化成功，但版本 metadata 返回 HTTP 403；改用官方文档公开 tarball。未绕过审批，也未使用其他设备。
工具链经 HTTPS 官方来源下载并实际执行版本核验；未完成独立签名核验，不声称已做。
`swift --version`：Swift version 6.4.1 (swift-6.4.1-RELEASE), Target x86_64-unknown-linux-gnu。

## 首阶段审查修复
- 单组 restSec 优先于全局，并正确接受 0。
- 辅助器械 topW 不伪造最大值，统一 null；PR 引擎未迁移。
- target.unit sec/min 和无 mode 的 speed 行不误判为普通次数组。
- 不安全整数/高精度数字拒绝，避免导入后静默舍入。
- 完成/结束时间必须与 active.start 和完成 tick 一致。
- UI 复杂 active 可先导出，再经确认取消，不成为不可退出的状态。

## 全UI扩展（第二轮）
- 用户进一步要求所有UI改为SwiftUI，拆分为首页训练历史、计划动作库、统计身体、设置教练管理及独立工具。
- 原仓库固定点不变；Library恢复的首阶段源码 SHA256 精确核验后继续，不从过期工作区假定恢复。
- 动作目录含5,632条文本，英文instructions/description来自上游同commit，保留完整NOTICE.md第三方许可；没有媒体文件。
- 新纯Swift core涉及 units.js、onerm.js、dumbbells.js（单位/数值含义）、session-start.js（显式处方部分）、queue.js（由PlanTransfer负责读取规则）、plan import/export真实格式；简化之处在各DELTA与UI矩阵标明。
- 全部fixture、CLI、目录测试不含用户健康数据，服务协议测试不发网络请求。

- 第三段UI收尾对照 sheets.jsx / lib/effort.js / lib/bar.js，原生Effort与器械杆重选择保留真实值和取消语义；账户对照api/server.js及AuthenticationServices接口，Coach对照api/coach/routes.js，Admin严格解码真实响应而非把任意2xx当成功。
