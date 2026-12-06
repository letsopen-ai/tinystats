#!/usr/bin/env python3
"""Verify and publish the GitHub release created for a semantic-release tag."""
import argparse
import json
import subprocess
import sys
from pathlib import Path

import release_build

ROOT = Path(__file__).resolve().parents[1]
REPO = release_build.REPO


def git(*args, capture=True):
    return subprocess.run(
        ['git', *args], cwd=ROOT, text=True, check=True, capture_output=capture).stdout


def fetch_main():
    git('-c', 'credential.helper=', '-c', 'credential.helper=!gh auth git-credential',
        'fetch', 'origin', 'main', capture=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('version')
    parser.add_argument('tag')
    parser.add_argument('notes')
    args = parser.parse_args()
    version, tag = args.version, args.tag
    try:
        if tag != 'v' + version:
            raise RuntimeError('Release tag does not match the release version')
        source = git('rev-parse', 'HEAD', capture=True).strip()
        fetch_main()
        if git('rev-parse', 'origin/main', capture=True).strip() != source:
            raise RuntimeError('Main moved after the release commit; reconcile before publishing')
        release_build.verify_release_tag(version, source)

        releases = release_build.api('releases?per_page=100')
        if any(release['tag_name'] == tag for release in releases):
            raise RuntimeError('This version already has a release; reconcile before retrying')

        output = ROOT / 'build'
        archive = output / ('TinyStats-' + version + '-macOS-universal.zip')
        manifest = output / 'release.json'
        sums = output / 'SHA256SUMS.txt'
        notes = Path(args.notes)
        for path in (archive, manifest, sums, notes):
            if path.is_symlink() or not path.is_file():
                raise RuntimeError('A signed release artifact is missing')
        metadata = json.loads(manifest.read_text())
        if (metadata.get('version') != version or metadata.get('build') == ''
                or metadata.get('sourceCommit') != source):
            raise RuntimeError('release.json does not match the release commit')
        if sums.read_text() != metadata.get('sha256') + '  ' + archive.name + '\n':
            raise RuntimeError('SHA256SUMS.txt does not match release.json')

        release_build.run([
            'gh', 'release', 'create', tag, '--repo', REPO, '--verify-tag',
            '--title', 'TinyStats ' + version, '--notes-file', notes, '--draft',
            archive, sums, manifest,
        ], capture=True)
        downloaded = output / 'upload-verification'
        downloaded.mkdir()
        release_build.run(
            ['gh', 'release', 'download', tag, '--repo', REPO, '--dir', downloaded],
            capture=True)
        for artifact in (archive, sums, manifest):
            if (downloaded / artifact.name).read_bytes() != artifact.read_bytes():
                raise RuntimeError('Uploaded release bytes did not match verified artifacts')

        fetch_main()
        if git('rev-parse', 'origin/main', capture=True).strip() != source:
            raise RuntimeError('Main changed before publication; draft retained for reconciliation')
        release_build.verify_release_tag(version, source)
        release_build.run(
            ['gh', 'release', 'edit', tag, '--repo', REPO, '--draft=false', '--latest'],
            capture=True)
        published = release_build.api('releases/tags/' + tag)
        if published['draft'] or published['prerelease']:
            raise RuntimeError('Release publication was not confirmed')
    except (RuntimeError, OSError, ValueError, subprocess.CalledProcessError) as error:
        raise SystemExit(str(error)) from None
    print(published['html_url'])


if __name__ == '__main__':
    sys.exit(main())
