#!/usr/bin/env python3
"""Read-only SemVer and native Apple artifact preflight for FlareMail-Apple."""

import argparse
import json
import os
import plistlib
import re
import subprocess
import stat
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NUMBER = r"(?:0|[1-9][0-9]*)"
IDENT = r"[0-9A-Za-z-]+"
SEMVER = re.compile(
    rf"({NUMBER})\.({NUMBER})\.({NUMBER})"
    rf"(?:-({IDENT}(?:\.{IDENT})*))?(?:\+({IDENT}(?:\.{IDENT})*))?",
    re.ASCII,
)


def number_key(value):
    return len(value), value


def precedence(value):
    """Return the SemVer precedence key without coercion or integer conversion."""
    match = SEMVER.fullmatch(value)
    if not match:
        raise ValueError(f"invalid SemVer: {value!r}")
    major, minor, patch, prerelease, _ = match.groups()
    identifiers = prerelease.split(".") if prerelease else []
    if any(s.isdigit() and s.startswith("0") and len(s) > 1 for s in identifiers):
        raise ValueError(f"numeric prerelease identifier has a leading zero: {value!r}")
    return (
        tuple(number_key(s) for s in (major, minor, patch)),
        prerelease is None,
        tuple((0, number_key(s)) if s.isdigit() else (1, s) for s in identifiers),
    )


def candidate_version(version, tag, history):
    """Check one proposed tag against all tags on the single native release line."""
    current = precedence(version)
    if tag != f"v{version}":
        raise ValueError("candidate tag must match VERSION exactly, including metadata")
    for old in history:
        if not old.startswith("v"):
            raise ValueError(f"unclassified historical tag {old!r}; review it before release")
        if current <= precedence(old[1:]):
            raise ValueError(f"candidate version is not above existing tag {old!r}")


def project_settings(project, version):
    market = version.split("+", 1)[0].split("-", 1)[0]
    marketing_values = re.findall(r"(?m)^\s*MARKETING_VERSION\s*=\s*(.*?)\s*;\s*$", project)
    build_values = re.findall(r"(?m)^\s*CURRENT_PROJECT_VERSION\s*=\s*(.*?)\s*;\s*$", project)
    # The repository has one application target with Debug and Release configurations.
    if marketing_values != [market, market]:
        raise ValueError("both Xcode MARKETING_VERSION values must match the VERSION core")
    if len(build_values) != 2 or len(set(build_values)) != 1 or not re.fullmatch(
        r"[1-9][0-9]*", build_values[0]
    ):
        raise ValueError("Xcode build numbers must match and be positive decimal integers")
    return market, build_values[0]


def verify_bundle(info, market, build):
    if not isinstance(info, dict) or (
        info.get("CFBundleShortVersionString"), info.get("CFBundleVersion")
    ) != (market, build):
        raise ValueError("artifact's Info.plist version/build does not match the source")


