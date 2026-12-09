# FlareMail-Apple Design

Status: initial design baseline; not a shipped UI.

## Principles

Use [Apple Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/) for native appearance and platform behavior. Reference Gmail and Apple Mail for interaction patterns only; preserve FlareMail identity without copying proprietary layouts/assets. Design for an everyday mail workspace rather than a marketing page or a web wrapper.

- iPhone: one primary navigation stack, full-screen reader, search and prominent compose action. Keep the current domain/address scope visible and easy to change. Use native swipe actions, context menus, multi-select and pull-to-refresh.
- iPad: adapt to window width with NavigationSplitView, not a fixed desktop layout. Preserve navigation, selection and draft state on resizing.
- macOS: future native windows, keyboard shortcuts and menu commands; do not claim support before build/QA.
- Reader: maximize content area; compact sender/envelope identity, expandable headers, attachment previews, reply/reply-all/forward and optional AI summary/translation. Safe HTML is an isolated content view, not the app shell.
- Composer: explicit From, recipients, subject and body; accessible attachment selection and visible autosave/sending/error states. Preserve drafts and do not silently switch From or resend.

## Visual system

Use semantic system colors and typography, SF Symbols where appropriate, and an independently licensed or owner-approved FlareMail brand asset. Support light/dark/system, Simplified Chinese and English via String Catalogs. Do not hardcode appearance or copy the Web dashboard layout. Use system-native controls and accessibility labels for icon-only actions; provide explicit confirmation for irreversible deletion and remote domain changes.

Support Dynamic Type (including accessibility sizes), VoiceOver, Reduce Motion, keyboard navigation on iPad, safe areas, rotation, split-screen and long localized text. Use meaningful reading order, sufficient contrast and native touch target sizing. Avoid clipping content or relying on color alone.

## States and acceptance

Every network-backed screen handles loading, cached/stale data, empty, offline, authentication expiry, forbidden, partial failure and retry states. Keep previous scope data distinct from new scope data. Optimistic updates reconcile against the server; uncertain writes are not blindly replayed.

Test list scrolling, swipe actions, opening/closing reader, changing scope, compose/attachment flows, authentication expiry and returning from system sheets. Use synthetic email screenshots only. Verify representative iPhone/iPad sizes, themes, locales, Dynamic Type and VoiceOver; document real-device vs simulator evidence. No production mail in screenshots.
