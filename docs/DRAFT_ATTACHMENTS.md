# Draft attachment changes · C v1

C3 / R3. Apple lead writes core, view, localized copy, fixtures, tests and documentation. Serial validation and independent exact review. [Web #79](https://github.com/KnowSky404/FlareMail/blob/829c69973e602ebb467879e4c830b3b093e6fbc0/docs/API.md#draft-attachment-operations) requires schema 50. Contract also checked against 162607dd. No deployment assumed.

- C1. With mailbox edits enabled, choose a plain-text draft under Mail by identity → managed address → Drafts. Confirm its typed selection and ordered ready file records. Add one explicitly picked file, rename one ID or remove one ID. Review the draft, sender, file name, size, MIME and digest. Never open, send, export or fetch mail attachments.
- C2. Require a coordinated, bounded regular file read, reject unsafe names and unsupported metadata. Use an exclusive protected temporary snapshot, remove it before review, keep frozen bytes only in memory. No stored paths, names, payload, draft text or credentials. Invalidate on close, cancellation, background, selection change, session retirement and revocation.
- C3. Confirm once. Refresh source and directory, require identical pins and sender. Reserve an independent origin/Owner marker for the exact framed bytes before POST. Block other file commands and changes to the same draft while pending. Historical confirmation permits explicit fresh selection only. Never infer success from a list, retry, fall back or discard unresolved evidence. Only GET can reconcile unknown results.
- C4. Verify protocol limits, collision and cancellation, old-server behavior, receipt integrity, cleanup, synthetic authenticated Worker/D1/R2 and iPhone/iPad fixture flows. Physical Files providers, data protection and deployed service are separate gates.

The separate [verified draft file transfer](DRAFT_FILE_TRANSFER.md) contract adds
explicit preview/export on compatible backends. The original file mutation route
and its receipt recovery remain unchanged. Original-message copy transport is
not a UI mutation option until the ordinary Forward editor binds its source.

独立的[草稿附件核验下载](DRAFT_FILE_TRANSFER.md)入口支持明确选择后预览／导出；
原附件变更和回执恢复机制保持不变。转发附件复制需等待普通转发编辑器绑定源邮件。
