# FlareMail-Apple 开发约束

## 产品与技术边界

本仓库只承载 Apple 原生客户端；FlareMail 服务端及 Web 位于 [KnowSky404/FlareMail](https://github.com/KnowSky404/FlareMail)。首期仅支持 FlareMail，目标是逐步对齐 Web 业务能力并提升移动体验。服务端单 Owner、多域名、多地址不等于多用户登录。Gmail、Outlook、macOS 及通用 IMAP/SMTP 均为后续议题，不得未经授权扩大范围。

默认 Swift 6、SwiftUI、Swift Concurrency、URLSession、Observation、Swift Package Manager、Keychain、WebKit、Swift Testing/XCTest。iOS 18.0 与 com.knowsky404.flaremail 为初始工程配置候选，首次工程 PR 核对实际 SDK、签名与兼容性后固化；不自行注册 App ID。优先原生框架与小模块，不默认引入外部依赖、工程生成器或复杂架构。遵循 [DESIGN.md](DESIGN.md) 和 [架构](docs/ARCHITECTURE.md)。

## 服务端契约与安全

接入前读取上游当前默认分支及具体 SHA 的 API 文档、认证 hooks、领域契约与实际路由；记录证据，区分文档、代码与真机验证。接口缺失或不适用于原生客户端时，提交独立上游任务，不伪造端点或静默绕过认证。客户端 API 和服务端必须考虑版本兼容。不得在 App 内嵌 Cloudflare/Resend/APNs/MaaS 密钥，不复用 MCP 只读 token 做写操作，不通过复制 Safari Cookie 或全局 Access bypass 规避认证。认证方案以端到端验证为准；所有服务端权限由服务端执行。

登录凭据保存在 Keychain，数据按实例/Owner 隔离；退出、撤销和实例切换清除对应本地状态。默认不持久化正文/附件；离线能力需独立隐私设计。HTML、邮件、附件及第三方数据均不可信：安全渲染、禁用脚本、限制网络加载，远程图片显式授权。日志与测试 fixture 不含真实邮件和密钥。

保留实际 envelope recipient、回复 From、服务端发信授权、BCC 隐私、草稿版本、幂等发送、筛选范围、地址删除不删除历史邮件等业务不变量。不要在客户端自行替代上游业务规则。

## Git 与验证

开工读取本文件及相关文档，检查工作树，从核对后的 origin/main 创建独立 worktree 和任务分支（续做明确任务时复用）。不得直接在 main 开发或重置、清理、强推他人工作。小步原子提交；push、PR、合并、生产发布分别按授权执行。通过 PR 合并，默认 rebase；核对当前 head 的独立 Code Review、安全审查（启用时）和反馈处置，不把无检查或旧审查当作通过。远程 API 测试、真实邮件、生产数据变更、签名及 App Store 发布需要对应授权。

纯文档变更验证链接、差异和事实；代码变更按影响执行 Swift 单测、xcodebuild、模拟器、UI 测试和真机验收。Linux 可以验证可移植 Swift，但不能证明 Apple SDK 构建成功。没有可用 macOS 或真机时明确阻塞；不伪造结果。使用合成数据、mock 服务或明确隔离环境。详见 [开发指南](docs/DEVELOPMENT.md)。

交付报告给出分支、commit/PR、实际变更、已验证/未验证项目与风险。API、设计、配置、用户行为变化同步相关文档及双语 README；规划不得描述为已实现。遵守 Apache-2.0，未经许可证评估不得复制 AGPL 服务端代码或其他项目素材。

## Release and coordination

Use [release policy](docs/RELEASE.md): `VERSION` is authoritative. Check strict
SemVer, the Apple version projection and candidate history without granting
release permissions. Treat PRE as acceptance evidence, not a version label.

Assign one accountable lead and classify C0–C3 complexity separately from
R0–R3 risk. Default to useful, authorized delegation for separable C2/C3 work;
record sequential fallback without waiving review. Share one versioned spec
and acceptance IDs, scope writes to one author per file, and have the lead
verify the integrated evidence. Self-review is not independent. See
[coordination](docs/COORDINATION.md) for role boundaries and handoff.
