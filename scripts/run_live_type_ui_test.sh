#!/bin/bash
# Explicit local-only harness. The caller must provide a dedicated, already
# booted iPad simulator and the normal synthetic fixture's test-without-building
# file. This changes only that simulator's content size, then restores it.
set -euo pipefail
if [[ "$#" != 3 || "$1" != "--dedicated-simulator" ]]; then
    echo "Usage: $0 --dedicated-simulator <booted iPad simulator UDID> <SelfHostedUITest .xctestrun>" >&2
    exit 2
fi
device="$2"
source_run="$3"
[[ -f "$source_run" ]] || { echo "Missing .xctestrun" >&2; exit 2; }
run_dir="$(mktemp -d "${TMPDIR:-/tmp}/flare-live-type.XXXXXX")"
log="$run_dir/runner.log"
result="$run_dir/result.xcresult"
# Verify the explicit simulator and the synthetic fixture binary before any UI run.
xcrun simctl list devices booted -j >"$run_dir/devices.json"
python3 - "$run_dir/devices.json" "$device" "$source_run" <<'PY'
import json, pathlib, plistlib, subprocess, sys
devices, identifier, run = sys.argv[1:]
entries = [item for group in json.load(open(devices))["devices"].values() for item in group]
selected = [item for item in entries if item["udid"] == identifier and item["state"] == "Booted"
            and item.get("deviceTypeIdentifier", "").startswith("com.apple.CoreSimulator.SimDeviceType.iPad")]
if len(selected) != 1:
    raise SystemExit("Use an explicit booted iPad simulator, never a physical device")
run = pathlib.Path(run).resolve()
config = plistlib.load(run.open("rb"))["FlareMailFixtureUITests"]
app = pathlib.Path(config["UITargetAppPath"].replace("__TESTROOT__", str(run.parent)))
info = plistlib.load((app / "Info.plist").open("rb"))
name = info["CFBundleExecutable"]
if not isinstance(name, str) or pathlib.Path(name).name != name:
    raise SystemExit("Invalid fixture executable name; no test executed")
binaries = [app / name]
# Xcode's Debug launcher may be a small stub. The app-specific companion
# contains the compiled SwiftUI/core code; verify both without reading
# any unrelated library or accepting an unverified fixture.
companion = app / (name + ".debug.dylib")
if companion.exists() or companion.is_symlink():
    binaries.append(companion)
if any(not binary.is_file() or binary.is_symlink() for binary in binaries):
    raise SystemExit("Fixture executable or companion is not a regular file; no test executed")
scanned = [subprocess.check_output(["/usr/bin/strings", "-a", str(binary)],
                                   text=True, errors="replace") for binary in binaries]
required = ("large-list.synthetic.example", "synthetic-only", "Practice drafting")
if not any(all(marker in strings for marker in required) for strings in scanned):
    raise SystemExit("Expected normal synthetic UI fixture is missing; no test executed")
if any(marker in strings for strings in scanned for marker in ("/api/send", "New plain-text draft")):
    raise SystemExit("Unexpected real outbound or draft capability; no test executed")
PY
original="$(xcrun simctl ui "$device" content_size)"
case "$original" in
  extra-small|small|medium|large|extra-large|extra-extra-large|extra-extra-extra-large|accessibility-medium|accessibility-large|accessibility-extra-large|accessibility-extra-extra-large|accessibility-extra-extra-extra-large) ;;
  *) echo "Cannot recover original content size; no change made" >&2; exit 2 ;;
esac
# Keep __TESTROOT__ relative to the built products. The temporary test file
# carries the opt-in marker only for this test runner, not the app distribution.
run_copy="$(dirname "$source_run")/.flare-live-type-$(uuidgen).xctestrun"
runner_pid=""
copy_created=0
cleanup() {
    local rc=$?
    trap - EXIT
    trap '' INT TERM
    if [[ -n "$runner_pid" ]] && kill -0 "$runner_pid" 2>/dev/null; then
        kill "$runner_pid" 2>/dev/null || true
        wait "$runner_pid" 2>/dev/null || true
    fi
    if xcrun simctl ui "$device" content_size "$original" &&
       [[ "$(xcrun simctl ui "$device" content_size)" == "$original" ]]; then
        echo "Restored and verified dedicated simulator type. Evidence: $run_dir"
    else
        echo "ERROR: failed to restore or verify dedicated simulator content size. Restore it manually to $original. Evidence: $run_dir" >&2
        if [[ "$rc" == 0 ]]; then rc=1; fi
    fi
    if [[ "$copy_created" == 1 ]] && ! rm -f "$run_copy"; then
        echo "ERROR: could not remove generated test-run file: $run_copy" >&2
        if [[ "$rc" == 0 ]]; then rc=1; fi
    fi
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
python3 - "$source_run" "$run_copy" <<'PY'
import plistlib, sys
source, destination = sys.argv[1:]
with open(source, "rb") as f:
    data = plistlib.load(f)
target = data["FlareMailFixtureUITests"]
target.setdefault("EnvironmentVariables", {})["FLAREMAIL_LIVE_DYNAMIC_TYPE_TEST"] = "1"
with open(destination, "xb") as f:
    plistlib.dump(data, f)
PY
copy_created=1
xcrun simctl ui "$device" content_size large
xcodebuild test-without-building -xctestrun "$run_copy" \
    -destination "platform=iOS Simulator,id=$device" \
    -resultBundlePath "$result" -parallel-testing-enabled NO \
    -only-testing:FlareMailFixtureUITests/SelfHostedInboxUITests/testIPadLiveAccessibilityTypePreservesReaderRoute \
    >"$log" 2>&1 &
runner_pid=$!
wait_marker() {
    local marker="$1"
    for _ in {1..150}; do
        grep -Fq "$marker" "$log" && return 0
        kill -0 "$runner_pid" 2>/dev/null || return 1
        sleep 1
    done
    echo "Timed out waiting for $marker" >&2
    return 1
}
wait_marker FLAREMAIL_LIVE_TYPE_READY_MAX
xcrun simctl ui "$device" content_size accessibility-extra-extra-extra-large
wait_marker FLAREMAIL_LIVE_TYPE_READY_STANDARD
xcrun simctl ui "$device" content_size large
wait "$runner_pid"
runner_pid=""
grep -F "testIPadLiveAccessibilityTypePreservesReaderRoute]' passed" "$log"
