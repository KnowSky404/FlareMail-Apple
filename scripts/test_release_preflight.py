import contextlib
import io
import json
import plistlib
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from release_preflight import (
    candidate_version, catalog_keys, load_private_host_denylist, main, precedence,
    project_settings, verify_bundle, verify_self_hosted_profile, verify_privacy_manifest,
    verify_ordinary_bundle, verify_file_imports, verify_release_contents, verify_self_hosted_app,
)


class ReleasePreflightTests(unittest.TestCase):
    def verify_profile(self, strings, imports, **kwargs):
        verify_self_hosted_profile(strings, imports, private_hosts=("excluded.synthetic.invalid",), **kwargs)

    def test_simulator_strings_are_separate_from_shipping_localizations(self):
        root = Path(__file__).resolve().parents[1] / "FlareMail/Resources"
        fixture = json.loads((root / "FixtureUI.xcstrings").read_text())["strings"]
        shared = json.loads((root / "Localizable.xcstrings").read_text())["strings"]
        self.assertFalse(fixture.keys() & shared.keys())
        for key in ("Sign in to the fixture", "Practice drafting", "Test actions", "Save test draft"):
            self.assertTrue(fixture[key]["localizations"]["zh-Hans"]["stringUnit"]["value"])
        self.assertIn("Review server address", shared)
        offline = json.loads((root / "OfflineDemoUI.xcstrings").read_text())["strings"]
        self.assertFalse(offline.keys() & (fixture.keys() | shared.keys()))
        for key in ("Offline demo", "Sample identity", "Try read-only demo", "Related sample messages"):
            self.assertTrue(offline[key]["localizations"]["zh-Hans"]["stringUnit"]["value"])
        for key in ("All messages", "Clear search", "Search messages", "Unread", "Mailbox"):
            self.assertIn(key, shared)

    def test_release_products_distinguish_demo_and_test_service(self):
        with tempfile.TemporaryDirectory() as temp:
            app = Path(temp) / "FlareMail.app"
            app.mkdir()
            exe = app / "FlareMail"
            host = ("excluded.synthetic.invalid",)
            for marker in ("read-demo.example", "BundledReadDemo", "synthetic+second",
                           "Your library hold is ready", '{"recipientAddressId":"library-reader"}'):
                exe.write_bytes(b"\xcf\xfa\xed\xfe" + marker.encode())
                verify_release_contents(app, online=False)
                for profile in ({}, {"feature": True}, {"outbound": True}):
                    with self.subTest(marker=marker, profile=profile), self.assertRaisesRegex(
                            ValueError, "excluded marker"):
                        verify_self_hosted_app(app, "0.1.0", "2", private_hosts=host, **profile)
            for marker in ("PREInboxFixture", "FixtureService", "internal-test-fixture",
                           "--fixture-inline-reading", "DraftSimulationReceipt-v1"):
                exe.write_bytes(b"x" * (256 * 1024 - 4) + marker.encode())
                for online in (False, True):
                    with self.subTest(marker=marker, online=online), self.assertRaisesRegex(
                            ValueError, "excluded marker"):
                        verify_release_contents(app, online=online, private_hosts=host)

    def test_nested_bundle_resources_and_private_hosts_are_checked_discreetly(self):
        with tempfile.TemporaryDirectory() as temp:
            app = Path(temp) / "FlareMail.app"
            folder = app / "zh-Hans.lproj"
            folder.mkdir(parents=True)
            resource = folder / "Localizable.strings"
            host = ("excluded.synthetic.invalid",)
            shared = {"No matching messages.": "未找到匹配的邮件。", "Clear search": "清除搜索"}
            resource.write_bytes(plistlib.dumps(shared, fmt=plistlib.FMT_BINARY))
            verify_release_contents(app, online=True, private_hosts=host)
            resource.write_bytes(plistlib.dumps({"Sample identity": "示例身份"}, fmt=plistlib.FMT_BINARY))
            verify_release_contents(app, online=False)
            with self.assertRaisesRegex(ValueError, "excluded marker"):
                verify_release_contents(app, online=True, private_hosts=host)
            for data in (plistlib.dumps({"Practice drafting": "练习撰写"}, fmt=plistlib.FMT_BINARY),
                         "Sign in to the fixture".encode("utf-16-le"),
                         "EXCLUDED.SYNTHETIC.INVALID".encode("utf-16-be"),
                         b"other\x00https://excluded.synthetic.invalid"):
                resource.write_bytes(data)
                with self.assertRaises(ValueError) as error:
                    verify_release_contents(app, online=True, private_hosts=host)
                self.assertEqual(str(error.exception), "release bundle contains an excluded marker")
            resource.unlink()
            link = folder / "resource"
            link.symlink_to(Path(temp))
            with self.assertRaisesRegex(ValueError, "nonregular"):
                verify_release_contents(app, online=True, private_hosts=host)

    def test_each_private_catalog_key_in_a_shared_table_is_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            app = Path(temp)
            resource = app / "Localizable.strings"
            host = ("excluded.synthetic.invalid",)
            for table in ("OfflineDemoUI", "FixtureUI"):
                for key in catalog_keys(table):
                    resource.write_bytes(plistlib.dumps({key: "示例"}, fmt=plistlib.FMT_BINARY))
                    with self.subTest(table=table, key=key):
                        if table == "OfflineDemoUI":
                            verify_release_contents(app, online=False)
                        else:
                            with self.assertRaisesRegex(ValueError, "excluded marker"):
                                verify_release_contents(app, online=False)
                        with self.assertRaisesRegex(ValueError, "excluded marker"):
                            verify_release_contents(app, online=True, private_hosts=host)
            resource.unlink()
            (app / "OfflineDemoUI.strings").write_bytes(plistlib.dumps({}))
            verify_release_contents(app, online=False)
            with self.assertRaisesRegex(ValueError, "excluded marker"):
                verify_release_contents(app, online=True, private_hosts=host)

    def test_fixture_handlers_and_response_markers_in_imports_are_rejected(self):
        base = "HTTPS service address\n/detail\n/api/workspace/mailbox\n/api/workspace/session"
        for marker in ("PREInboxFixture", "FixtureService", "read-demo.example", "demo-delivery-issue"):
            with self.subTest(marker=marker), self.assertRaisesRegex(ValueError, "fixture or offline"):
                self.verify_profile(base, "URLSession\n" + marker)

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

    def test_privacy_manifest_matches_exact_profile(self):
        user_defaults = {
            "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryUserDefaults",
            "NSPrivacyAccessedAPITypeReasons": ["CA92.1"],
        }
        timestamp = {
            "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryFileTimestamp",
            "NSPrivacyAccessedAPITypeReasons": ["C617.1", "3B52.1"],
        }
        with tempfile.TemporaryDirectory() as temp:
            app = Path(temp)
            path = app / "PrivacyInfo.xcprivacy"
            with self.assertRaisesRegex(ValueError, "exactly one regular"):
                verify_privacy_manifest(app)
            for outbound, reasons in ((False, [user_defaults]), (True, [user_defaults, timestamp])):
                path.write_bytes(plistlib.dumps({"NSPrivacyAccessedAPITypes": reasons}))
                verify_privacy_manifest(app, outbound=outbound)
                with self.assertRaisesRegex(ValueError, "unexpected required-reason"):
                    verify_privacy_manifest(app, outbound=not outbound)
            verify_privacy_manifest(app, feature=True)
            for codes in (["C617.1"], ["3B52.1"], ["C617.1", "3B52.1", "3B52.1"],
                          ["C617.1", "3B52.1", "DDA9.1"], ["3B52.1", "C617.1"]):
                wrong = dict(timestamp, NSPrivacyAccessedAPITypeReasons=codes)
                path.write_bytes(plistlib.dumps({"NSPrivacyAccessedAPITypes": [user_defaults, wrong]}))
                for opts in ({"feature": True}, {"outbound": True}):
                    with self.subTest(codes=codes, opts=opts), self.assertRaises(ValueError):
                        verify_privacy_manifest(app, **opts)
            malformed = (
                {},
                {"NSPrivacyAccessedAPITypes": []},
                {"NSPrivacyAccessedAPITypes": [timestamp]},
                {"NSPrivacyAccessedAPITypes": [user_defaults, user_defaults]},
                {"NSPrivacyAccessedAPITypes": [dict(user_defaults, NSPrivacyAccessedAPITypeReasons=["1C8F.1"])]},
                {"NSPrivacyAccessedAPITypes": [user_defaults], "NSPrivacyTracking": True},
            )
            for value in malformed:
                path.write_bytes(plistlib.dumps(value))
                with self.subTest(value=value), self.assertRaisesRegex(ValueError, "unexpected required-reason"):
                    verify_privacy_manifest(app)
            path.write_bytes(b"not a plist")
            with self.assertRaises(plistlib.InvalidFileException):
                verify_privacy_manifest(app)
            path.write_bytes(plistlib.dumps({"NSPrivacyAccessedAPITypes": [user_defaults]}))
            (app / "Info.plist").write_bytes(plistlib.dumps({"CFBundleShortVersionString": "0.1.0", "CFBundleVersion": "2"}))
            with self.assertRaisesRegex(ValueError, "cannot verify compiled localization"):
                verify_ordinary_bundle(app, "0.1.0", "2")
            demo = app / "zh-Hans.lproj" / "OfflineDemoUI.strings"
            demo.parent.mkdir()
            demo.write_bytes(plistlib.dumps({"Offline demo": "离线演示"}))
            with self.assertRaisesRegex(ValueError, "missing offline demo"):
                verify_ordinary_bundle(app, "0.1.0", "2")
            demo.write_bytes(plistlib.dumps(dict.fromkeys(catalog_keys("OfflineDemoUI"), "示例")))
            verify_ordinary_bundle(app, "0.1.0", "2")
            path.unlink()
            with self.assertRaisesRegex(ValueError, "exactly one regular"):
                verify_ordinary_bundle(app, "0.1.0", "2")

    def test_privacy_manifest_rejects_extra_or_symlinked_manifest_paths(self):
        value = {"NSPrivacyAccessedAPITypes": [{
            "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryUserDefaults",
            "NSPrivacyAccessedAPITypeReasons": ["CA92.1"],
        }]}
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            app = root / "Example.app"
            app.mkdir()
            manifest = app / "PrivacyInfo.xcprivacy"
            encoded = plistlib.dumps(value)
            manifest.write_bytes(encoded)
            verify_privacy_manifest(app)
            nested = app / "Resources" / "SDK.bundle"
            nested.mkdir(parents=True)
            duplicate = nested / "PrivacyInfo.xcprivacy"
            duplicate.write_bytes(encoded)
            with self.assertRaisesRegex(ValueError, "exactly one regular"):
                verify_privacy_manifest(app)
            duplicate.unlink()
            duplicate.symlink_to(manifest)
            with self.assertRaisesRegex(ValueError, "exactly one regular"):
                verify_privacy_manifest(app)
            duplicate.unlink()
            outside = root / "private-manifest"
            outside.write_bytes(encoded)
            manifest.unlink()
            manifest.symlink_to(outside)
            with self.assertRaisesRegex(ValueError, "exactly one regular"):
                verify_privacy_manifest(app)
            manifest.unlink()
            manifest.mkdir()
            with self.assertRaisesRegex(ValueError, "exactly one regular"):
                verify_privacy_manifest(app)
            manifest.rmdir()
            manifest.write_bytes(encoded)
            extra = app / "Extra.XCPrivacy"
            extra.write_bytes(encoded)
            with self.assertRaisesRegex(ValueError, "exactly one regular"):
                verify_privacy_manifest(app)
            extra.unlink()
            linked_app = root / "Linked.app"
            linked_app.symlink_to(app, target_is_directory=True)
            with self.assertRaisesRegex(ValueError, "real application bundle"):
                verify_privacy_manifest(linked_app)
            # A non-manifest directory symlink is never traversed.
            outside_dir = root / "Outside"
            outside_dir.mkdir()
            (outside_dir / "PrivacyInfo.xcprivacy").write_bytes(encoded)
            (app / "OutsideLink").symlink_to(outside_dir, target_is_directory=True)
            verify_privacy_manifest(app)

    def test_file_imports_follow_release_profile(self):
        markers = "  _fstat\n_lstat$INODE64\n_fstatat\n"
        verify_file_imports(markers, files=True)
        verify_file_imports("_fstatfs\n", files=False)
        for imports, files in [(markers, False), ("_stat", False), ("_fstat", True), ("", True)]:
            with self.subTest(imports=imports, files=files), self.assertRaises(ValueError):
                verify_file_imports(imports, files=files)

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
                      "authorizedSentRead", "/api/workspace/drafts", "/api/send", "logout-delay.synthetic.example", "large-list.synthetic.example", "read-expiry-delay.synthetic.example"):
            with self.subTest(token=token), self.assertRaises(ValueError):
                self.verify_profile(strings + "\n" + token, "URLSession")

    def test_internal_feature_requires_opt_in_and_excludes_fixture_paths(self):
        strings = ("HTTPS service address\n/detail\n/api/workspace/mailbox\n"
                    "/api/workspace/session\n/api/workspace/mailbox/mutate\n/api/workspace/drafts\nNew plain-text draft\n"
                    "Allow mailbox changes for this session\n/api/workspace/mail-identities")
        self.verify_profile(strings, "URLSession", feature=True)
        with self.assertRaises(ValueError):
            self.verify_profile(strings.replace("/api/workspace/mail-identities", ""), "URLSession", feature=True)
        with self.assertRaises(ValueError):
            self.verify_profile(strings, "URLSession")
        with self.assertRaises(ValueError):
            self.verify_profile(strings.replace("Allow mailbox changes for this session", ""),
                                       "URLSession", feature=True)
        for marker in ("/__native_fake_delivery/test", "Mark test message unread", "/api/send", "InternalSendPayload", "--fixture-binary-export", "Cancel simulated export", "Save test draft", "logout-delay.synthetic.example", "large-list.synthetic.example", "read-expiry-delay.synthetic.example"):
            with self.subTest(marker=marker), self.assertRaises(ValueError):
                self.verify_profile(strings + "\n" + marker, "URLSession", feature=True)

    def test_outbound_profile_requires_confirmation_and_managed_identity_read(self):
        strings = ("HTTPS service address\n/detail\n/api/workspace/mailbox\n"
                   "/api/workspace/session\n/api/workspace/mailbox/mutate\n/api/workspace/drafts\n"
                   "New plain-text draft\nAllow mailbox changes for this session\n"
                   "Send confirmed message\nFlareMailOutboundWriteAhead-v1\nInternalSendReceipt\n/api/workspace/mail-identities\nInternalSendPayload")
        self.verify_profile(strings, "URLSession", outbound=True)
        for marker in ("--draft-simulation", "DraftSimulationReceipt-v1", "/api/workspace/composition/v1/send"):
            with self.subTest(marker=marker), self.assertRaises(ValueError):
                self.verify_profile(strings + "\n" + marker, "URLSession", outbound=True)
        for marker in ("InternalSendPayload", "InternalSendReceipt", "Send confirmed message",
                       "FlareMailOutboundWriteAhead-v1", "/api/workspace/mail-identities"):
            with self.subTest(marker=marker), self.assertRaises(ValueError):
                self.verify_profile(strings.replace(marker, ""), "URLSession", outbound=True)
        with self.assertRaises(ValueError):
            self.verify_profile(strings, "URLSession", feature=True)
        with self.assertRaises(ValueError):
            self.verify_profile(strings.replace("Send confirmed message", ""), "URLSession", outbound=True)
        for marker in ("/__native_fake_delivery/test", "read-expiry-delay.synthetic.example"):
            with self.subTest(marker=marker), self.assertRaises(ValueError):
                self.verify_profile(strings + "\n" + marker, "URLSession", outbound=True)


if __name__ == "__main__":
    unittest.main()
