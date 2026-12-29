# Adopted-editor attachment mutation readback · S5C helper

This is the pure source prerequisite for bringing the existing Draft Files
panel into the same receipt-bound New/Reply/Forward editor. It adds no UI
entry point, no upload route, no write action and no new persisted state.
Apple #117's existing explicit original-file copy uses the same shared
verifier after its already authorized receipt.

## Contract

* Build the expectation from the existing `DraftAttachments.Review` and
  the exact current reviewed draft before reserving its shared
  `FileProof` ledger marker. Check the binary frame length, exact JSON
  metadata, ordered draft pins, payload size/digest (add only), original
  pin (rename/remove), operation ID and request SHA-256. For a forward
  copy, the already typed copy review and exact destination are the input.
* Retain only the destination pin snapshot, proof, expected new metadata
  and an ephemeral SHA-256 content digest in memory. The digest uses
  length-framed exact UTF-8, distinguishes absent vs empty recipients,
  and preserves sender/identity options, Bcc presence, parent and ordered
  recipient values. Do not retain or persist file bytes, a recoverable
  upload frame, message body or recipient values in this helper.
* The existing strict authenticated receipt and current draft-selection
  parsers remain mandatory, along with current editor/source, Owner,
  generation, grant, operation epoch and ledger checks. Recheck the
  typed committed receipt against the expectation: exact owner, draft,
  operation/body SHA, action, timestamp, body revision, monotonically
  incremented attachment counter and new draft revision.
* Add (including original copy): exactly the returned new UUID with the
  expected immutable filename/MIME/size/digest; every previous pin still
  present with its exact order and bytes.
* Rename: the returned existing ID remains at its ordered position, only
  its expected name changes; all other pins and new file metadata stay
  unchanged.
* Remove: only the returned exact prior ID is absent; all other pins
  remain in their original order.
* Any changed body, subject, sender, identity option, recipient value or
  presence, parent, body revision or unrelated file pin fails closed, as
  does any counter, revision or timestamp inconsistent with the receipt. The previously reviewed draft
  itself must also match the expectation. A historical receipt alone
  cannot authorize a current editing baseline.

The helper never sends a request, commits a receipt or modifies the ledger.
The future adopted-editor integration must preserve the user's local text,
retain only this expectation after submitting, and on unknown outcomes use
the existing exact GET receipt lookup only. If a confirmed change's current
version cannot be established, require reopening the draft. Do not infer
the current files from an old operation marker.

## Verification

The synthetic unit matrix exercises actual binary review frames for add,
rename, and remove with exact ordered existing files, stale revision/counter,
wrong receipt identity, lost old pin, changed digest/name/type, reorder,
missing file, changed text and recipient presence, and canonically equivalent
but byte-different Unicode. Prior original-copy integrated Inbox/Sent tests
also exercise the shared verifier. No production/PRE/real mail, signature,
or TestFlight activity occurs.

## 简体中文

本批仅增加纯源码核验层，作为同一个草稿编辑器内接入既有附件面板的前置依赖；
不增加 UI、真实上传入口、新 API 或持久状态。复用已有附件操作的二进制 Review
和 FileProof 账本，严格绑定当前草稿版本、完整有序附件 pin、操作摘要以及新增/
重命名/移除的唯一附件元数据。只在内存中保留必要 pin、证明和正文/收件人等
不变内容的精确 UTF-8 分帧摘要，不保存原始上传数据、可重放请求、正文或收件人。

必须先取得既有严格回执和当前草稿核验，并由上层继续验证 Owner、窗口、授权、
操作 epoch 与账本。新增只能出现指定回执 UUID 的新文件，旧文件顺序及 pin
完全一致；重命名只能改变指定文件名称；删除只能移除指定文件。其他正文、
收件人、发件身份、已有附件的变化，或不符合回执的版本、时间及计数，都将拒绝
把回执视为新的编辑基线。异常只查询既有原操作回执，不重发；真实当前版本无法核验时
必须重新打开草稿。原邮件附件复制也复用同一核验层。
