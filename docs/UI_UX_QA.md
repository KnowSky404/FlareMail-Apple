# Quiet Precision — integrated native QA evidence

Date: 2026-12-23. The application source at
`fc3af95b1a472d541baa8135dd388f71448b81c0ed342ea733ea795698229d16`
(merged PR #26) is the baseline for the repeatable round-trip test below.
This QA batch adds test and evidence documentation only; it does not alter
the application, network, permission, signing or distribution profiles.
Earlier observations are attributed to their tested candidates rather than
retroactively counted as exact tests on this baseline. This is local engineering
evidence, not owner acceptance, a completed accessibility audit, or a release.

## What changed, and what was actually exercised

| Slice | Merged PR | Local evidence and boundary |
| --- | --- | --- |
| Design and source reconciliation | [#14](https://github.com/KnowSky404/FlareMail-Apple/pull/14), [#15](https://github.com/KnowSky404/FlareMail-Apple/pull/15) | Quiet Precision specification and privacy-sanitized tracked-source baseline corresponding to the previously accepted internal build. No new distribution. |
| Semantic palette | [#16](https://github.com/KnowSky404/FlareMail-Apple/pull/16) | Shared canvas/surface/text/action/status tokens; native light/dark rendered synthetic screens, local token checks. |
| Native adaptive workspace | [#17](https://github.com/KnowSky404/FlareMail-Apple/pull/17) | Actual native iPhone bottom tabs and iPad top navigation on supported simulator runtime, family 1/2 and iPad orientation declarations; scoped session retirement and mutually exclusive editor routes preserved. |
| Mail hierarchy | [#18](https://github.com/KnowSky404/FlareMail-Apple/pull/18) | 500 synthetic summaries, readable dates and omitted invalid/unsupported dates, loading and selected states, scroll anchor, Dynamic Type and delayed scope cases. |
| Dedicated reader and contextual iPad split | [#19](https://github.com/KnowSky404/FlareMail-Apple/pull/19), [#20](https://github.com/KnowSky404/FlareMail-Apple/pull/20) | Same scoped origin/body/row, native push/back on compact, contextual list/reader on wide iPad, no permanent global sidebar; mini crosses the actual 760-point threshold in portrait/landscape with Request 1 preserved and Request 2 only on explicit reopen. |
| Appearance | [#21](https://github.com/KnowSky404/FlareMail-Apple/pull/21) | System/Light/Dark local preference, actual simulator relaunch/login and resolved color-scheme checks; no new sync. Strict per-profile privacy manifest checks, not blanket compliance certification. |
| Setup/Settings/Drafts landing | [#22](https://github.com/KnowSky404/FlareMail-Apple/pull/22) | Reviewed origin, honest connection/expiry status, existing capability-specific write opt-in and landing state; delayed synthetic 401 and repeated logout tests. |
| Draft editor | [#23](https://github.com/KnowSky404/FlareMail-Apple/pull/23) | Synthetic English and Simplified Chinese edit/confirmation, 2 KiB raw body limit, larger page presentation, native keyboard Done and existing conflict/retirement recovery. Contrast checked from enabled prominent native action renders (light 6.386:1, dark 8.347:1). This is not a full material/contrast audit. |
| Outbound review/status | [#24](https://github.com/KnowSky404/FlareMail-Apple/pull/24) | Actual unsigned outbound-profile compiler/artifact checks, existing frozen-plan/ledger/transport tests, synthetic non-network storage probe; no actual outbound editor visual runtime or real send. |
| Localized actions and accessibility | [#25](https://github.com/KnowSky404/FlareMail-Apple/pull/25), [#26](https://github.com/KnowSky404/FlareMail-Apple/pull/26) | Synthetic English and Simplified Chinese triage and practice prompts, maximum-size single-column reader, retired draft warning and explicit local-only copy prioritized. No changes to action authority or text expiry. |

## Integrated baseline and targeted remediation

At merged `1421acf955a6cb645e8520072a5e770ad8d3a1e0e1846175eedb9c48d0910d63`
(PR #24) the standard configuration passed 8/8 iPhone and 4/4 iPad
synthetic UI tests (both appearances across the two devices). This baseline
covered 500-row hierarchy/reader/scope, address switch, theme persistence,
native tabs, reviewed-origin Setup, repeated logout and delayed read expiry.
Maximum accessibility XXXL with Increase Contrast exposed actual dense split
presentation on iPad, draft recovery below retained text and test failures
while trying to locate lazy form controls without real scrolling: iPhone 0/3,
iPad 2/3. These failures are not hidden.

PR #25 subsequently passed four synthetic locale tests, including real
Chinese confirmation/action labels in the offline triage fixture and the
DEBUG-only practice prompt. The ordinary release does not gain these fixture
paths.

PR #26 changed the maximum-size iPad layout strategy and draft recovery
priority, retained exact guards, and made UI tests exercise real scrolling
before asserting target hittability. The earlier candidate with the final app
source passed five of six maximum-size cases (both 500-row reader/list
tests, iPad Setup, and both synthetic 401 draft recovery paths). The sixth
reached Setup controls but failed the strict screenshot-origin visibility guard;
the test was corrected to return to the synthetic origin, not remove the guard.

At reviewed PR #26 head
`974434203fbd1caff25ca9604e39332ef034413371ec647fbbb1c08f93c03bd9`
(same tree as the merged application baseline), the subsequent exact targeted
suite passed:

| Case | Measured XCUI test wall time | Result |
| --- | ---: | --- |
| iPhone maximum size + Increase Contrast Setup | 47.603 s | Pass |
| iPad maximum size + Increase Contrast Setup | 29.612 s | Pass |
| Standard iPad native workspace/scope | 45.684 s | Pass |
| Standard iPhone synthetic 401 draft retirement | 50.317 s | Pass |
| Standard iPad synthetic 401 draft retirement | 41.351 s | Pass |
| Native iPad mini width crossover, portrait/landscape | 56.659 s | Pass |
| Regular iPad live Dynamic Type large → maximum → large | 50.692 s | Pass, non-skipped |

The live test used the same running session and reader; Request 1 persisted
in both layouts, returning to a unique body, hittable Close and selected row.
Explicit close/reopen yielded Request 2. The harness restored the original
simulator content size and verified readback. The exact targeted reruns did
not reclassify previous failed runs as passed. Earlier identical app source
passed 238 Swift tests (75 ordinary, 85 outbound, 78 fixture), four actual
unsigned profile builds and four artifact checks; exact candidate Python
suite passed 23 tests, including the simulator-harness failure cases. No
device or account signing/profile changes were made.

## Repeatable final synthetic round-trip checkpoint

Run only the dedicated offline UI fixture on dedicated simulators. The
`testLargeMailboxTenReaderRoundTrips` case uses the 500-row Inbox, actual
scroll to row 020, ten explicit opens and native Back/Close operations. Each
open asserts loading, exact reviewed origin/subject, one body with strictly
incrementing Request 1–10, and after return no body and a hittable anchor
within 20 points of the original screen position. The regular iPad retains
the contextual list; iPhone pushes the detail. Other earlier tests, not these
ten repeated cycles, cover actual filtering/search, cancellation and resizing.

For each run, set and record standard Dynamic Type, appearance and contrast on
the dedicated simulator, preserve its original settings, and confirm restore
after testing. Use the fixture Debug build, not the ordinary or actual
self-hosted release. Do not use physical devices or actual credentials.
From a clean worktree on the reviewed revision:

```sh
xcodebuild -project FlareMail.xcodeproj -scheme FlareMailFixture \
  -configuration Debug -xcconfig Config/SelfHostedUITest.xcconfig \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$DERIVED_DATA" -disableAutomaticPackageResolution \
  -skipPackageUpdates CODE_SIGNING_ALLOWED=NO build-for-testing
xcodebuild test-without-building -xctestrun "$FIXTURE_XCTESTRUN" \
  -destination "platform=iOS Simulator,id=$DEDICATED_SIMULATOR_UDID" \
  -resultBundlePath "$RESULT_BUNDLE" -parallel-testing-enabled NO \
  -only-testing:FlareMailFixtureUITests/SelfHostedInboxUITests/testLargeMailboxTenReaderRoundTrips
```

Collect the kept CSV attachment and `SYNTHETIC_READER_ROUNDTRIP_MS` output
only if the case passes, non-skipped. The monotonic elapsed samples cover
the UI automation interaction, AX assertions/waiting, six-second artificial
detail delay and navigation back to the visible anchor; none is a measurement
of native feedback latency, frame pacing, animation hitches or rendering
performance. All ten samples (no discarded warmup) are kept; nearest-rank
p50 is fifth ordered sample, p95 the tenth. There is no equivalent pre-redesign
timing run, so do not infer a speed improvement.

Exact fixture test blob (repository SHA-256 object ID):
`2394ade19394b7afd81187f5d6940871dac6072d970e649d8a1e033fb3d269cc`.
Xcode 27.3 (27C47), iOS/iPadOS simulator runtime 27.3,
portrait, standard Large Dynamic Type, Increase Contrast disabled, same
offline fixture. Explicit open/return counts and anchor assertions passed
on both device classes. The iPhone used Light, iPad used Dark, so the two
sets must not be treated as a controlled cross-device performance comparison.

| Device/configuration | Cycles | XCTest case wall time | Nearest-rank p50 (ms) | p95 (ms) |
| --- | ---: | ---: | ---: | ---: |
| iPhone Air, Light | 10/10 | 158.712 s | 12765 | 12826 |
| iPad Pro 11-inch (M4), Dark | 10/10 | 150.757 s | 11726 | 12718 |

| Cycle | iPhone round-trip (ms) | iPad round-trip (ms) |
| ---: | ---: | ---: |
| 1 | 12814 | 11769 |
| 2 | 12758 | 11726 |
| 3 | 12719 | 11761 |
| 4 | 12688 | 11742 |
| 5 | 12723 | 11658 |
| 6 | 12769 | 12718 |
| 7 | 12797 | 12567 |
| 8 | 12793 | 11682 |
| 9 | 12826 | 11678 |
| 10 | 12765 | 11682 |

Both XCUI case summaries record one passed test, zero failed and zero skipped.
The printed samples match the exported CSV attachments. The runner restored
and read back each dedicated simulator’s original appearance, Dynamic Type
and Increase Contrast settings. No user device settings were changed.

## Remaining acceptance and next steps

The [redesign acceptance IDs](UI_UX_REDESIGN.md#acceptance) remain the
requirements; this evidence is deliberately scoped. UX01 is complete as
recorded there; UX02–13 have local implementation and partial evidence,
not full acceptance.

| Outstanding acceptance | Required follow-up |
| --- | --- |
| UX02/04/11 material appearance and access | Physical light/dark review of system Liquid Glass, selected/focus state and backgrounds; inspect scroll-edge legibility, Increase Contrast, Reduce Transparency and Reduce Motion. Simulator renders native tabs but do not prove all system accessibility/material combinations. |
| UX03/06/07/11 adaptive flow | Real iPhone/iPad VoiceOver order, read/state/actions and keyboard/focus; arbitrary iPad window resizing/multitasking beyond the tested mini threshold and live size switch. Verify retained permitted edits and anchor, no stale content. |
| UX04/13 iOS/iPadOS 18 | Deployment target compiled, but no iOS 18 runtime was installed for this QA. Run on an actual supported OS 18 device/runtime to verify fallback. |
| UX08/09/10 actual service/profile | Owner-authorized isolated actual-profile connection, read/expiry and existing draft/outbound review/status visual acceptance remain separate; no real endpoint, mailbox, account, message or network mutation was used for this redesign QA. Do not broaden permission or send real mail. |
| UX12 performance | Physical Instruments Animation Hitches and Time Profiler on iPhone/iPad with comparable 500-row synthetic fixture/standard settings; actual feedback p95 excluding network, refresh rate and hitch observations. This checkpoint is only a reproducible XCUI wall-time baseline. |
| UX13 owner visual acceptance | After separate build/distribution authorization, verify the intended UI on the owner's current TestFlight devices, compare against approved Design and report real device-specific defects. No TestFlight build or App Store submission was performed in this redesign activity. |

Keep source completion, local verification and owner device acceptance
separate. The next decision is review of these concrete local results and
authorization of a suitable internal TestFlight candidate; do not call the
release or UX12 complete from simulator timing alone.
