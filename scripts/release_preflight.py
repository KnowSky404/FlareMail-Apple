#!/usr/bin/env python3
"""Read-only SemVer and native Apple artifact preflight for FlareMail-Apple."""

import argparse
import plistlib
import re
import subprocess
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--candidate-tag", help="proposed tag, not created by this command")
    parser.add_argument("--info-plist", type=Path, help="Info.plist from an actual candidate")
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
        print(f"FlareMail-Apple {version} (Apple marketing version {market}, build {build})")
    except (OSError, ValueError, subprocess.CalledProcessError, plistlib.InvalidFileException) as exc:
        print(f"release preflight: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
