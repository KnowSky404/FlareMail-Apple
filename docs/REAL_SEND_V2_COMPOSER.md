# Native real-v2 composer (dormant source and synthetic verification)

No existing product, release or TestFlight build configuration enables real
sending. The explicit `Config/InternalFeatureRealV2UITest.xcconfig` is only
for the in-process synthetic iOS fixture; the session refuses external real-v2
network requests when built with that fixture profile. `FLAREMAIL_REAL_V2` is
incompatible with the old outbound and simulation flags. Do not infer provider
readiness from a version string or enable the flag for distribution here.

## Native workflow

1. New, verified reply or forward adopts the exact committed saved draft.
   An ordinary reopened managed Drafts row can also request send review.
   Both require the actual authenticated Owner, password-session epoch,
   current editor ID, revision, sender, visible recipients, body and ordered
   file pins, exact v2 capability, and a fresh typed server
   [draft lineage](DRAFT_LINEAGE_V2_CORE.md) classification. Only schema 56
   server-owned manual, single reply or forward classifications can offer
   Send. Unknown, Reply all, missing/old or conflicting classification
   remains editable but unsendable; there is no local or legacy fallback.
   A still-active just-created draft additionally checks its observed local
   creation mode; canonical source reply must retain its exact reviewed
   thread. Manual and forward are unthreaded; a server-owned reply may be
   canonical threaded or legitimately unthreaded. Null RFC thread is never
   a classification. Both preflight and final reservation require a fresh
   directory/selection and a fresh matching classifier, with no active
   attachment sheet, original-file copy or other conflicting operation.
   Explicit original send-receipt recovery remains available independently
   of capability and classification; old unknown draft provenance cannot
   grant new send authority.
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
   Fresh selection/Owner/epoch, same server lineage and conflicting mutation
   checks precede the one durable reservation; the live handoff is consumed once. The current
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
