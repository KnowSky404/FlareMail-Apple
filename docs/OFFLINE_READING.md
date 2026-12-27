# Native structured reading · E5A

C3 / R3. Apple f8668c53bac488da6c5784c2ad77382499f19d598989e65f9e37b9db0c999ac2, Web 11fb710760eda395d65b59263ca15a57c11658f2 (design-only delta from 080c130c). Internal feature builds only. The launch point is a selected inbound Inbox or Archive detail advertising HTML. Plain text remains the default. Formatting explicitly fetches the existing authenticated safe document once per tap. Projection and display after that request are offline and memory-only.

- R1 · Require the same session, reader, accepted message, recipient, page and visible route. Guard selection before and after loading. Reset on cancellation, route or grant change, logout, lost authorization and inactive scene. Preserve existing read and edit rules.
- R2 · Keep the 256 KiB input, 4096 tag, depth 64 and 2048 run bounds. Bound output as well. Parse the sanitized document with a bounded native projection. Separate headings, ordered and nested lists, quotations, code and table rows and cells. Accept only short inert image descriptions. Never retain source URLs, attributes, signatures or HTML. Reject unsupported input or return to plain text.
- R3 · Render only native text. No browser, HTML importer, Markdown, scripts, CSS, interactive URLs, CID retrieval, tracking images, storage or additional permissions. Attachments stay separate.
- R4 · Cover malicious and malformed synthetic input, cancellation and identity changes, explicit switching and both phone and tablet layout. Verify unsigned profile isolation. No live mailbox, remote service or release.

The projection owner covers the parser and new projection tests. The integration lead owns lifecycle, UI, fixtures and release evidence. Independent reviewers check the integrated tree.
