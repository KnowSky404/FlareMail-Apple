# FlareMail-Apple

[English](README.md) | 简体中文

基于 Swift 和 SwiftUI 的开源 Apple 平台原生邮件客户端，首期专为 [FlareMail](https://github.com/KnowSky404/FlareMail) 自托管邮件工作台设计。

## 项目状态

仓库初始化阶段。尚未建立可运行的 Xcode 工程，也未实现实际邮件功能；没有可用的生产构建或 App Store 版本。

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

## 开发与贡献

参阅[开发指南](docs/DEVELOPMENT.md)、[架构](docs/ARCHITECTURE.md)、[路线图](docs/ROADMAP.md)、[设计规范](DESIGN.md)及[贡献规范](CONTRIBUTING.md)。Apple SDK 构建和真机验收需要 macOS/Xcode，不能以 Linux 上的纯 Swift 测试代替。

安全问题请按 [SECURITY.md](SECURITY.md) 私下反馈，不在公开 Issue 中提交邮件正文、密钥或生产资源标识。

## 许可证

[Apache License 2.0](LICENSE)。独立的 FlareMail 服务端保留自身许可证，本仓库不复制服务端实现代码。

维护者：[KnowSky404](https://github.com/KnowSky404)。
