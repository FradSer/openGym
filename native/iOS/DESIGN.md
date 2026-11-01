# 原生界面约定

- 六分区 TabView，子页 NavigationStack；系统返回、sheet、confirmationDialog，不模拟网页框架。
- 系统语义字体/颜色/Dynamic Type；主题与accent使用用户实际偏好。
- iOS 26可用系统玻璃按钮，低版本须有可用性分支；不复制自制磨砂覆盖层。
- 训练完成/保存/取消有明确状态，危险删除和替换需确认。
- 图标采用SF Symbols。新人体图为原创SwiftUI Shape示意，不复制上游媒体。
- PhotosPicker只读取用户主动选择内容；相机/通知/健康等授权从明确按钮触发，拒绝仍可返回使用本地功能。
- 数据不支持与后端未连接不显示假成功，页面UI实现与算法/服务能力分开说明。
- 当前只有Linux语法与纯Swift测试证据；Apple SDK/SwiftUI实际视觉、VoiceOver、iPad布局、系统玻璃和权限流程待验。
