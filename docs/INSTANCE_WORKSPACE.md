# Native instance workspace and compact mailbox

C3 / R3: identity and credential boundaries, user-facing workspace changes, internal release candidate.
Baseline `0bedebe19f278a21ede3f8b95756eb506574fd2823ad58237b2b19fa66b552e0` (Build 5 source).
One active authenticated transport per window, and only explicit user selection/connect may create one.

| ID | Acceptance |
| --- | --- |
| I1 | First launch opens setup; a successful ordinary-password login remembers the canonical HTTPS origin, immutable username, UUID and display name. Existing versions have no persisted login record; no fabricated migration, no implicit network. |
| I2 | Multiple saved cards survive relaunch; a normalized origin plus exact username cannot create a duplicate. Selecting a card pre-fills its reviewed server and username; no request before Connect. Server/username changes start a new identity. |
| I3 | Optional password saving is explicit and per-card, via device-only non-synchronizing Keychain. Keychain lookup is bound to UUID + canonical origin + username. Never save cookies, session state, write grants, message content or passwords in preferences. Forget or remove affects only that card. |
| I4 | Return to Connections retires the previous transport and retains card metadata. Confirmed local removal deletes its password, not remote mail. No read, route, search or credentials can cross instances; pending login and old responses cannot populate a new session. |
| I5 | Mail uses an inline active folder title and compact origin/filter row; search is contextual and collapsible. Exact origin remains visible/accessible. All existing folder/filter/category/search, reader and action semantics survive; iPad split, Dynamic Type and accessible controls remain native. |
| I6 | AppIcon default is light, system-selected dark variant preserves approved orange mark; native app appearance follows system unless the existing local preference overrides. English and Simplified Chinese follow native per-app/system preferred language. No global AppleLanguages mutation. |
| I7 | Offline fixture, read-only, genuine Internal Feature and existing outbound profile walls remain unchanged. No backend deployment or real email submission, no widening of schema 43 capabilities. Release uses the no-send Internal Feature profile. |

## Design

The login shell becomes a connection library rather than a credential form on every launch. The empty state offers inline HTTPS setup to preserve the direct first-run experience. Saved cards show exact server and username, an editable label and an independent management menu. Saving a profile is not an active session. A stored password can only be used by explicitly opening that exact card and tapping Connect. No unread count, remote icon or background login is fetched for a card. The current profile is FlareMail-specific: a future provider can supply a separate instance kind and transport without inheriting its saved credentials or session. This iteration does not implement another provider.

Instance metadata is app-local. Passwords are in Keychain, never UserDefaults. Profiles hold a stable UUID, immutable canonical HTTPS origin and exact username, optional local nickname. Keychain item identity includes both UUID and immutable connection identity; device-only accessibility prevents password migration. Metadata is not encrypted authentication material; no iCloud sync is implemented. If the directory is malformed, retain it unchanged and surface an error instead of replacing it. No silent credential fallback. Signout retires all volatile readers, capability grants and routes; existing remote uncertain-logout feedback remains. Remove is local-only and confirmed. Saved passwords may be forgotten independently. Existing pending-operation ledgers remain keyed to the actual server and verified Owner; they are not erased by forgetting credentials or removing a card, because doing so could permit accidental replay. The separate outbound profile retains its conservative per-origin pending interlock without storing message content.

Mailbox presentation removes redundant heading and always-open search; filters and categories use native compact menus; active scope remains visible. Search expands into the existing reviewed submit path, including advanced fields; hiding an active query never clears it. Use 44pt targets, reflow at accessibility sizes, retain native toolbar and iPad split.

System color mode remains the default with explicit app overrides. App icon follows OS appearance independently of in-app theme override. Labels use existing String Catalog infrastructure; system/per-app preferred language is the platform source of truth. The app links to native Settings for explicit language selection; new text is localized in zh-Hans.
