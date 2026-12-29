# Definitely failed historical draft attachment · typed recovery

This source-only Core tranche mirrors the independent backend recovery
contract at FlareMail main
`2df1f8c813ab5b78ee3cd13940b0ef35e07e765c`:
[server recovery selection and abandon](https://github.com/KnowSky404/FlareMail/blob/2df1f8c813ab5b78ee3cd13940b0ef35e07e765c/src/lib/server/workspace/failed-draft-file-recovery.ts),
[HTTP route](https://github.com/KnowSky404/FlareMail/tree/2df1f8c813ab5b78ee3cd13940b0ef35e07e765c/src/routes/api/workspace/composition/v1/attachments/recovery)
and [F4C.1 / F4C.2A](https://github.com/KnowSky404/FlareMail/blob/2df1f8c813ab5b78ee3cd13940b0ef35e07e765c/docs/specs/web-real-send-compatibility.md).
The pure wire and scoped session transport were merged in #126/#127.
This coordinator and UI tranche connects those methods under the existing
self-hosted internal profile; no feature configuration or live deployment
is changed.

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

## Current native coordinator and UI

* In an explicitly opened ordinary managed-address Drafts row, a strict
  normal composition selection remains the first path. Only the exact
  documented COMPOSITION_CONFLICT response can initiate investigation.
  The actual URLSession loader retains this one bounded (16 KiB) strict
  same-origin draft selection POST 409 JSON response only with private,
  no-store and no range; every other selection error stays status-only.
  Malformed error bodies are discarded. Before showing a recovery choice, the authenticated owner-bound
  GET /api/workspace/send-mode must identify schema 53–56, the
  current managed directory must match, and the exact active detail
  GET /api/workspace/drafts/:id?active=1 must independently verify the
  active v1 receipt, sender, row timestamp, text and recipient shape, safe
  attachment metadata and at least one genuinely failed or uploading row.
  The typed recovery selection must match that evidence (body generation,
  attachment counter, ready count, failed IDs/names/types/sizes and status).
  The existing exact active-detail GET now streams the same 512 KiB limit,
  with the backend's private/no-store JSON contract, same URL and no range;
  other legacy GET routes remain unchanged. Generic errors,
  missing/foreign/unsafe detail, or ready-only detail never
  expose the recovery UI. No contents from the detail are retained.
* One explicitly selected failed item opens an in-memory confirmation;
  cancelling consumes the selection and requires a fresh Drafts open. The
  confirmation checks the original authentication epoch, row/page, edit
  grant, controller generation, current directory/schema and fresh active
  detail and recovery selection. The shared MainActor admission checks
  other active/pending text, file, creation, filing/restore, and real-send
  proof before reserving the exact owner/origin proof. Existing normal
  draft mutation routes consult this ledger in reverse, with a same-draft
  lock for text/file/send and a conservative owner-wide lock for creation
  and filing where their exact destination may be unknown. No unrelated
  owner is blocked. Draft file and creation preview epochs are invalidated
  upon reservation.
* A lost acknowledgement, closing, or revoking access after reservation
  leaves the opaque marker. Reopening the actual same managed draft
  prioritizes the exact pending marker over ordinary editing and offers only
  explicit receipt lookup; outdated or mismatched schema/owner/identity,
  expired receipt or changed readback leaves it locked. There is no retry,
  reconstruction of an abandon from stored proof, or background operation.
* A successful readback settles the marker and shows a metadata-only result.
  More failed rows require a fresh selection of the current Drafts row for
  each separate action. Even a clear result cannot create an editor, permit
  upload or send, or assert ready objects exist. Close, refresh and explicitly
  reopen the managed draft; the normal selection uses strict raw parsing
  and independently verifies ready objects. Earlier unsaved local text cannot
  be overwritten by an attachment-recovery result.
* No physical R2 cleanup, upload cancellation, re-upload, actual mail,
  production/PRE, signature or TestFlight is included. Host tests and opt-in
  simulator fixture use synthetic data and an isolated temporary ledger.
  An opt-in local TLS fixture (scripts/test_loopback_tls.py --failed-recovery)
  tests the actual URLSession bounded loader with a dedicated loopback-only
  certificate; no live service or trust settings are changed. Ordinary and real-v2 build flags remain unchanged.

## 简体中文

本批已将既有 schema 53–56 失败附件协议及独立回执账本接入当前受管身份的草稿编辑入口。
仅在用户明确打开未搜索的草稿、普通选择返回确切冲突、当前认证模式及严格活跃详情都核验通过，
并有明确失败或正在上传的安全文件元数据时，才显示恢复内容。上传中只读。
显式选择一条失败记录，核对后单次提交逻辑移除；取消无更改。再次确认前重新核对认证代次、
目录、草稿行、当前会话授权与完整恢复元数据。与正文、附件、创建、归类、恢复和发送变更共享操作准入，
避免不同窗口重复修改。结果未知仍保留原操作的最小持久证明，重新打开同一草稿后只查询原回执。
明确核对成功后也仅确认失败条目逻辑移除，不自动打开编辑器、不发送、不物理删除或重传。
即使无失败条目，也须关闭刷新并显式重新打开当前草稿，由严格普通选择重新核验正文及附件。
无真实网络、生产部署、邮件发送或 TestFlight 操作。
