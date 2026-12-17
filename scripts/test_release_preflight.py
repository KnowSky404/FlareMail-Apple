import unittest

from release_preflight import candidate_version, precedence, project_settings, verify_bundle


class ReleasePreflightTests(unittest.TestCase):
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


if __name__ == "__main__":
    unittest.main()
