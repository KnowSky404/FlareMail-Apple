# Original attachment reader evidence · S5A

Source-only preparation for the native Forward editor. This batch has **no
public UI or copy mutation entry point**. FlareMail backend #109 (merged
`6219d695`) implements the separate source file selection/copy contract;
Apple #112 typed that contract. The present helper only reads the original
message's acceptable attachment metadata.

## Evidence and routes

* Begin with a live, unsearched managed identity row from Inbox or Sent, the
  original source token and page, and the exact previously selected
  composition revision. An independent raw directory response must still
  allow the managed sender, and for Inbox the managed receiver. Strict raw
  JSON composition selection must match the preserved selection including
  owner, target, revision, visible subject/identity text and ordered text
  pins. Archive, search, absent/stale row or changed identity are not
  equivalent sources.
* Inbox's row must bind the exact original message ID, timestamp, envelope
  recipient and recipient address. Read only the fixed scoped
  `GET /api/workspace/messages/email%3A<id>/detail?attachmentScope=inbox-v3`.
  Verify the complete `inboxScope` (active, Owner, Inbox, inbound, address,
  domain, recipient, date and source message revision), typed raw detail
  message ID, recipient, date, and complete unique attachment metadata.
  Reject malformed or contradictory relative file paths. The `i3` pin in
  Inbox-v3 is only available for eligible small text; a null value for
  PDF/image is legitimate and is **not** proof of readiness. Small text
  without its i3 pin is not listed; a contradictory non-text i3 pin fails
  closed. Every already-known text pin from the composition selection must
  match the complete reader projection; a missing or altered pin rejects
  the source, not just that row.
* Sent uses only the fixed typed
  `GET /api/workspace/messages/<id>/body?entityKind=message&folder=sent`.
  The typed body response binds exact active Owner/message ID/folder and
  complete ready attachment metadata. Raw JSON is checked strictly and
  contradictory optional links rejected. Both reads are transport-bounded
  (Inbox 512 KiB, Sent 2 MiB); the existing authenticated same-origin session
  rejects redirects, late generation and authorization loss. Links are
  compared only as evidence, never opened.
* Only eligible ordinary, non-inline, non-CID text/PDF/image candidates
  under existing size/name/content-type rules are returned. The helper
  retains no message body, object key or file payload; its short-lived
  evidence expires after 60 seconds. A fresh independent read may have a
  different observation nonce but must match the complete same source/file
  metadata. A list item is **not** a copy pin.

Before publishing candidates, the forthcoming editor integration must
reselect the same original source again and check the current local
editor/window, generation, edit grant and identity. Before copying a
specific file it must obtain the explicit #109 `copy/selection` response
with exact immutable SHA-256 and `fc1` pin and revalidate both source and
destination. Neither an attachment name, a link, an assumed ID, nor a
previous observation may substitute for that pin. No actual copy, file
upload/download, email send, production/PRE access or TestFlight release
occurs here.

## 简体中文

本批只提供转发编辑器的原邮件附件元数据核验层，不开放 UI 入口，也不复制附件。
必须存在当前未搜索的受管身份、对应行、原邮件 token/page、严格的当前目录和原选中
版本，发件权限及（若为收件箱）收件权限仍有效。收件箱走带 scope 的固定 Inbox-v3
详情请求，严格核对 Owner、活跃邮件、受管收件地址/域名、邮件 ID、时间戳等；
二进制附件的 i3 值可以为空，这不能直接作为可复制证明；缺少 i3 pin 的小文本不列为候选。
已核验的原邮件文本附件 pin 必须在完整 reader metadata 中一致，缺失或变化即拒绝本次源选择。已发走固定的 typed Sent
正文接口，核对 Owner、来源、完整附件元数据与允许的相对路径。只读取有上限的
JSON 元数据，不使用服务提供的任意链接、不下载原件、不缓存正文或原文件。

候选列表仅表示该附件可进一步核验。后续用户明确点选后，必须再查询 #109 的
copy/selection，获得与原邮件版本和实际对象匹配的 SHA-256 与 fc1 pin，重新核验
原邮件和目标草稿，在当前编辑权限下确认一次复制；异常仅原操作回执查询。
