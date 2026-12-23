# FlareMail-Apple

[English](README.md) | 简体中文

基于 Swift 和 SwiftUI 的开源 Apple 平台原生邮件客户端，首期专为 [FlareMail](https://github.com/KnowSky404/FlareMail) 自托管邮件工作台设计。

## 项目状态

首个原生里程碑是面向 iOS 18 及以上 iPhone 的离线只读演示，使用 Swift 6、SwiftUI 和本地 Swift 软件包，无外部依赖。

长按示例邮件可添加或取消星标。星标只在本次使用期间保留，不改变账号或邮件服务。

- 可切换示例收件箱、归档和已发送，按来信发件人、已发送邮件的收件人、主题或摘要搜索。选定的示例域名或地址会固定显示在列表上方，切回全部身份后隐藏。
- 在主动启用的自托管阅读器中，已发送列表可筛选需要留意投递状态的邮件，不会重发，也不会打开真实已发送邮件的正文。
- 在收件箱中可打开合成示例邮件。收件箱和阅读页均标明演示状态，正文以纯文本显示。
- 界面提供英文和简体中文，示例邮件为英文。
- 实例连接、身份验证、同步、服务端搜索、撰写和回复、邮箱状态修改、HTML 和附件均留待后续实现。演示不会发送网络请求，也不会存储凭据或用户邮件。
- iPad 专用界面、macOS、其他邮件供应商、通知及应用分发均为后续工作。

## 产品目标

- 以原生体验替代手机 Safari 中的邮件工作流。
- 逐步对齐 FlareMail Web 业务功能，保留多域名、多地址、AI 与投递管理等特色。
- 允许连接用户自建实例，不在客户端暴露供应商密钥。
- 为未来独立接入其他邮件供应商保留轻量扩展边界。

| 平台 / 供应商 | 规划 |
| --- | --- |
| iOS / FlareMail | 首期开发目标 |
| iPadOS | 自适应布局目标，待专项验收 |
| macOS | 后续规划 |
| Gmail / Outlook | 后续独立接入 |

显式启用的自托管认证配置将邮件、草稿和设置拆分为原生标签页。会话写入开关、草稿编辑器及经确认的发信配置仍受既有权限约束；普通 Release 仍为离线演示。详见[原生 UI/UX 重设计计划](docs/UI_UX_REDESIGN.md)。

分阶段改造的自托管邮件页以连续原生列表展示现有授权摘要中的发件人／收件人、主题、可用预览、日期及已读和星标状态。已发送邮件仍遵守现有读取能力限制。可读取邮件在 iPhone 和窄窗口 iPad 中进入独立原生阅读器。常规宽度 iPad 的邮件页呈现局部列表／阅读分栏，全局导航仍为原生标签页。 本地外观默认跟随系统，也可指定浅色或深色，与邮件账号相互独立。连接与设置页明确区分已审阅地址和已认证会话；草稿页仅呈现当前配置实际支持的能力。

## 开发与贡献

在 Xcode 中打开 `FlareMail.xcodeproj`，选择共享的 **FlareMail** scheme 和运行 iOS 18 或更高版本的 iPhone 模拟器，然后运行。

使用 Swift 6 工具链运行离线 Swift Testing 测试：

```sh
swift test --package-path FlareMail/Core
```

通过「邮箱 → 体验只读演示」，可使用只读契约打开合成的收件箱与已发送邮件，无需账号或网络。

本地 Swift 单元测试覆盖邮件数据、邮箱状态和[离线会话检查及入站和已发送邮件的模拟响应](docs/READ_ONLY_CONTRACT.md)。使用 Xcode 27.2 完成两个配置的未签名模拟器构建，并在运行 iOS 27.2 的 iPhone Air 模拟器上启动了离线收件箱。自动化 UI 和真机验收仍待验证。

参阅[开发指南](docs/DEVELOPMENT.md)、[架构](docs/ARCHITECTURE.md)、[路线图](docs/ROADMAP.md)、[设计规范](DESIGN.md)、[原生 UI/UX 重设计计划（推进中）](docs/UI_UX_REDESIGN.md)及[贡献规范](CONTRIBUTING.md)。Apple SDK 构建和真机验收需要 macOS/Xcode，不能以 Linux 上的纯 Swift 测试代替。

安全问题请按 [SECURITY.md](SECURITY.md) 私下反馈，不在公开 Issue 中提交邮件正文、密钥或生产资源标识。

## 许可证

[Apache License 2.0](LICENSE)。独立的 FlareMail 服务端保留自身许可证，本仓库不复制服务端实现代码。

维护者：[KnowSky404](https://github.com/KnowSky404)。
