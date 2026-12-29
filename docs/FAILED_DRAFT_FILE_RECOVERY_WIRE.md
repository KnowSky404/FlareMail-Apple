# Definitely failed historical draft attachment · dormant typed wire

This source-only Core tranche mirrors the independent backend recovery
contract at FlareMail main
`2df1f8c813ab5b78ee3cd13940b0ef35e07e765c`:
[server recovery selection and abandon](https://github.com/KnowSky404/FlareMail/blob/2df1f8c813ab5b78ee3cd13940b0ef35e07e765c/src/lib/server/workspace/failed-draft-file-recovery.ts),
[HTTP route](https://github.com/KnowSky404/FlareMail/tree/2df1f8c813ab5b78ee3cd13940b0ef35e07e765c/src/routes/api/workspace/composition/v1/attachments/recovery)
and [F4C.1 / F4C.2A](https://github.com/KnowSky404/FlareMail/blob/2df1f8c813ab5b78ee3cd13940b0ef35e07e765c/docs/specs/web-real-send-compatibility.md).
No session route, app model, UI or feature flag is wired by this batch.

## Contract and limits

* Only the verified, currently selected unsearched managed Drafts row
  can create the scope. Revalidate the exact ordinary typed source, strict
  current identity directory and sending identity; bind the actual
  authenticated schema 53–56, origin, Owner, target, source row/page,
  connection generation and edit grant. The initial observed timestamp
  must still match that row; stale scopes cannot adopt new metadata.
* The read-only POST
  `/api/workspace/composition/v1/attachments/recovery/selection`
  contains only `ownerUserId` and exact `target`. Its strict response
  admits only version 1, the matching schema and owner/target, opaque
  `fr1.<sha256>` revision, timestamp, body/attachment revisions, ready
  count, bounded definitely-failed summaries and `failed`, `clear`
  or `uploading`. Uploading cannot expose failed choices. A response
  with foreign IDs, unsafe filenames, duplicate rows, invalid sizes,
  unsupported schema, untrusted extras or malformed wire fails closed.
  No body, recipients, filename from an editable input, object key, raw
  bytes, or ready pin is obtained by this operation.
* A choice consumes one exact in-memory failed selection. Preparing the
  review does not send anything. Only one selected failed file can be
  confirmed, after a **fresh identical** recovery selection and current
  scope. Its query must be issued after review on the monotonic clock;
  parsing an earlier response again does not make it fresh. Its one bounded JSON POST to `.../recovery/abandon` contains
  owner, target, issued schema, recovery revision, expected timestamp,
  body and attachment revision, selected attachment ID, unique operation
  ID and explicit `confirm:true`. It contains no recoverable file
  payload, filename, raw body or recipients. A cancelled/stale/failed
  confirmation cannot produce a second request. Avoid initiating a
  change at the counter ceiling where the backend's incremented
  recovery selection would no longer be readable.
* The opaque marker stores the exact scoped IDs, issued schema, previous
  revision, timestamp and counter, selected ID, operation and request
  SHA-256, and a domain-separated commitment to the unchanged body
  revision, ready count and ordered remaining failed summary metadata.
  No filename, subject, raw body, Bcc, object key or bytes are persisted.
  The unchanged existing remove receipt contract is verified using its
  exact owner, target, operation, SHA, attachment, updated timestamp,
  incremented counter, unchanged body revision and expiry. The strictly
  parsed raw values must match before the existing receipt verifier.
* An ambiguous response permits **only** the existing scoped
  `GET /api/workspace/composition/v1/attachments?entityKind=draft&folder=drafts&id=...`
  with the exact original operation and request SHA headers, and then a
  fresh metadata read at the receipt timestamp. The issued schema must
  still match. The metadata commitment checks exact remaining IDs,
  ordered names/MIME/sizes, unchanged ready count/body revision,
  incremented counter and a different recovery revision. Status
  `uploading`, missing/extra/changed metadata, or stale/expired
  receipts cannot resolve. `clear` means only the metadata issue cleared;
  there is no conversion to an editable ready draft, binary read or send
  authority. A later user action must independently obtain a normal
  typed composition selection and ready object proof.

## Integration gate (not implemented)

The dedicated marker shape is ready for later integration, but no disk
ledger is instantiated here. A future coordinator must serialize this
marker against the existing file, text, create, filing and real-send
admission in both directions; reserve the exact proof before taking
the one confirmation request; retain the marker until receipt and
metadata readback both verify; and use GET-only recovery after closing
or relaunch. The coordinator and transport must recheck current
auth/owner/schema/source scope before and after every await, enforce
fixed routes, response caps and no redirect/fallback/retry, and create
a fresh managed-row scope before any further abandon. No physical R2
cleanup, upload cancellation, re-upload, actual mail, production/PRE,
signature or TestFlight is included.

## 简体中文

本批仅实现未接入会话、界面及持久账本的类型化核验层，对齐服务端 schema
53–56 的历史**明确失败**附件恢复契约。仅在已核验的当前受管草稿行明确选择，
请求中只有准确 Owner、草稿和身份。若有任何上传中附件则不提供可取消选项。
选择一条明确失败的附件后，必须再核实同一份完整恢复元数据并明确确认，
由未来集成层先持久预留唯一操作，再获取一次 POST。结果不确定时仅可用
原操作 ID 和 SHA-256 查询既有附件移除回执，不重试或回退。严格核对回执及
当前恢复元数据后仅确认失败行逻辑取消；其余元数据、正文版本和 ready 数量
必须保持不变，`clear` 不代表真实附件对象有效或可编辑/发送。持久证明只含
必要标识与元数据摘要，不保留文件名、正文、密送或附件内容。后续需单独集成
统一操作锁、账本、访问授权、固定传输及界面；本批无真实网络操作。
