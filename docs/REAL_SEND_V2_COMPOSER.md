# Native real-v2 composer (dormant source and synthetic verification)

No existing product, release or TestFlight build configuration enables real
sending. The explicit `Config/InternalFeatureRealV2UITest.xcconfig` is only
for the in-process synthetic iOS fixture; the session refuses external real-v2
network requests when built with that fixture profile. `FLAREMAIL_REAL_V2` is
incompatible with the old outbound and simulation flags. Do not infer provider
readiness from a version string or enable the flag for distribution here.

## Native workflow

1. New, verified reply or forward adopts the exact committed saved draft.
   Interim Send is limited to a genuine new manual draft created in this
   active window, or a strictly verified single reply with canonical non-null
   parent and References from the source candidate in the same adopted
   window. The server preflight must echo that exact thread (manual: both
   null). Forward (often unthreaded), Reply all, null-thread replies and all
   reopened existing drafts remain editable but **cannot Send** until durable
   server lineage exists; null RFC thread never proves manual origin. Explicit
   receipt lookup remains available. The current
   editor ID, grant, model generation, password session epoch and strict
   saved selection are pinned. A fresh directory/selection validates Owner,
   sender, revision, visible recipients, body and ordered file pins. Only
   exact positive v2 capability reveals Send; unsupported/old servers do not
   offer any legacy send action.
2. Save local changes explicitly through the existing PATCH workflow before
   sending. A new empty draft is allowed, but an empty To, subject or body,
   unsupported attachments or a conflicting operation prevents send review.
   The compact composer keeps From, To, Cc and message visible; Bcc/Reply-To
   remain deliberate controls. The final review shows the actual recipient
   lists and counts, subject, text including any server-added signature, and
   saved attachment names and sizes.
3. The draft only discloses Bcc presence. If true, explicitly re-enter the
   exact canonical names and addresses in order. The server verifies exact
   equality during **read-only** preflight; mismatch never returns the hidden
   addresses. The user may correct the entry or explicitly edit/clear and
   save the draft. Bcc is never guessed, persisted, or reconstructed in a
   reopened composer.
4. “Send message” is a distinct explicit confirmation of the frozen review.
   Fresh selection/Owner/epoch and conflicting mutation checks precede the
   one durable reservation; the live handoff is consumed once. The current
   editor is locked, and the exact-draft pending/completed receipt excludes
   conflicting edits, filing or attachment mutations in other windows.
   Unrelated drafts remain editable. No reissue, legacy fallback, automatic
   retry, or provider credential is present in the client.
5. A provider accepted response means **submitted**, not delivered. Unknown
   effects keep the original receipt pin and offer GET-only recovery. Closing
   discards volatile text and Bcc; explicit “Check pending send receipt” in
   Drafts authenticates the current Owner and looks up the original operation
   even if capability has since been disabled. A rejected/stopped/ambiguous
   operation never authorizes another send against that draft ID.

## Source boundaries and acceptance

The backend wire remains that reviewed by [transport](REAL_SEND_V2_TRANSPORT.md)
and [Core](REAL_SEND_V2_CORE.md), including strict nonretryable receipts. The
provider is never activated by the synthetic fixture. The owner-grant/window
and one-shot coordinator tests use injected local responses. Actual iPhone and
iPad acceptance must exercise the real SwiftUI editor and synthetic response
paths; no actual PRE, physical device, provider, compliance or distribution is
implied. Source or tests must not claim complete mail delivery acceptance.
