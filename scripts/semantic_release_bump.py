#!/usr/bin/env python3
"""Advance VERSION and the Info.plist marketing version/build for one release."""
import argparse
import json
import plistlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SEMVER = re.compile(r'(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)')


def numbers(version):
    match = SEMVER.fullmatch(version)
    if not match:
        raise RuntimeError('Invalid release version')
    return tuple(int(part) for part in match.groups())


def bump(root, version):
    current = (root / 'VERSION').read_text().strip()
    if numbers(version) < numbers(current):
        raise RuntimeError('Next version must not move backwards from the current version')
    path = root / 'Resources/Info.plist'
    info = plistlib.loads(path.read_bytes())
    if info.get('CFBundleIdentifier') != 'com.niechen.tinystats':
        raise RuntimeError('Unexpected bundle identifier')
    build = info.get('CFBundleVersion')
    if not isinstance(build, str) or not build.isdigit() or int(build) <= 0:
        raise RuntimeError('Invalid current build number')
    next_build = int(build) + 1

    text = path.read_text()
    text, versions = re.subn(
        r'(<key>CFBundleShortVersionString</key>\s*<string>)[^<]*(</string>)',
        lambda match: match.group(1) + version + match.group(2), text, count=1)
    text, builds = re.subn(
        r'(<key>CFBundleVersion</key>\s*<string>)[^<]*(</string>)',
        lambda match: match.group(1) + str(next_build) + match.group(2), text, count=1)
    if versions != 1 or builds != 1:
        raise RuntimeError('Info.plist version keys are missing or duplicated')
    path.write_text(text)
    (root / 'VERSION').write_text(version + '\n')

    checked = plistlib.loads(path.read_bytes())
    if (checked.get('CFBundleShortVersionString'), checked.get('CFBundleVersion')) != (
            version, str(next_build)):
        raise RuntimeError('Info.plist version update did not round-trip')
    return {'version': version, 'build': next_build}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('version')
    args = parser.parse_args()
    try:
        print(json.dumps(bump(ROOT, args.version.strip())))
    except (RuntimeError, OSError, ValueError) as error:
        raise SystemExit(str(error)) from None


if __name__ == '__main__':
    sys.exit(main())
