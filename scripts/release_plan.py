#!/usr/bin/env python3
"""Decide whether current main contains a complete, prepared, unpublished release."""
import os
import re
import subprocess
import sys
from pathlib import Path

import release_build
import release_notes

ROOT = Path(__file__).resolve().parents[1]
SEMVER = re.compile(r'(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)')
RELEASABLE = re.compile(
    r'^(?:feat|fix|perf|revert)(?:\([^()\r\n]+\))?!?: \S.*$')
GITHUB_REVERT = re.compile(r'^Revert ".+"$')


def version_tuple(version):
    match = SEMVER.fullmatch(version)
    if not match:
        raise ValueError('Invalid version')
    return tuple(int(part) for part in match.groups())


def latest_tag():
    tags = subprocess.check_output(
        ['git', 'tag', '--list', 'v*', '--sort=-v:refname'],
        cwd=ROOT, text=True).splitlines()
    for tag in tags:
        if SEMVER.fullmatch(tag[1:] if tag.startswith('v') else ''):
            return tag[1:]
    return None


def tested_hashes(latest):
    revision = ('v' + latest + '..HEAD') if latest else 'HEAD'
    output = subprocess.check_output(
        ['git', 'log', '--no-merges', '--format=%h%x1f%s%x1f%b%x1e', revision],
        cwd=ROOT, text=True)
    for record in output.split('\x1e'):
        fields = record.strip('\n').split('\x1f')
        if len(fields) < 3:
            continue
        short, subject, body = fields[0].strip(), fields[1].strip(), fields[2]
        if (RELEASABLE.fullmatch(subject) or GITHUB_REVERT.fullmatch(subject)
                or 'BREAKING CHANGE' in body or 'BREAKING-CHANGE' in body):
            yield short, subject


def plan():
    version, build = release_build.version_metadata(ROOT)
    latest = latest_tag()
    tag = subprocess.run(
        ['git', 'rev-parse', '--verify', '--quiet', 'refs/tags/v' + version],
        cwd=ROOT, capture_output=True)
    ready = (latest is None or version_tuple(version) > version_tuple(latest)) and tag.returncode != 0
    if ready:
        prepared = release_notes.section(version, ROOT)
        if prepared is None:
            return {'version': version, 'build': build, 'latest': latest,
                    'release': False, 'reason': 'Missing prepared changelog section for ' + version}
        missing = [item for item in tested_hashes(latest)
                   if not re.search(r'(?<![0-9a-f])' + re.escape(item[0]) + r'(?![0-9a-f])', prepared)]
        if missing:
            return {'version': version, 'build': build, 'latest': latest,
                    'release': False, 'reason': 'Missing prepared changelog entry: ' + missing[0][1]}
    return {'version': version, 'build': build, 'latest': latest, 'release': ready}


def main():
    data = plan()
    with open(os.environ['GITHUB_OUTPUT'], 'a') as output:
        output.write('release=' + ('true' if data['release'] else 'false') + '\n')
        output.write('version=' + data['version'] + '\n')
    if data['release']:
        print('Release ' + data['version'] + ' is ready.')
    else:
        print(data.get('reason') or 'No prepared release on main.')


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, RuntimeError, subprocess.CalledProcessError) as error:
        raise SystemExit(str(error)) from None
    sys.exit(0)
