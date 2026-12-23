"""Validate the native design catalog against its approved visual contract."""
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "FlareMail/Resources/Assets.xcassets"
ROLE_NAMES = {
    "Canvas": "Canvas", "Surface": "Surface", "Subtle surface": "SubtleSurface",
    "Selected surface": "SelectedSurface", "Primary text": "PrimaryText",
    "Secondary text": "SecondaryText", "Muted text": "MutedText", "Action": "Action",
    "On action": "OnAction", "Brand": "Brand", "Star / strong brand": "StrongBrand",
    "Success": "Success", "Warning": "Warning", "Danger": "Danger",
}


def luminance(rgb):
    def linear(v):
        value = v / 255
        return value / 12.92 if value <= 0.04045 else ((value + 0.055) / 1.055) ** 2.4

    return sum(weight * linear(value) for weight, value in zip((0.2126, 0.7152, 0.0722), rgb))


def contrast(a, b):
    high, low = sorted((luminance(a), luminance(b)), reverse=True)
    return (high + 0.05) / (low + 0.05)


def load_palette():
    palette = {}
    for role in ROLE_NAMES.values():
        path = ASSETS / f"FlareMail{role}.colorset" / "Contents.json"
        variants = json.loads(path.read_text())["colors"]
        if len(variants) != 2:
            raise ValueError(f"{role} must declare exactly light/default and dark")
        modes = {}
        for option in variants:
            if option["idiom"] != "universal" or option["color"]["color-space"] != "srgb":
                raise ValueError(f"{role} must be universal sRGB")
            mode = "light" if not option.get("appearances") else "dark"
            if mode == "dark" and option["appearances"] != [{"appearance": "luminosity", "value": "dark"}]:
                raise ValueError(f"{role} has unexpected appearance")
            if mode in modes:
                raise ValueError(f"{role} has duplicate appearance")
            components = option["color"]["components"]
            if float(components["alpha"]) != 1:
                raise ValueError(f"{role} must be opaque")
            rgb = tuple(float(components[channel]) for channel in ("red", "green", "blue"))
            if not all(0 <= component <= 1 for component in rgb):
                raise ValueError(f"{role} has invalid color component")
            modes[mode] = tuple(round(component * 255) for component in rgb)
        if set(modes) != {"light", "dark"}:
            raise ValueError(f"{role} must have both appearances")
        palette[role] = modes
    return palette


class NativeDesignTokensTests(unittest.TestCase):
    def test_catalog_matches_approved_design(self):
        design = (ROOT / "DESIGN.md").read_text()
        rows = re.findall(r"^\| ([^|]+?) \| #([A-F0-9]{6}) \| #([A-F0-9]{6}) \|", design, re.M)
        self.assertEqual({role for role, _, _ in rows}, set(ROLE_NAMES))
        palette = load_palette()
        for role, light, dark in rows:
            for mode, value in (("light", light), ("dark", dark)):
                rgb = tuple(int(value[i:i+2], 16) for i in (0, 2, 4))
                self.assertEqual(palette[ROLE_NAMES[role]][mode], rgb, (role, mode))

    def test_reference_text_and_control_contrast(self):
        p = load_palette()
        for mode in ("light", "dark"):
            for role in ("PrimaryText", "SecondaryText", "MutedText", "Action",
                         "StrongBrand", "Success", "Warning", "Danger"):
                self.assertGreaterEqual(contrast(p[role][mode], p["Surface"][mode]), 4.5, (mode, role))
            self.assertGreaterEqual(contrast(p["Action"][mode], p["OnAction"][mode]), 4.5)
            self.assertGreaterEqual(contrast(p["Action"][mode], p["SelectedSurface"][mode]), 4.5)
            self.assertGreaterEqual(contrast(p["SecondaryText"][mode], p["SelectedSurface"][mode]), 4.5)
        self.assertLess(contrast(p["Brand"]["light"], p["Surface"]["light"]), 3)
        self.assertGreaterEqual(contrast(p["StrongBrand"]["light"], p["SelectedSurface"]["light"]), 3)

    def test_native_iphone_ipad_device_projection(self):
        project = (ROOT / "FlareMail.xcodeproj/project.pbxproj").read_text()
        families = re.findall(r'TARGETED_DEVICE_FAMILY\s*=\s*"([^"]+)"\s*;', project)
        self.assertEqual(families, ["1,2"] * 4)  # app and UI-test Debug/Release
        orientations = re.findall(r'INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad\s*=\s*"([^"]+)"\s*;', project)
        expected = {
            "UIInterfaceOrientationPortrait", "UIInterfaceOrientationPortraitUpsideDown",
            "UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight",
        }
        self.assertEqual(len(orientations), 2)
        self.assertTrue(all(set(value.split()) == expected for value in orientations))

    def test_single_swift_asset_lookup_boundary(self):
        design_token_source = ROOT / "FlareMail/Design/FlareMailDesign.swift"
        source = design_token_source.read_text()
        names = set(re.findall(r'Color\("(FlareMail[^"]+)"\)', source))
        self.assertEqual(names, {"FlareMail" + role for role in ROLE_NAMES.values()})
        for path in (ROOT / "FlareMail").rglob("*.swift"):
            if path == design_token_source or ".build" in path.parts:
                continue
            self.assertNotRegex(path.read_text(), r'Color\("FlareMail[^"]+"\)', str(path))


if __name__ == "__main__":
    unittest.main()
