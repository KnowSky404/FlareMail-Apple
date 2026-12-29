# FlareMail-Apple

English | [简体中文](README.zh-CN.md)

An open-source native email client for Apple platforms, built with Swift and SwiftUI. Designed for [FlareMail](https://github.com/KnowSky404/FlareMail), a personal self-hosted email workspace powered by Cloudflare Workers.

## Status

The [release checks](docs/RELEASE.md#r4--release-fixture-isolation-revision-2) keep the offline sample mailbox in the ordinary app. Online Release builds use the HTTPS server you enter. Synthetic login screens are for dedicated Debug simulator runs only.

A dedicated [Debug Simulator workspace](docs/DRAFT_SIMULATION.md) brings new drafts, reply-all, forwarding, sample attachments and final review together against a local schema 51 fixture. Only the fake gateway can acknowledge a simulation. No email is delivered.

The [privacy manifest guide](docs/FILE_PRIVACY.md) maps each build to its file access. InternalFeature and InternalOutbound share file checks. Only InternalOutbound includes sending.

The first native milestone is an offline, read-only demo for iPhone on iOS 18 or later. It uses Swift 6, SwiftUI and a local Swift package with no external dependencies.

Long-press a sample row to star or unstar it for the current session. No account or mail service is altered.

- Switch between the sample Inbox, Archive and Sent. Search by sender in incoming mail or recipient in Sent, or by subject and preview. The selected sample domain or address stays visible above the list until you choose all identities.
- The opt-in self-hosted reader can list Sent messages needing delivery attention. It does not resend messages or open live Sent bodies.
- The inbox opens synthetic messages in a native reader. Both screens identify the demo, and message bodies render as plain text.
- The interface supports English and Simplified Chinese. Sample messages are in English.
- Live instance setup, authentication, syncing, server-side search, compose and reply, mailbox changes, HTML, and attachments are deferred. The demo makes no network requests and stores no credentials or user mail.
- Dedicated iPad support, macOS, other mail providers, notifications, and distribution are future work.

## Goals

- Replace the mobile browser workflow with a fast, accessible native mail experience.
- Match FlareMail's web mail workflows and retain its multi-domain, multi-address, AI and delivery management capabilities.
- Connect to a user-configured self-hosted instance without exposing provider secrets.
- Support additional mail providers through independent adapters in later releases.

| Platform / provider | Roadmap |
| --- | --- |
| iOS / FlareMail | Initial development target |
| iPadOS | Adaptive layout target; dedicated validation planned |
| macOS | Future |
| Gmail / Outlook | Future; independent provider integrations |

The online connection library stores multiple reviewed HTTPS instances on this device after successful sign-in. Cards distinguish server and username; each opens credential review without automatic network requests. Password saving is optional and isolated in device-only Keychain items. Sign-out preserves the saved card but retires the session. Removing a card only removes local connection information and its password, never server mail. The Mail surface has an inline folder title and intrinsic-height account/filter controls, leaving the remaining viewport for messages. Accessibility-sized controls and the quick or advanced search editor scroll with the list; tap Search to reveal the editor. Appearance and language follow the system by default, and the Home Screen icon has light and dark variants. See [instance workspace contract](docs/INSTANCE_WORKSPACE.md).

The opt-in authenticated self-hosted profile separates Mail, Drafts and Settings into native tabs. The existing session write opt-in, draft editor and confirmed outbound profile remain capability-gated; the ordinary Release remains offline. See [native UI/UX redesign plan](docs/UI_UX_REDESIGN.md).

The staged self-hosted Mail workspace presents a continuous native list with sender/recipient, subject, available preview, date and read/star state from the existing authorized summaries. Sent remains subject to the existing read capability. An openable row pushes a dedicated scoped native reader on iPhone and narrow iPad windows. Regular iPad Mail keeps the list beside its contextual reader; the global navigation remains native tabs. The local appearance setting follows the system by default or explicitly selects Light or Dark, independent of the mail account. Setup and Settings distinguish the reviewed server address from an authenticated session; Drafts describes only the capabilities of the active profile.

The authenticated Mail workspace opens Inbox, Archive and Sent from its leading toolbar drawer on iPhone and iPad. Dismissing it or selecting the current folder preserves the existing scope; Drafts remains a separate workspace. In the internal feature profile, View server drafts explicitly loads active drafts, with paging and a read-only plain-text view. Use Search and filter to combine From, To, Cc, subject, label, attachment presence, UTC update date and Starred drafts only. Refresh and Back keep the submitted criteria. Clear search restores the active list. Opening the tab alone makes no draft request. Existing-draft editing, attachments and sending from this view remain unavailable. See [Web parity phases](docs/WEB_PARITY_PHASES.md). In the internal feature profile, View Trash opens a separate read-only list of deleted subjects, original folders and deletion dates. It supports refresh and paging without changing the Mail selection. Filter loaded items by subject, original folder and unread or starred state. Load more includes earlier matches. Show details reveals only the recorded kind, dates and available flags. These summaries cannot open or change mail. Choose Restorable items separately on a server supporting restore v1. Enable mailbox edits for this session, review one item and confirm its destination. If interrupted, check the original receipt. An unresolved operation blocks further restores for that account. Refresh the destination to see current mail. All starred and Labels in the same drawer show read-only subject, folder and date across Inbox, Archive, Sent and Drafts. Choose a label to load its messages. In a label or All starred, use Search and filter to submit a query or show unread mail. A label also supports a starred subset. Refresh keeps the applied search, and Clear search stays in that collection. In either list, use Read plain text on eligible inbound mail or an active draft. Going back keeps the loaded pages. This summary view keeps Sent and other unsupported rows closed. On a compatible server choose Full messages from unfiltered Archive, All starred or a selected label. Filter the eligible list by domain or address and tap a message for its visible headers and complete plain text (up to 1 MiB). This preserves read status. The server checks membership again. If verification expires or complete text is unavailable, refresh and select again. Paging and refreshing these lists preserve the underlying Mail selection. Mail by identity shows server totals for a selected domain or address. Tap Inbox, Unread, Archive, Sent or Drafts for paged, read-only summaries. Use Read plain text on verified incoming mail and active drafts. Back retains the identity, category and loaded pages. Sent remains summary-only. Inbox and Unread can filter by the six server categories. A category change starts at the first page and keeps the selected identity. If a page contains mail without a verifiable address link, including some catch-all mail, the page stays unavailable. The main Mail scope, sender and global Inbox badge remain unchanged. An eligible unread message behind a drawer sheet starts a fresh two-second read delay after dismissal. The drawer also offers shortcuts to the existing Drafts and Settings tabs, not additional server folders. When a server supports Owner-wide mailbox metrics, Inbox shows its authoritative unread total independent of the current list and search; missing or unavailable counts are hidden. Use raw search, one From, To or Subject field, or Advanced search to combine From, To, Cc, Subject, label name, attachment presence and UTC dates. The start day is included and the end day excluded. Editing filters leaves the applied search in place until Search. Clear search resets both forms in the current mailbox. Accepted inbound details display bounded To/Cc recipient metadata separately from Delivered to, without exposing BCC or changing reply authority. With explicit session mailbox edits enabled, Archive offers Move to Inbox. The internal feature profile also lets you mark one archived message read or unread and add or remove a star. Flag changes require a matching receipt and refreshed row. An uncertain change is never retried automatically. In the same profile, choose Change labels on one inbound Inbox or Archive message to review the server, sender, subject and existing Owner labels. Confirm Add label or Remove label to change only that message’s membership. A matching label set and refreshed row are required for confirmation.

In the internal feature profile, open Settings → Mail protection to inspect blocked addresses or page through quarantined mail. Refresh returns to the latest page. Sender headers can be forged. Both lists stay read-only even with mailbox changes enabled.

In the internal feature profile, regular mailbox rows show the first user label and the number of additional labels. Expand Message labels in an inbound reader to browse a label without enabling edits. Close the collection to return to the same message. If a label changed, refresh the directory and choose it again.

In the internal feature profile, enable mailbox changes for this session and open Mail → Labels → New label. Review the service address and normalized name before creating it. If confirmation fails, refresh the catalog. The app blocks a name with an uncertain result for the remaining session.

In the internal profile, enable changes for the session and choose Drafts → New plain-text draft. Select a sender, review the recipients and text, then confirm creation without sending. A compatible schema 49 server accepts empty fields and preserves whitespace. If the result is unknown, check the receipt. Closing discards local text. A pending record blocks another creation even after restart. See [draft creation](docs/DRAFT_CREATE.md).

With draft composition v1, open Mail → Mail by identity and choose a managed address and an unfiltered folder. For an existing plain-text draft, enable editing for this session, choose Edit draft, review your changes and confirm. From and Reply-To use current eligible addresses. Only explicit replacement or clearing changes a recipient group. This editor never prefills Bcc. Reply-To is saved metadata and the existing Web send path does not transmit it. After an interruption use Check draft change receipt in the identity list. An unresolved change keeps saving locked, even after the 24-hour lookup window.

For an eligible original, choose Prepare response. Confirm the source and choose whether to quote the plain text. Forwards start without recipients and may reference up to three selected text files by metadata. With mailbox changes enabled, an active Inbox or Sent preview can be saved as a new unsent draft on a compatible schema 49 or 50 server. Check the sender, recipients, thread and quote, then choose Save preview as draft and confirm. Edited local text and file references cannot be saved through this path. For an uncertain result, check the creation receipt here or under Drafts → New plain-text draft. Both paths share a lock until a valid receipt is found. Backgrounding discards this sheet’s unsaved work. On a server supporting the optional single-reply capability, an active managed Inbox source and session edit consent reveal Reply alongside Reply all and Forward. Reply uses the server-verified single recipient, with no copies or source attachments, and requires the same explicit preview and save. Unsupported or changed sources do not offer this mode. This creates an unsent draft only; it does not enable sending. See [single reply](docs/DRAFT_CREATE.md#single-recipient-reply--b9-1). An ordinary active Inbox reader can also open this Reply-only preparation when its strict list/detail and managed receiving/sending identity agree. For historical originals, an optional D1-only capability and explicitly requested source verification must both succeed; the client never derives a recipient from displayed From or writes automatically. If it cannot verify, the user may start a new empty message. Server, message and threading identifiers are in disclosures. See [ordinary and historical Reply](docs/DRAFT_CREATE.md#ordinary-inbox-reader-and-historical-reply--b9-2). With session edit consent, New message is available directly in Mail. After explicit creation of a new draft or verified text-only response, a matching same-window receipt and strict fresh selection continue directly in the common editable draft composer. Subject/body and visible recipient roles can be changed, Bcc is replace/clear only, and a further explicit review saves the chosen changes. A successful patch and matching fresh readback keep the same editor and permit another explicit save. If the new draft cannot be verified, keep the receipt and open Drafts manually. Nothing sends automatically or through this editor. See [unified draft editing](docs/DRAFT_CREATE.md#unified-editable-draft-after-creation--b9-3).

On schema 50, enable session edits and choose Mail by identity → managed address → Drafts → Draft attachments. Review one file from Files, a rename or a removal before confirming. After an interruption, use Check attachment receipt. A missing or expired receipt keeps changes locked. See [draft attachments](docs/DRAFT_ATTACHMENTS.md). On compatible backends, explicitly choose **Preview or download** for a current attachment. An inert preview (when supported) or Save to Files follows complete verified bytes; see [draft file transfer](docs/DRAFT_FILE_TRANSFER.md). In an adopted New, Reply or Forward editor, save local text changes before opening the same attachment sheet. One explicitly reviewed file change can update the same saved draft only after exact committed receipt and live readback; unknown outcomes use receipt lookup only. See [adopted draft attachments](docs/ADOPTED_DRAFT_ATTACHMENTS.md).

On a server supporting [single-file export v4](docs/BINARY_EXPORT.md), select an eligible PDF, PNG, JPEG, GIF or WebP in an unsearched Inbox or Sent message. Review the name, type, size and SHA-256 before downloading. After verification, choose Save to Files and a destination. A matching digest cannot establish that a file is harmless. Closing the app cannot recall a copy you saved.

On a server supporting typed organization v1, Mail → Organize mail lets you rename a label or remove it from all linked mail without deleting any messages. For message changes choose one managed address and folder, select 1–8 items, review the current selection, then confirm one shared change to labels, stars, read status or Inbox archiving. Editing starts off. If the outcome is unclear, use Check receipt only. Confirmation lasts 24 hours from issuance. An unresolved operation keeps this organizer locked, including after expiry.

With schema 52, choose a single address and open Inbox, Archive, Sent, Drafts, Starred or a label. Select individual messages and choose Review move to Trash. Confirm the list, then use Trash to restore items individually if needed. In Inbox you can also filter by category, set a manual category or return to automatic classification. Finish any pending edits or receipt checks first. Unsupported servers cannot apply these changes.

In the internal self-hosted Inbox and Archive, group loaded conversations when linked messages are available. Counts include only visible loaded mail. Expand a group to open individual messages. Searches stay ungrouped.

In View server drafts, selecting a search result shows a summary. Choose Verify and read text to check up to 120 active matches on a compatible service. Search results never open the editor, recipients or attachments. If the check fails, refresh or refine the search. Clear the search to open a full draft.

With no search terms, opening an active draft shows its saved To and Cc addresses when the structured groups agree. Show Bcc reveals blind copies for this opening only. Missing or conflicting recipient data leaves the plain text readable. This view cannot save or send the draft. On compatible servers, open an unfiltered draft and choose Check for draft updates. If a newer version is available, switch between the two readings without saving. Closing the reader clears both.

In Mail by identity, choose a saved domain or address and open a folder. When the server identifies the Owner, Search and filter combines sender, recipient, Cc, subject, label, attachment and UTC date criteria. Search results show summaries and user labels. For eligible Inbox, Unread, Sent and Drafts results, choose Verify and read text to check up to 120 active matches within the saved identity. An unavailable check leaves the summary. Archive searches remain summary-only. Refresh keeps the search. Clear search keeps the identity, folder, unread selection and category.

When the server identifies the Owner, tap the Starred count in Mail by identity to browse and search summaries across Inbox, Archive, Sent and Drafts. Each row shows its original folder. Clearing search keeps the selected address or domain. An unverifiable address can make the page unavailable.

In Mail by identity, choose Labels to browse the Owner’s label catalog. Selecting a label shows only matching summaries for that domain or address. Combine Unread or Starred with search. Clear search keeps the label and filter. If a label changes, return to Labels and refresh.

For a supported unfiltered plain-text draft, choose Edit locally to try changes to the subject and body. Preview changes keeps the original headers and hides Bcc again. Close confirms discard when needed. Changes stay in memory unless you explicitly save. With session mailbox changes enabled, review a supported text update, then separately confirm it. A compatible server with schema 45 must verify the active version. Changed bodies must fit inline storage. If the result is uncertain, check the original receipt within 24 hours before signing out. Never resubmit to check. Saving does not send mail. Drafts with files, HTML, a Reply-To address or unsupported headers remain read-only.

In Preview changes, choose Check for conflicts to compare the subject and body with the current server draft without losing your edits. If the draft matches, the app checks the selected sender against saved addresses. This check reads only and cannot guarantee a later save.

In the internal feature profile, the Owner can open Settings → AI overview to inspect saved AI and automatic classification switches, provider counts, routing strategy and the largest configured input limit. Refresh reads the workspace configuration without sending messages to an AI provider, testing connectivity or changing settings.

In the internal feature profile, open Settings → MCP access and activity as the Owner. Review configured read scopes, counts for up to 100 returned grants and activity outcomes for up to 20 calls per page. Older activity replaces the page. Refresh returns to the latest page. The view hides client names, tools and request IDs. It cannot connect a client or change access.

In the internal feature profile, open Settings → Routing status to search saved domains or email addresses and filter their states. Current addresses exclude deleted entries. Refresh reads the saved directory only. Catch-all targets and sending switches do not prove delivery or permission to send. For supported active addresses, tap Saved sender details to check the saved display name, default flag and update time. This rereads the same directory. Reveal a signature separately as plain text. This view cannot edit settings or select a sender.

In the internal feature profile, open Settings → Delivery statistics for a snapshot of active Sent mail across all identities. Refresh statistics updates the counts without changing your mailbox view. Queued includes submitting. Failed includes suppressed. Stale submissions are already in the queue group. Unavailable counts are never shown as zero.

In the internal feature profile, open Delivery issues from the drawer to browse pending issues or their history. Filter by type, refresh or load more. The pending total counts issues across all types, including multiple issues for the same message. Viewing the list leaves issues unchanged. With mailbox changes enabled for this session, confirm a single pending issue to acknowledge it, or reopen an acknowledged issue. The app checks the first page of the destination list and reports when the result cannot be verified. It never retries delivery.

In the internal Inbox, choose a category and combine it with Unread, Starred or search. All categories clears just the category. Leaving Inbox clears the category and keeps compatible filters. The server assigns categories. A Security category does not authenticate the sender. An explicit is:trash search can include deleted summaries.

In the internal feature profile, open the Sent filter to select a recorded delivery status. Search stays applied across pages. Needs attention lists open delivery issues separately. Choose All messages to clear the filter. Refresh the list if a status changes while opening a message.

In the internal feature profile, open an Inbox search result to review its summary. Choose Verify and read text to check a managed inbound message against up to 120 active matches. Inbox rows show the sender and unread state. Sent rows show the recipient. For workspace Inbox messages, verification also checks the saved recipient address. This works in Inbox search and Mail by identity on compatible servers. Reading here leaves unread status unchanged. A missing server capability or a changed result leaves the summary available. Refine or repeat the search before trying again. Open the ordinary Inbox outside search for the full reader.

In the internal feature profile, select a message in Sent to view its recipients, recorded delivery status and submission attempts. Choose Show Bcc to reveal blind copies for this view. Submission alone does not confirm delivery. On compatible servers, choose Show plain text to read that active Sent message. For a Sent search result, choose Verify and read text. Recipients and status come from the selected search snapshot. Only an exact match in the first 120 active hits can open. If the server lacks search proofs or the result changed, the summary remains available. Refine the search or run it again. Older search results, state operators such as is:trash and ambiguous results stay summary-only. Outside search, choose Show delivery timeline separately to review reported events. A single entry can come from a receipt, so its time is hidden. After opening plain text, choose Review attachments to inspect available file names, types, sizes and server-reported SHA-256 values. For a non-inline UTF-8 .txt attachment up to 256 KiB, choose Check text attachment, then Download and read text. A compatible server must confirm the file version. The app checks the complete SHA-256 before showing plain text in memory. Hiding the details clears it. Other files and older servers remain metadata only. No files are saved or shared.

In the internal Inbox and Archive reader, expand Technical details for the message date, original size, Reply-To, message and parent IDs, and reported SPF, DKIM and DMARC results when available. Headers can be forged. FlareMail does not verify these claims or use the displayed fields to address replies. Expansion makes no request.

In the internal build, open Settings → Mail layout to hide message previews from the main Mail list and its accessibility summaries. On iPad you can also change the list width or open messages full width. Narrow windows and accessibility text sizes use a single pane. These choices reset when you sign out.

In Settings → Swipe actions, choose independently what moving a mail row right or left reveals (default: right Mark as read; left Archive). A swipe reveals a button only, then tap and confirm a mailbox change. Already-read mail never toggles back to unread; choose Mark as unread explicitly. Choices persist on this device across connections and never turn on session editing. Reply all and Forward open draft preparation only from an eligible, verified Mail by identity source on supported servers; the ordinary Inbox does not yet support those shortcuts. The existing message-action and preparation buttons remain available without gestures.

The internal feature reader starts with plain text. For eligible Inbox and Archive messages, choose Show formatted text to request the server’s safe HTML. The app lays out headings, lists, quotations, code and table rows locally. Short image descriptions may appear in brackets. No images, links, web styles or scripts run. Returning from the background starts in plain text again. Unsupported or oversized messages keep the original text. Opening a message shows attachment metadata only.

For a managed, unsearched Inbox or Archive message, **Check embedded images** requests a separate, verified document without downloading images. Choose one numbered PNG or JPEG to load it in memory. Return to plain text before choosing another. Remote resources remain blocked. This requires the optional authenticated inline v1 service on schema 52. Missing support, an expired selection or failed verification leaves plain text available. No server deployment is implied.

In the internal feature build, open an unsearched Inbox message and choose Check text attachment for an eligible .txt file (up to 256 KiB). A compatible v3 server must confirm the current message, recipient and file. Review the reported size and SHA-256, then choose Download and read text. Only verified UTF-8 is shown in memory. Hide the text or leave the reader to clear it. Older servers retain the summary. This requires a separate server rollout.

The separate internal outbound profile supports up to 50 unique bare email addresses across To, Cc and Bcc for a new plain-text message. Separate them with commas or semicolons and review each group before explicit confirmation. Inbox Reply stays locked to a single verified recipient. An incomplete acceptance receipt blocks automatic resend.

[Native mail workflow acceptance and release scope](docs/MAIL_WORKFLOW_ACCEPTANCE.md).

The self-hosted internal feature profile can mark an exact unread Inbox row read after two seconds of viewing its verified detail, only while session mailbox changes are explicitly enabled. Turn automatic read off under Settings; an uncertain request requires a manual mailbox refresh and is never automatically retried.

## Development

Open `FlareMail.xcodeproj` in Xcode, select the shared **FlareMail** scheme and an iPhone simulator running iOS 18 or later, then run.

Run the offline Swift Testing suite with a Swift 6 toolchain:

```sh
swift test --package-path FlareMail/Core
```

Choose **Mailbox → Try read-only demo** to open the bundled sample Inbox and Sent messages through the same read-only contract, without an account or network.

The local Swift suite covers message data, mailbox state and [offline session checks and synthetic inbound and sent responses](docs/READ_ONLY_CONTRACT.md). Xcode 27.2 built both unsigned simulator configurations, and the offline inbox launched on an iPhone Air simulator running iOS 27.2. Automated UI and physical-device checks remain pending.

See [Development](docs/DEVELOPMENT.md), [Architecture](docs/ARCHITECTURE.md), [Roadmap](docs/ROADMAP.md), [Design](DESIGN.md), [native UI/UX redesign plan (in progress)](docs/UI_UX_REDESIGN.md) and [Contribution guidelines](CONTRIBUTING.md). Native builds require macOS and Xcode; Linux development alone cannot validate Apple SDK code.

## Security

Report vulnerabilities privately according to [SECURITY.md](SECURITY.md). Never attach real email content, credentials or production identifiers to public issues.

## License

[Apache License 2.0](LICENSE). The independent FlareMail server retains its own license; no server implementation code is bundled here.

Maintained by [KnowSky404](https://github.com/KnowSky404).

Real-v2 native sending is dormant source under an exclusive flag; the common saved-draft editor supports explicit reviewed submission and original-receipt lookup only in the isolated synthetic test profile. See [real-v2 composer](docs/REAL_SEND_V2_COMPOSER.md). No production provider, deployed PRE or TestFlight delivery is asserted.
