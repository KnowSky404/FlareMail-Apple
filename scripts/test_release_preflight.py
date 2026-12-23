import contextlib
import io
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from release_preflight import (
    candidate_version, load_private_host_denylist, main, precedence,
    project_settings, verify_bundle, verify_self_hosted_profile,
)


class ReleasePreflightTests(unittest.TestCase):
    def verify_profile(self, strings, imports, **kwargs):
        verify_self_hosted_profile(strings, imports, private_hosts=("excluded.synthetic.invalid",), **kwargs)

    def test_local_denylist_is_required_and_validated(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "exclusions"
            for missing in (None, path):
                with self.assertRaisesRegex(ValueError, "nonempty valid external"):
                    load_private_host_denylist(missing)
            for content in ("", "\n  \n", "https://excluded.synthetic.invalid", "*.synthetic.invalid",
                            "host", "a..invalid", "-a.invalid", "a.invalid:443", "a.é.invalid", "a" * 65537):
                path.write_text(content)
                with self.assertRaisesRegex(ValueError, "nonempty valid external"):
                    load_private_host_denylist(path)
            path.write_text("Excluded.Synthetic.Invalid\nother.synthetic.invalid\n")
            self.assertEqual(load_private_host_denylist(path),
                             ("excluded.synthetic.invalid", "other.synthetic.invalid"))
            with self.assertRaisesRegex(ValueError, "nonempty valid external"):
                load_private_host_denylist(Path(__file__))

    def test_private_host_leaks_are_rejected_without_echoing_values(self):
        strings = ("HTTPS service address\n/detail\n/api/workspace/mailbox\n"
                   "/api/workspace/session")
        verify_self_hosted_profile(strings, "URLSession", private_hosts=("excluded.synthetic.invalid",))
        with self.assertRaisesRegex(ValueError, "nonempty valid external"):
            verify_self_hosted_profile(strings, "URLSession")
        for artifact_strings, imports in (
            (strings + "\nhttps://EXCLUDED.SYNTHETIC.INVALID/path", "URLSession"),
            (strings, "URLSession\nEXCLUDED.SYNTHETIC.INVALID"),
        ):
            with self.assertRaises(ValueError) as error:
                verify_self_hosted_profile(artifact_strings, imports,
                                           private_hosts=("Excluded.Synthetic.Invalid",))
            self.assertEqual(str(error.exception), "artifact contains a private-host exclusion")

    def test_all_artifact_profile_cli_modes_fail_closed_without_denylist(self):
        for flag in ("--self-hosted-app", "--internal-feature-app", "--internal-outbound-app"):
            with self.subTest(flag=flag), patch("sys.argv", ["preflight", flag, "missing.app"]):
                stderr = io.StringIO()
                with contextlib.redirect_stderr(stderr):
                    self.assertEqual(main(), 1)
                self.assertIn("nonempty valid external private-host denylist", stderr.getvalue())
                self.assertNotIn("missing.app", stderr.getvalue())

    def test_semver_order(self):
        values = ["1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-alpha.beta",
                  "1.0.0-beta", "1.0.0-beta.2", "1.0.0-beta.11",
                  "1.0.0-rc.1", "1.0.0"]
        self.assertEqual(sorted(values[::-1], key=precedence), values)
        self.assertLess(precedence("1.0.0-rc.9"), precedence("1.0.0-rc.10"))
        self.assertLess(precedence("9.1.1"), precedence("10.0.0"))

    def test_metadata_is_valid_and_ignored(self):
        self.assertEqual(precedence("0.1.0-0+001.foo"), precedence("0.1.0-0+other"))
        precedence("0.0.0-01a")

    def test_large_numbers(self):
        self.assertLess(precedence("1.0.0-" + "9" * 5000), precedence("1.0.0-1" + "0" * 5000))

    def test_invalid_versions(self):
        for value in ("v1.0.0", "1.0", "01.0.0", "1.0.0-01", "1.0.0-", "1.0.0+",
                      "1.0.0-rc..1", "1.0.0+x_", "1.0.0-é", "1.0.0\n", " 1.0.0"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                precedence(value)

    def test_candidate_tag_contract_and_history(self):
        candidate_version("0.1.0-rc.10", "v0.1.0-rc.10", ["v0.1.0-rc.2"])
        for version, tag, history in (
            ("1.0.0", "v1.0.0-rc.1", []),
            ("1.0.0+next", "v1.0.0+next", ["v1.0.0+old"]),
            ("1.0.0", "v1.0.0", ["v1.0.1"]),
            ("1.0.0", "v1.0.0", ["legacy"]),
            ("1.0.0", "v1.0.0", ["v01.0.0"]),
        ):
            with self.subTest(tag=tag, history=history), self.assertRaises(ValueError):
                candidate_version(version, tag, history)

    def test_project_and_bundle_versions(self):
        project = "MARKETING_VERSION = 0.1.0;\nCURRENT_PROJECT_VERSION = 1;\n" * 2
        market, build = project_settings(project, "0.1.0-rc.1")
        verify_bundle({"CFBundleShortVersionString": market, "CFBundleVersion": build}, market, build)
        with self.assertRaises(ValueError):
            project_settings(project, "0.2.0")
        with self.assertRaises(ValueError):
            project_settings(project.replace("VERSION = 1;", "VERSION = 0;", 1), "0.1.0")
        with self.assertRaises(ValueError):
            verify_bundle({"CFBundleShortVersionString": market, "CFBundleVersion": "2"}, market, build)

    def test_read_only_candidate_profile_rejects_fixture_or_write_markers(self):
        strings = ("HTTPS service address\n/detail\n/api/workspace/mailbox\n"
                   "/api/workspace/session")
        self.verify_profile(strings, "URLSession")
        with self.assertRaises(ValueError):
            self.verify_profile(strings, "")
        with self.assertRaises(ValueError):
            self.verify_profile(strings.replace("/api/workspace/mailbox", ""), "URLSession")
        for token in ("Practice drafting", "synthetic-only", "private-pre.example.invalid",
                      "authorizedSentRead", "/api/workspace/drafts", "/api/send", "logout-delay.synthetic.example", "large-list.synthetic.example"):
            with self.subTest(token=token), self.assertRaises(ValueError):
                self.verify_profile(strings + "\n" + token, "URLSession")

    def test_internal_feature_requires_opt_in_and_excludes_fixture_paths(self):
        strings = ("HTTPS service address\n/detail\n/api/workspace/mailbox\n"
                    "/api/workspace/session\n/api/workspace/mailbox/mutate\n/api/workspace/drafts\nNew plain-text draft\n"
                    "Allow mailbox changes for this session")
        self.verify_profile(strings, "URLSession", feature=True)
        with self.assertRaises(ValueError):
            self.verify_profile(strings, "URLSession")
        with self.assertRaises(ValueError):
            self.verify_profile(strings.replace("Allow mailbox changes for this session", ""),
                                       "URLSession", feature=True)
        for marker in ("/__native_fake_delivery/test", "Mark test message unread", "/api/send", "Save test draft", "logout-delay.synthetic.example", "large-list.synthetic.example"):
            with self.subTest(marker=marker), self.assertRaises(ValueError):
                self.verify_profile(strings + "\n" + marker, "URLSession", feature=True)

    def test_outbound_profile_requires_confirmation_and_managed_identity_read(self):
        strings = ("HTTPS service address\n/detail\n/api/workspace/mailbox\n"
                   "/api/workspace/session\n/api/workspace/mailbox/mutate\n/api/workspace/drafts\n"
                   "New plain-text draft\nAllow mailbox changes for this session\n"
                   "Send confirmed message\nFlareMailOutboundWriteAhead-v1\nInternalSendReceipt\n/api/workspace/mail-identities")
        self.verify_profile(strings, "URLSession", outbound=True)
        with self.assertRaises(ValueError):
            self.verify_profile(strings, "URLSession", feature=True)
        with self.assertRaises(ValueError):
            self.verify_profile(strings.replace("Send confirmed message", ""), "URLSession", outbound=True)
        with self.assertRaises(ValueError):
            self.verify_profile(strings + "\n/__native_fake_delivery/test", "URLSession", outbound=True)


if __name__ == "__main__":
    unittest.main()
