# Local attachments in the adopted draft editor · S5C

The receipt-bound New, verified Reply and Forward editor now offers the
existing Draft attachments sheet without reopening the Drafts mailbox.
No new server mutation, storage schema, send permission or provider is added.

## User flow

1. Explicitly create the unsent draft and enter the adopted editor. Save
   any pending subject, body or recipient edits before managing attachments.
   The paperclip action does not discard edits or upload automatically.
2. Choose exactly one local file through the system Files picker. The same
   existing private snapshot, supported type/size limits and explicit
   upload review apply. Rename and removal also require a separate exact
   review. Preview/download is opt-in and follows the existing strict draft
   binary export and protected file lease.
3. Before each operation, reselect the exact same draft and sending identity,
   strictly parse current directory and selection, validate all prior ordered
   file pins, and bind to the original window, Owner, generation and grant.
   The existing FileProof ledger reserves the operation before the single
   POST. The temporary in-memory readback expectation retains only pins,
   the proof and a length-framed SHA-256 content digest, not replayable
   upload data or raw message contents.
4. A lost or invalid response can only be checked via the exact existing GET
   receipt. Never repeat the POST. After a committed receipt, strictly
   reselect the same draft at the recorded timestamp; verify unchanged
   text, sender, recipients and previous file pins plus the exact addition,
   rename or removal. Only then update the same editor's baseline and stamp.
   The local text form stays intact, and subsequent saved text retains the
   new attachment pins.
5. If the sheet is closed during an unknown operation, its existing opaque
   ledger marker enables the generic Drafts receipt recovery. The old
   composer is no longer an editing/send baseline. If the receipt committed
   but readback cannot establish the current version, show confirmation
   only and reopen Drafts. There is no inferred current version or replay.

Local attachment management, original-file copy, text mutation and
real-v2 send phases cannot overlap in one adopted editor. The real-v2
capability probe can refresh after the sheet closes, not while it is active.
Existing same-owner operation ledger and same-draft pending-send guards
remain; unrelated drafts are not newly locked by this sheet.

## Verification scope

The model fixture covers New, Reply and Forward, dirty-state/cancel,
strict frame and receipt, malformed receipt, GET-only recovery, stale or
changed pins/text, export lease, close/late response, permission revocation,
rename and removal, and subsequent explicit text save without losing files.
A separate opt-in unsigned simulator fixture exercises the actual Apple
editor and existing attachment panel with an app-owned synthetic text
snapshot. No production/PRE access, live mail, signed build or TestFlight
submission is included. Physical Files provider interaction remains a
separate acceptance item.

## 简体中文

同一个已创建的写信、回复、转发编辑器现在可以直接打开既有附件管理面板。
若有未保存的正文、主题或收件人修改，先显式保存；不会自动丢弃或上传。
单个文件需经过明确选择、预览核验、上传确认，重命名和移除同样必须确认。
每次变更均严格绑定同一草稿、Owner、窗口及授权，使用既有 FileProof 账本
预留一次操作，再提交一次 POST；结果不确定时仅查询准确操作回执，
禁止重发。只有当前草稿严格回查确认正文、收件人、发件身份及其余附件
不变，且指定文件变更准确，才更新同一编辑器的版本；后续保存正文继续使用
最新附件 pin。未知结果关闭后可在 Drafts 查询原回执，不再使用旧编辑基线。
附件管理期间不允许当前编辑器同时修改正文、选择原邮件附件或准备真实发送；
保持已有其他草稿独立操作边界。实际系统 Files 提供者和真实服务验收另行进行。
