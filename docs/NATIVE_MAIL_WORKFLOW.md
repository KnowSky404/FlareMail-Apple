# Native mail workflow parity

Baseline: native main `f051971`; upstream Web/API
[`c655e89`](https://github.com/KnowSky404/FlareMail/tree/c655e89ef8be342c4e8fa49be99f45209bbc7076).
The [Gmail iOS guide](https://support.google.com/mail/answer/18522?co=GENIE.Platform%3DiOS)
places folders and labels in a leading menu; the
[Apple split view HIG](https://developer.apple.com/design/human-interface-guidelines/split-views)
favors adaptable content panes and an optional way to show hidden navigation.
We adopt a temporary on-demand drawer of the supported folders without
adding a permanent pane or changing the existing contextual reader.
Drafts is intentionally separate because it does not yet offer a server-backed
draft list. Filters (Unread/Starred/Needs attention) are not pseudo-folders.

## Next acceptance gates (not implemented by the navigation batch)

1. Delayed automatic read, initially only a positively verified inbound Inbox
   detail with the existing server mutation opt-in, active scene and stable
   message/session/query/filter scope. Two seconds after successfully displayed
   body is a product choice (not a documented Gmail timeout). Cancel before
   dispatch when leaving the reader, changing origin, tab or mailbox, expiry,
   logout, selection loss, background or failed read. Provide an off preference.
2. Use only the current explicit selected-row mutation API (one owned inbound
   ID; no expanded thread/identity scope). Existing API has no expected
   read-revision field. Do not silently retry ambiguous responses, claim
   confirmation, or overwrite a manual unread action. Serialize local writes
   per scope and keep the active reader/anchor while a confirmed summary updates.
   A pending or uncertain read requires deliberate status feedback; cross-device
   read/write ordering is not guaranteed by the current contract.
3. Prioritize ordinary read/search/triage UX, per-folder unread counts from
   authoritative scoped metrics (not local page counts), explicit single-row
   unarchive and starred navigation if ownership scope is verified.
4. Separate work: server-backed draft list/restore, definitive owned Sent body
   (existing fallback must stay closed), safe local attachment download,
   attachment draft optimistic revisions, explicit delete/trash/bulk selection,
   label/identity filtering and management. Each must follow real route and
   response semantics and independent privacy/security review. Do not add live
   endpoints from documentation alone.
5. Keep compose/reply limited to existing explicit reviewed send authorization.
   Never test with live mail; use synthetic fixture or isolated fake delivery.
   No new outbound, external provider, production or public distribution scope.