PRIVATE_HOST_LABEL = re.compile(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?", re.ASCII)
PRIVATE_DENYLIST_ERROR = "artifact verification requires a nonempty valid external private-host denylist"


def normalize_private_hosts(values):
    """Return validated ASCII host literals, without revealing values in errors."""
    hosts = []
    for value in values:
        if not isinstance(value, str):
            raise ValueError(PRIVATE_DENYLIST_ERROR)
        host = value.strip().lower()
        if not host:
            continue
        labels = host.split(".")
        if len(host) > 253 or len(labels) < 2 or any(
            not PRIVATE_HOST_LABEL.fullmatch(label) for label in labels
        ):
            raise ValueError(PRIVATE_DENYLIST_ERROR)
        if host not in hosts:
            hosts.append(host)
    if not hosts:
        raise ValueError(PRIVATE_DENYLIST_ERROR)
    return tuple(hosts)


def load_private_host_denylist(path):
    """Read local artifact exclusions only; never echo paths or contents."""
    if path is None:
        raise ValueError(PRIVATE_DENYLIST_ERROR)
    try:
        resolved = path.resolve(strict=True)
        if path.absolute().is_relative_to(ROOT) or resolved.is_relative_to(ROOT) or not resolved.is_file():
            raise ValueError(PRIVATE_DENYLIST_ERROR)
        with resolved.open("rb") as stream:
            raw = stream.read(65537)
        if len(raw) > 65536:
            raise ValueError(PRIVATE_DENYLIST_ERROR)
        return normalize_private_hosts(raw.decode("ascii").splitlines())
    except (OSError, UnicodeError, ValueError):
        raise ValueError(PRIVATE_DENYLIST_ERROR) from None


# Library code can survive dead stripping even when the app root is gated.
# Keep fixture indicators distinct from the ordinary app's intentional demo.
TEST_ONLY = (
    "PREInboxFixture", "FixtureService", "internal-test-fixture", "FixtureUI.strings",
    "Sign in to the fixture", "Internal PRE Fixture", "synthetic-only", "Practice drafting",
    "Mark test message unread", "Save test draft", "Synthetic test connection",
    "--fixture-", "--draft-simulation", "DraftSimulationReceipt-v1",
    "/api/workspace/composition/v1/send", "FM_SIM_ORIGIN", "--verify-storage-probe",
)
OFFLINE_ONLY = (
    "OfflineDemoUI.strings", "OfflineDemoUI.xcstrings", "Offline demo", "Read-only demo",
    "Read-only sample messages", "End demo session", "Demo session ended", "Try read-only demo",
    "Star sample message", "Unstar sample message", "Starred sample message", "Sample identity",
    "All sample identities", "Show all sample identities", "All sample folders", "No sample messages",
    "No matching sample mail for this identity", "Related sample messages", "Search looked in all sample folders.",
    "BundledReadDemo", "OfflineMailbox", "read-demo.example", "bundled-fixture",
    "synthetic+second", "email:demo-inbound", "email:demo-archive", "demo-delivery-issue",
    "library-reader", "hold.42@demo.example", "Your library hold is ready", "desk@juniper.example",
)


def catalog_keys(table):
    path = ROOT / "FlareMail" / "Resources" / (table + ".xcstrings")
    return set(json.loads(path.read_text(encoding="utf-8"))["strings"])


def compiled_keys(path):
    # This target compiles catalogs to plist .strings files. Compare complete
    # keys: "Retry" or "Read status" may occur inside a legitimate sentence.
    try:
        with path.open("rb") as stream:
            table = plistlib.load(stream)
        if not isinstance(table, dict):
            raise ValueError
        return set(table)
    except (OSError, ValueError, plistlib.InvalidFileException):
        raise ValueError("cannot verify compiled localization table") from None


def verify_release_contents(app, *, online, private_hosts=()):
    """Scan the actual executable and resources, including binary .strings keys."""
    excluded_keys = catalog_keys("FixtureUI")
    markers = TEST_ONLY
    if online:
        excluded_keys.update(catalog_keys("OfflineDemoUI"))
        markers += OFFLINE_ONLY + normalize_private_hosts(private_hosts)
    needles = tuple(marker.lower().encode("ascii") for marker in markers)
    overlap = max(map(len, needles)) - 1

    def check(data):
        # The markers are ASCII, also present in UTF-16 LE/BE resources.
        normalized = data.replace(b"\0", b"").lower()
        if any(needle in normalized for needle in needles):
            raise ValueError("release bundle contains an excluded marker")
        return normalized[-overlap:]

    def visit(folder):
        for entry in folder.iterdir():
            check(os.fsencode(entry.name))
            mode = entry.lstat().st_mode
            if stat.S_ISDIR(mode):
                visit(entry)
            elif stat.S_ISREG(mode):
                with entry.open("rb") as stream:
                    tail = b""
                    while chunk := stream.read(256 * 1024):
                        tail = check(tail + chunk)
                if entry.suffix == ".strings" and compiled_keys(entry) & excluded_keys:
                    raise ValueError("release bundle contains an excluded marker")
            else:
                raise ValueError("unexpected nonregular release bundle entry")

    try:
        if not stat.S_ISDIR(app.lstat().st_mode):
            raise ValueError("expected a regular app directory")
        visit(app)
    except OSError:
        raise ValueError("cannot inspect release bundle") from None


def verify_self_hosted_profile(strings, imports, *, private_hosts=(), feature=False, outbound=False):
    """Artifact sentinel check, supplemental to independent source review."""
    private_hosts = normalize_private_hosts(private_hosts)
    lower_strings, lower_imports = strings.lower(), imports.lower()
    if any(host in lower_strings or host in lower_imports for host in private_hosts):
        raise ValueError("artifact contains a private-host exclusion")
    if any(marker.lower() in lower_strings or marker.lower() in lower_imports
           for marker in TEST_ONLY + OFFLINE_ONLY):
        raise ValueError("online executable contains a fixture or offline demo marker")
    required = {
        "address entry": "HTTPS service address",
        "inbound-only route": "/detail",
        "mailbox route": "/api/workspace/mailbox",
        "session route": "/api/workspace/session",
    }
    triage = {
        "managed identity directory": "/api/workspace/mail-identities",
        "scoped mutation route": "/api/workspace/mailbox/mutate",
        "per-session opt-in": "Allow mailbox changes for this session",
        "plain-text draft entry": "New plain-text draft",
        "draft save route": "/api/workspace/drafts",
    }
    if feature or outbound:
        required.update(triage)
    delivery = {
        "explicit send confirmation": "Send confirmed message",
        "durable outbound sentinel": "FlareMailOutboundWriteAhead-v1",
        "outbound receipt type": "InternalSendReceipt",
        "outbound request type": "InternalSendPayload",
    }
    if outbound:
        required.update(delivery)
    for label, marker in required.items():
        if marker not in strings:
            raise ValueError(f"read-only candidate missing {label}")
    if "URLSession" not in imports:
        raise ValueError("read-only candidate missing the native network transport")
    excluded = {
        "fixture compose": "Practice drafting",
        "synthetic password sentinel": "synthetic-only",
        "synthetic private-host sentinel": "private-pre.example.invalid",
        "fallback Sent transport": "authorizedSentRead",
    }
    excluded.update({
        "synthetic action UI": "Mark test message unread",
        "loopback fake gateway": "/__native_fake_delivery/test",
        "synthetic compose transport": "Save test draft",
        "draft expiry test host": "draft-expiry.synthetic.example",
        "logout delay test host": "logout-delay.synthetic.example",
        "large list test host": "large-list.synthetic.example",
        "read expiry delay test host": "read-expiry-delay.synthetic.example",
        "simulated export picker": "Cancel simulated export",
        "binary fixture selector": "--fixture-binary-export",
        "draft simulation launch": "--draft-simulation",
        "draft simulation ledger": "DraftSimulationReceipt-v1",
        "draft simulation route": "/api/workspace/composition/v1/send",
        "outbound simulator storage probe": "Storage probe passed",
    })
    if not feature and not outbound:
        excluded.update(triage)
    if not outbound:
        excluded.update(delivery)
        # Swift can inline this short string. Its presence is a veto, but
        # its absence cannot prove the send path was compiled out.
        excluded["send mutation path"] = "/api/send"
    for label, marker in excluded.items():
        if marker in strings or marker in imports:
            raise ValueError(f"read-only candidate includes {label}")


def verify_self_hosted_app(app, market, build, *, private_hosts=(), feature=False, outbound=False):
    verify_release_contents(app, online=True, private_hosts=private_hosts)
    with (app / "Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    verify_bundle(info, market, build)
    if info.get("CFBundleIdentifier") != "com.knowsky404.flaremail":
        raise ValueError("read-only candidate has unexpected bundle identifier")
    if info.get("NSAppTransportSecurity"):
        raise ValueError("read-only candidate configures an App Transport Security exception")
    executable = info.get("CFBundleExecutable")
    if not isinstance(executable, str) or Path(executable).name != executable:
        raise ValueError("read-only candidate has invalid executable name")
    binary = app / executable
    strings = subprocess.check_output(["/usr/bin/strings", "-a", str(binary)], text=True, errors="replace")
    imports = subprocess.check_output(["/usr/bin/nm", "-u", str(binary)], text=True, errors="replace")
    verify_self_hosted_profile(strings, imports, private_hosts=private_hosts, feature=feature, outbound=outbound)
    verify_file_imports(imports, files=feature or outbound)
    verify_privacy_manifest(app, feature=feature, outbound=outbound)


def verify_file_imports(imports, *, files):
    """Check known Release Mach-O markers. Source review establishes their purposes."""
    found = set(re.findall(r"(?m)^\s*_(fstatat|fstat|lstat|stat)(?:\$[A-Za-z0-9_]+)?\s*$", imports))
    if found != ({"fstat", "fstatat", "lstat"} if files else set()):
        raise ValueError("unexpected file metadata imports for this build profile")


def verify_privacy_manifest(app, *, feature=False, outbound=False):
    """Require exactly the reason entries used by this build profile."""
    manifest = app / "PrivacyInfo.xcprivacy"
    if app.is_symlink() or not app.is_dir():
        raise ValueError("expected a real application bundle directory")
    # The current native app has no SDK-provided manifests. Require its one
    # reviewed top-level manifest; do not follow directory symlinks or open
    # an additional manifest. A future SDK needs explicit artifact review.
    def walk_error(error):
        raise error

    manifests = []
    for root, directories, files in os.walk(app, followlinks=False, onerror=walk_error):
        manifests.extend(Path(root) / name for name in directories + files
                         if name.casefold().endswith(".xcprivacy"))
    if manifests != [manifest] or manifest.is_symlink() or not manifest.is_file():
        raise ValueError("expected exactly one regular PrivacyInfo.xcprivacy in the application bundle")
    # The final open must also refuse a symlink, including one substituted
    # after enumeration. The released Apple artifact is a real regular file.
    descriptor = os.open(manifest, os.O_RDONLY | os.O_NOFOLLOW)
    with os.fdopen(descriptor, "rb") as stream:
        if not stat.S_ISREG(os.fstat(stream.fileno()).st_mode):
            raise ValueError("expected a regular application privacy manifest")
        privacy = plistlib.load(stream)
    reasons = [{
        "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryUserDefaults",
        "NSPrivacyAccessedAPITypeReasons": ["CA92.1"],
    }]
    if feature or outbound:
        reasons.append({
            "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryFileTimestamp",
            "NSPrivacyAccessedAPITypeReasons": ["C617.1", "3B52.1"],
        })
    if privacy != {"NSPrivacyAccessedAPITypes": reasons}:
        raise ValueError("unexpected required-reason manifest for this build profile")


def verify_ordinary_bundle(app, market, build):
    verify_release_contents(app, online=False)
    with (app / "Info.plist").open("rb") as stream:
        verify_bundle(plistlib.load(stream), market, build)
    verify_privacy_manifest(app)
    table = app / "zh-Hans.lproj" / "OfflineDemoUI.strings"
    if not catalog_keys("OfflineDemoUI").issubset(compiled_keys(table)):
        raise ValueError("ordinary release is missing offline demo localizations")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--candidate-tag", help="proposed tag, not created by this command")
    parser.add_argument("--info-plist", type=Path, help="Info.plist from an actual candidate")
    profile = parser.add_mutually_exclusive_group()
    profile.add_argument("--ordinary-app", type=Path, help="ordinary .app version and required-reason manifest to check")
    profile.add_argument("--self-hosted-app", type=Path, help="unsigned or signed read-only .app to check")
    profile.add_argument("--internal-feature-app", type=Path, help="explicit internal feature .app to check")
    profile.add_argument("--internal-outbound-app", type=Path, help="explicit internal outbound .app to check")
    parser.add_argument("--private-host-denylist", type=Path,
                        help="external local file, one private DNS hostname per line; required for profile checks")
    args = parser.parse_args()
    try:
        # Permit exactly one conventional file terminator; reject other whitespace.
        version = (ROOT / "VERSION").read_text().removesuffix("\n")
        precedence(version)
        project = (ROOT / "FlareMail.xcodeproj/project.pbxproj").read_text()
        market, build = project_settings(project, version)
        if args.candidate_tag is not None:
            tags = subprocess.check_output(
                ["git", "tag", "--list"], cwd=ROOT, text=True
            ).splitlines()
            candidate_version(version, args.candidate_tag, tags)
        if args.info_plist:
            with args.info_plist.open("rb") as stream:
                verify_bundle(plistlib.load(stream), market, build)
        if args.ordinary_app:
            verify_ordinary_bundle(args.ordinary_app, market, build)
            print("Ordinary bundle version and required-reason manifest passed (not distribution approval).")
        if args.self_hosted_app or args.internal_feature_app or args.internal_outbound_app:
            private_hosts = load_private_host_denylist(args.private_host_denylist)
        if args.self_hosted_app:
            verify_self_hosted_app(args.self_hosted_app, market, build, private_hosts=private_hosts)
            print("Read-only self-hosted bundle profile passed (not distribution approval).")
        if args.internal_feature_app:
            verify_self_hosted_app(args.internal_feature_app, market, build, private_hosts=private_hosts, feature=True)
            print("Internal selected-Inbox feature profile passed (not distribution approval).")
        if args.internal_outbound_app:
            verify_self_hosted_app(args.internal_outbound_app, market, build, private_hosts=private_hosts, outbound=True)
            print("Internal outbound profile passed (not distribution approval).")
        print(f"FlareMail-Apple {version} (Apple marketing version {market}, build {build})")
    except (OSError, ValueError, subprocess.CalledProcessError, plistlib.InvalidFileException) as exc:
        print(f"release preflight: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
