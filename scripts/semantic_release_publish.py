#!/usr/bin/env python3
"""Verify and publish the GitHub release created for a semantic-release tag."""
import argparse
import hashlib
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
        'fetch', 'origin', 'main', '--tags', capture=True)


def check_main(source, allow_ancestor):
    fetch_main()
    if allow_ancestor:
        subprocess.run(
            ['git', 'merge-base', '--is-ancestor', source, 'origin/main'],
            cwd=ROOT, text=True, check=True)
        return
    if git('rev-parse', 'origin/main', capture=True).strip() != source:
        raise RuntimeError('Main moved after the release commit; reconcile before publishing')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--allow-ancestor', action='store_true',
                        help='publish a tag that is an ancestor of current main')
    parser.add_argument('version')
    parser.add_argument('tag')
    parser.add_argument('notes')
    args = parser.parse_args()
    version, tag = args.version, args.tag
    try:
        if tag != 'v' + version:
            raise RuntimeError('Release tag does not match the release version')
        source = git('rev-parse', 'HEAD', capture=True).strip()
        check_main(source, args.allow_ancestor)
        release_build.verify_release_tag(version, source)

        existing = release_build.release_for_tag(tag)
        if existing is not None:
            if not existing.get('draft'):
                raise RuntimeError('This version is already published; never replace its assets')
            # A failed attempt may leave an incomplete draft. The tag is kept;
            # only the unpublished draft release is replaced by fresh verified bytes.
            release_build.run(
                ['gh', 'release', 'delete', tag, '--repo', REPO, '--yes'], capture=True)

        output = ROOT / 'build'
        archive = output / ('TinyStats-' + version + '-macOS-universal.zip')
        manifest = output / 'release.json'
        sums = output / 'SHA256SUMS.txt'
        notes = Path(args.notes)
        for path in (archive, manifest, sums, notes):
            if path.is_symlink() or not path.is_file():
                raise RuntimeError('A signed release artifact is missing')
        metadata = json.loads(manifest.read_text())
        canonical_version, canonical_build = release_build.version_metadata(ROOT)
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        if ((metadata.get('version'), metadata.get('build')) != (canonical_version, canonical_build)
                or metadata.get('file') != archive.name
                or metadata.get('sourceCommit') != source
                or metadata.get('sha256') != digest):
            raise RuntimeError('release.json does not match the archive and release commit')
        if sums.read_text() != digest + '  ' + archive.name + '\n':
            raise RuntimeError('SHA256SUMS.txt does not match the archive')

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

        check_main(source, args.allow_ancestor)
        release_build.verify_release_tag(version, source)
        release_build.run(
            ['gh', 'release', 'edit', tag, '--repo', REPO, '--draft=false', '--latest'],
            capture=True)
        published = release_build.api('releases/tags/' + tag)
        if published['draft'] or published['prerelease']:
            raise RuntimeError('Release publication was not confirmed')
    except (RuntimeError, OSError, ValueError, subprocess.CalledProcessError) as error:
        stderr = getattr(error, 'stderr', None)
        if stderr:
            print(stderr, file=sys.stderr)
        raise SystemExit(str(error)) from None
    print(published['html_url'])


if __name__ == '__main__':
    sys.exit(main())
