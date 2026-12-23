"""No real simulator: verify strict restoration and original test exit status."""
import os
import pathlib
import plistlib
import subprocess
import tempfile
import unittest


HARNESS = pathlib.Path(__file__).with_name("run_live_type_ui_test.sh").resolve()


@unittest.skipUnless(pathlib.Path("/usr/bin/strings").is_file(), "strings utility not available")
class LiveTypeHarnessTests(unittest.TestCase):
    def run_fake(self, *, restore_mode="ok", test_status=0, split_fixture=False, outbound_marker=False, outbound_stub_marker=False):
        with tempfile.TemporaryDirectory(prefix="fake-live-type-") as directory:
            root = pathlib.Path(directory)
            tools = root / "bin"
            tools.mkdir()
            state = root / "size"
            state.write_text("small\n")
            app = root / "Fixture.app"
            app.mkdir()
            (app / "Info.plist").write_bytes(plistlib.dumps({"CFBundleExecutable": "Fixture"}))
            fixture_markers = "large-list.synthetic.example\nsynthetic-only\nPractice drafting\n"
            if outbound_marker:
                fixture_markers += "/api/send\n"
            if split_fixture:
                stub = "DEBUG launcher\n"
                if outbound_stub_marker:
                    stub += "/api/send\n"
                (app / "Fixture").write_text(stub)
                (app / "Fixture.debug.dylib").write_text(fixture_markers)
            else:
                (app / "Fixture").write_text(fixture_markers)
            xctestrun = root / "fixture.xctestrun"
            xctestrun.write_bytes(plistlib.dumps({
                "FlareMailFixtureUITests": {"UITargetAppPath": "__TESTROOT__/Fixture.app"}
            }))
            xcrun = tools / "xcrun"
            xcrun.write_text("""#!/bin/bash
set -e
if [[ "$1 $2 $3" == "simctl list devices" ]]; then
  echo '{"devices":{"iOS":[{"udid":"FAKE-IPAD","state":"Booted","deviceTypeIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPad-Pro"}]}}'
elif [[ "$1 $2 $3 $4" == "simctl ui FAKE-IPAD content_size" ]]; then
  if [[ "$#" == 4 ]]; then cat "$FAKE_SIZE"; exit; fi
  if [[ "$5" == small ]]; then
    if [[ "$FAKE_RESTORE_MODE" == fail ]]; then exit 9; fi
    if [[ "$FAKE_RESTORE_MODE" == not-restored ]]; then exit 0; fi
  fi
  echo "$5" > "$FAKE_SIZE"
else
  exit 88
fi
""")
            xcodebuild = tools / "xcodebuild"
            xcodebuild.write_text("""#!/bin/bash
echo FLAREMAIL_LIVE_TYPE_READY_MAX
echo FLAREMAIL_LIVE_TYPE_READY_STANDARD
if [[ "$FAKE_TEST_STATUS" == 0 ]]; then
  echo "Test Case '-[FlareMailFixtureUITests.SelfHostedInboxUITests testIPadLiveAccessibilityTypePreservesReaderRoute]' passed"
fi
exit "$FAKE_TEST_STATUS"
""")
            uuidgen = tools / "uuidgen"
            uuidgen.write_text("#!/bin/bash\necho FAKE-TEMP-RUN\n")
            for executable in (xcrun, xcodebuild, uuidgen):
                executable.chmod(0o755)
            env = os.environ | {
                "PATH": f"{tools}:{os.environ['PATH']}",
                "FAKE_SIZE": str(state),
                "FAKE_RESTORE_MODE": restore_mode,
                "FAKE_TEST_STATUS": str(test_status),
                "TMPDIR": str(root),
            }
            result = subprocess.run(
                ["bash", str(HARNESS), "--dedicated-simulator", "FAKE-IPAD", str(xctestrun)],
                env=env, capture_output=True, text=True, timeout=20,
            )
            self.assertFalse(list(root.glob(".flare-live-type-*.xctestrun")))
            return result, state.read_text().strip()

    def test_success_restores_and_verifies(self):
        result, state = self.run_fake()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(state, "small")
        self.assertIn("Restored and verified", result.stdout)

    def test_split_debug_binary_is_verified(self):
        result, state = self.run_fake(split_fixture=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(state, "small")
        self.assertIn("Restored and verified", result.stdout)

    def test_outbound_stub_or_companion_marker_refused_before_change(self):
        for markers in ({"outbound_marker": True}, {"outbound_stub_marker": True}):
            with self.subTest(markers=markers):
                result, state = self.run_fake(split_fixture=True, **markers)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(state, "small")
                self.assertIn("Unexpected real outbound or draft capability", result.stderr)
                self.assertNotIn("Restored and verified", result.stdout)

    def test_failed_restore_is_nonzero_and_visible(self):
        for mode in ("fail", "not-restored"):
            with self.subTest(mode=mode):
                result, state = self.run_fake(restore_mode=mode)
                self.assertNotEqual(result.returncode, 0)
                self.assertNotEqual(state, "small")
                self.assertNotIn("Restored and verified", result.stdout)
                self.assertIn("failed to restore or verify", result.stderr)

    def test_prior_test_failure_status_is_preserved(self):
        for mode in ("ok", "fail"):
            with self.subTest(mode=mode):
                result, _ = self.run_fake(restore_mode=mode, test_status=7)
                self.assertEqual(result.returncode, 7, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
