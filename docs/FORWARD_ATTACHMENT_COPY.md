# Selected original attachment in the adopted Forward editor · S5B

This batch connects the independently reviewed original reader (#115), typed
copy/export wire (#112), and receipt-bound editor (#113). It adds **one
explicit server-side attachment copy into an already created Forward draft**.
It does not send mail, copy all attachments automatically, or download source
bytes to the app.

## User flow and exact boundaries

1. Prepare a verified text Forward from a current unsearched managed Inbox
   or Sent row, confirm creation of the unsent draft, and enter the same
   receipt-bound editor. Old local-only file references remain preview-only.
2. Choose original attachment. If the draft has unsaved text/address edits,
   the action stays disabled until the user explicitly saves them. The
   current source and destination must share the exact Owner/address/domain
   and sending identity. Source page/row, editor, instance, grant and
   generation must still be current. The original must still support the
   exact independently verified source reader. The choice list contains
   only eligible metadata and files that fit the remaining draft budget.
3. Explicitly select one file, freshly read the original again, obtain the
   backend's `copy/selection` full pin and `fc1` revision, strictly reselect
   the unchanged destination and present the filename/size for review.
   Metadata or links alone are not authority to copy.
4. Explicitly confirm **Add to draft**. Revalidate the complete original
   candidate, fresh exact source pin, current destination content and
   ordered attachment pins, edit grant and operation epoch. Reserve the
   ordinary file operation ledger before the only `attachments/copy` POST.
   This invalidates the older private draft-download lease for that Owner.
   No raw source attachment bytes or arbitrary URLs pass through the app.
5. An ambiguous response remains unknown; there is no second POST,
   automatic retry, or fallback to download/upload. Check receipt performs
   only the existing exact GET by operation ID and request SHA-256. The
   ledger persists the opaque source-pin digest, exact destination and
   operation metadata, never a recoverable POST body, original filename,
   original body, or file bytes. Closing/backgrounding still permits the
   existing generic draft-file receipt recovery path.
6. On an exact committed receipt, finish the operation ledger and strictly
   reselect the same draft at the receipt timestamp. Compare unchanged
   text, sender/options, recipients/Bcc presence, body revision, the exact
   original file order and the one new returned attachment ID/name/type/
   bytes/hash. Only that evidence updates the current editor's typed
   selection and stamp. The text form remains intact (no implicit reset,
   including late local input). If exact readback fails, show the historical
   confirmed result and require reopening Drafts rather than speculating
   about the current version. Editing stays locked throughout a pending
   copy/receipt; cancellation before the write never discards text.

The existing source/auth/draft permission boundaries and limits remain:
at most 10 files, 12 MiB aggregate, 8 MiB per eligible file, no inline/CID,
and exact permitted metadata/MIME rules. Original identity changes or
unsupported sources fail closed. A different window/operation cannot
reuse the current proof or authorize the selected source.

## Verification

Synthetic Core model integration covers the actual adopted Inbox and Sent Forward workflows,
explicit dirty/cancel/selected-file gating, stale source/reader/pin/draft,
grant loss and late responses, shared ledger reservation, lost/malformed
receipt with exact GET recovery, and readback content/hash drift. The
source reader itself already tests both typed Inbox and Sent, including
strict raw wire, untrusted paths and eligible metadata. The opt-in UI
fixture uses generated synthetic names and a lost-response receipt. It
never connects to actual mail, production, PRE, or TestFlight.

## 简体中文

本批把原邮件附件选择接入已创建的转发草稿编辑器。先明确创建未发送的正文草稿，
再按需选择一个真实原邮件附件。若有尚未保存的正文或收件人修改，必须先显式
保存，或取消附件选择，不会隐式丢失文字。原邮件必须仍是当前受管身份下的
Inbox/Sent 实际行，Owner、地址、域名和原选中版本保持一致。

候选附件列表只是元数据，不构成复制权限。用户点选后再次严格核验原邮件，并
请求后端 `copy/selection` 的完整 SHA-256/fc1 pin，再核对目标草稿并展示所选
文件，必须再次明确确认才通过共享文件操作账本提交唯一一次复制请求。结果不明
时仅按原操作 ID/请求摘要查询 GET 回执，绝不重发或回退到下载再上传。确认回执
后，只有目标草稿的正文、收件人、已有文件 pin/顺序及新增文件全部严格一致，
才能在原编辑器继续修改；否则显示已确认的历史结果，要求重新打开草稿。
不会发送邮件，不会自动复制附件，也不会访问真实邮件/生产/PRE。
