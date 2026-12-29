# Definitely failed historical draft attachment · dormant typed wire

This source-only Core tranche mirrors the independent backend recovery
contract at FlareMail main
`2df1f8c813ab5b78ee3cd13940b0ef35e07e765c`:
[server recovery selection and abandon](https://github.com/KnowSky404/FlareMail/blob/2df1f8c813ab5b78ee3cd13940b0ef35e07e765c/src/lib/server/workspace/failed-draft-file-recovery.ts),
[HTTP route](https://github.com/KnowSky404/FlareMail/tree/2df1f8c813ab5b78ee3cd13940b0ef35e07e765c/src/routes/api/workspace/composition/v1/attachments/recovery)
and [F4C.1 / F4C.2A](https://github.com/KnowSky404/FlareMail/blob/2df1f8c813ab5b78ee3cd13940b0ef35e07e765c/docs/specs/web-real-send-compatibility.md).
The pure wire was merged in #126; the following dormant session tranche
adds only typed recovery transport and its scoped ledger wrapper. No app
model, UI, feature configuration or live service is enabled.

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

## Dormant session boundary and coordinator gate

Under the existing ordinary internal/self-hosted compile profile (not the
fake draft simulation), `session.failedFileRecoverySessionEpoch()` supplies
the authenticated password-session UUID. It is distinct from the controller
connection generation, edit grant and row/page UUIDs captured in `Scope`.
The caller must supply an exact current `Scope` and a MainActor `isCurrent`
closure checking the actual current Owner/schema/row/controller/grant; the
session checks its own auth epoch/origin and that closure before and after
exchange. In a synthetic UI profile the typed injected exchange is available,
but the actual recovery URLSession route is denied.

* `readFailedDraftFileSelection(query,current:sessionEpoch:isCurrent:)`
  reads only the typed metadata selection. The caller must still recheck its
  actual current row after awaiting. The selection is not an editable draft.
* `FailedDraftFileRecovery.Store(origin:owner:root:)` wraps the existing
  `OperationLedger<Proof>` with exact origin/Owner checks. It admits only a
  matching opaque proof and retains it across unknown/error/cancelled outcomes.
  `Review.confirm(current:fresh:reserve:)` receives the exact fresh query
  result and reserves through this Store before producing the MainActor
  single-use `Confirmation`. The handoff contains no copyable request property.
* `abandonFailedDraftFile(confirmation,current:sessionEpoch:store:isCurrent:)`
  verifies the same actual durable pending proof and consumes the volatile
  handoff before exposing the request for its one exchange. Stale, busy,
  cancelled or mismatched store/context burns the handoff without releasing
  the reservation. No method accepts an arbitrary raw URLRequest or creates
  a confirmation from persisted proof. The transport returns only the
  strictly parsed existing remove receipt, not a new editable draft.
* `lookupFailedDraftFileReceipt(query,current:sessionEpoch:store:isCurrent:)`
  requires the exact original pending proof from that same Owner+origin
  Store, current authenticated epoch and issued schema. Its only operation
  is the exact existing scoped GET. `readbackFailedDraftFile(receipt,current:
  sessionEpoch:store:isCurrent:)` checks the same pending proof and performs
  the separate metadata-only selection/readback. Neither method can submit,
  replace or retry a mutation. The Store is not automatically released; its typed
  `finish(result,current:)` requires the exact verified metadata readback
  (which is constructed only after the receipt and commitment checks)
  and still-current scope/proof.

The existing bounded v1 transport reserves the recovery namespace and exact
recovery receipt GET without changing ordinary binary file and receipt
routes. Both actor and ephemeral session inspect the exact final method,
path, target, headers and bounded JSON (8 KiB requests, 16 KiB responses),
reject redirects, query override, legacy idempotency, malformed encodings or
extra fields. Responses must be same-URL private/no-store JSON with no range;
error bodies are not retained. A current 401 retires auth even during
cancellation. At most one recovery abandon is in flight on its session actor;
under REAL_V2 the actor also blocks overlapping real confirmation. No
automatic retry, fallback, physical object access or delete exists here.

**Model/UI integration remains unimplemented.** The future coordinator must
serialize this marker against normal file, text, create, filing and real-send
admission in both directions across current windows, rebuild current scope
from actual authenticated schema/directory/row/Owner, and maintain its own
operation locks and current grants throughout async transitions. All other
draft changes still require their own independent server/ready-file checks.
A `clear` result cannot establish ready file integrity or permit sending.
No physical R2 cleanup, upload cancellation, re-upload, actual mail,
production/PRE, signature or TestFlight is included. The new session tests
use a synthetic injected exchange and actual isolated local ledger metadata;
no real endpoint or URLSession is called.

## 简体中文

本批补充独立会话传输和精确 Owner／实例的现有账本封装，尚未接入产品界面及模型，对齐服务端 schema
53–56 的历史**明确失败**附件恢复契约。仅在已核验的当前受管草稿行明确选择，
请求中只有准确 Owner、草稿和身份。若有任何上传中附件则不提供可取消选项。
选择一条明确失败的附件后，必须再核实同一份完整恢复元数据并明确确认，
由未来集成层调用 Store 持久预留唯一操作，传输层核验同一预留并消费一次性 handoff，才可执行一次 POST。结果不确定时仅可用
原操作 ID 和 SHA-256 查询既有附件移除回执，不重试或回退。严格核对回执及
当前恢复元数据后仅确认失败行逻辑取消；其余元数据、正文版本和 ready 数量
必须保持不变，`clear` 不代表真实附件对象有效或可编辑/发送。持久证明只含
必要标识与元数据摘要，不保留文件名、正文、密送或附件内容。后续需单独集成
统一操作锁、访问授权及界面；本批固定传输仅用合成注入测试，无真实网络操作。
