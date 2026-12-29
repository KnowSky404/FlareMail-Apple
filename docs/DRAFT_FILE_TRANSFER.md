# Verified draft file transfer · C3/R3

Source-only contract. Backend [#106](https://github.com/KnowSky404/FlareMail/pull/106)
(merged `1dcefed1`) adds explicit draft export; [#109](https://github.com/KnowSky404/FlareMail/pull/109)
(merged `6219d695`) adds single-file copy into a draft. Both require composition
and file storage on schemas 50–52. The older shared PRE/schema43 is **not**
compatible. This does not exercise a deployed account, expose a provider or
send a message. [Upstream API](https://github.com/KnowSky404/FlareMail/blob/6219d695dd2a3ac796f6321679efc273ac4d43df/docs/API.md)
and exact route/guard implementations were reviewed. The existing user sign-in,
current scoped selection and session edit consent remain prerequisites.

* For a chosen current draft file, the typed request sends the complete ordered
  pins and draft revision to `POST /api/workspace/composition/v1/attachments/export`.
  It never passes a legacy download URL, filename-as-ID, Range or a storage key.
  The verified reply needs status 200, exact attachment ID, `d1.<revision>`,
  length, SHA-256 Content-Digest and actual bytes, octet-stream,
  private no-store/nosniff/no-referrer/sandbox headers and exact Unicode
  Content-Disposition (ASCII scalar fallback and RFC8187 filename*).
* Plain UTF-8 `.txt` (≤256 KiB, no NUL) can be rendered as literal native
  text. Ordinary PDF/image candidates can produce a bounded, inert first
  page/frame PNG, not a WebView or interactive PDF with links. Original input
  is bounded to 8 MiB; image dimensions, thumbnail and output bytes are capped.
  Unsupported or malformed content is explicitly Files-export-only. Neither
  a verified SHA nor preview claims that a file is malware-free. An explicit
  Save to Files writes only a verified protected temporary copy; the app
  never chooses or overwrites a destination. Dismissal, scope or consent loss,
  inactivity and expiry clear the current bytes and leased file. A new export
  window or file, composition text, legacy text, or non-catalog filing mutation
  reserved by another local window for the same scoped Owner synchronously
  revokes the old window and its own lease before continuing. Changes from
  other devices are not remotely revoked; they are checked on fresh selection
  before/after each network transfer or Files staging, and already completed
  user-owned destinations are never touched.
* Original-copy metadata is available only for one file ID from the accepted
  current unsearched active Inbox/Sent typed reader and exact composition
  selection (`POST .../attachments/copy/selection`). The strict response
  binds full file metadata and opaque `fc1.<digest>` proof to Owner, source
  target/revision and the current original intent. Copy explicitly targets a
  selected current draft in the same managed address/domain (`POST .../attachments/copy`).
  The reviewed source and destination snapshots are revalidated before
  confirmation. The request is frozen UTF-8 JSON (not a binary upload frame),
  and only the shared attachment ledger/GET receipt can recover an unknown
  result. The local marker contains the exact operation/request digest and an
  opaque source digest, never original filename, object URL, payload or body.
  A valid historical receipt is not current state: reselect before the next
  operation. No download-and-upload workaround, automatic retry or send.

Native entry point: Mail by identity → managed address → Drafts →
Draft attachments → Preview or download. The panel reselects the immutable
draft and current directory before and after download, and again around Files
staging. The original-copy proof and fixed authenticated transport are compiled
but have no public mutation entry point in this batch: the ordinary Forward
composer must retain the current typed original and exact newly observed draft
provenance first. Nothing copies automatically.

Acceptance targets: exact synthetic wire, strict malformed/cross-scope/late replies,
Unicode disposition, byte/preview limits, private isolated lease and ledger
receipt, old server/no fallback, iPhone/iPad UI and isolated server fixture
before any independent real-user acceptance.

## 简体中文

本批为源码契约。后端 #106 支持草稿附件显式预览／保存前的完整下载校验；
#109 支持同一受管地址内原邮件单个附件复制到草稿，均要求 schema 50–52。
不读取现有真实邮件、不启用发送。仅在当前受控会话、明确选择和当前版本可核验时操作。
下载校验完整文件长度及 SHA-256、附件 ID 与修订号、精确的 Unicode 文件名响应头，
然后才允许用户选择原生文字或有限静态 PDF／图片预览，其他类型只允许用户主动保存到文件。
没有任意链接或 WebView；临时文件使用现有私有保护租约，关闭／失去当前范围时清除。同一受管账户的本地窗口预留附件、正文或非目录归档变更，或者打开新导出时，旧窗口即时失效，
只释放其自己的临时文件。其他设备通过传输及暂存前后重新核对版本发现变化，并不跨设备
实时撤销；绝不会删除用户已经保存的文件。
复制附件只走服务器新对象复制，不在客户端先下载再上传。源与目的草稿分开复核，
显式确认一次；共享已有附件回执锁，异常时仅查询原 GET 回执，不重复提交。
入口：按身份查看邮件 → 受管地址 → 草稿 → 草稿附件 → 预览或下载。
草稿下载前后与保存临时文件前后均重新核对同一草稿及当前身份。原邮件附件复制的严格协议和
传输已准备，但本批不开放写入口；后续需在普通转发编辑器内绑定已验证的原邮件和新建草稿，
不会自动复制。旧服务器或不可证明的附件继续不可用。
源码验证不是现有 PRE／生产环境或实际发信验收。
