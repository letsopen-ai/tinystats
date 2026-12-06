#!/usr/bin/env python3
"""Rebuild and publish an existing semantic-release tag after a failed publish.

This is an explicit, manually dispatched recovery path. It only operates on the
newest semantic-release tag, rebuilt from the tag commit, and never replaces an
already published release.
"""
import json
import os
from pathlib import Path
import re
import subprocess
import sys

import release_build
import release_notes
from runner_process import command
from runner_release_session import signing_session

ROOT = Path(__file__).resolve().parents[1]
REPO = 'letsopen-ai/tinystats'
TAG = re.compile(r'v((?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*))')


def git(*args):
    return command(['git', *args], cwd=ROOT, timeout=120).stdout.strip()


def fetch_main():
    command(['git', '-c', 'credential.helper=', '-c', 'credential.helper=!gh auth git-credential',
             'fetch', 'origin', 'main', '--tags'], cwd=ROOT, timeout=120)


def checked_source_checks(commit):
    runs = json.loads(command([
        'gh', 'api', '--paginate', '--slurp',
        'repos/' + REPO + '/actions/runs?head_sha=' + commit + '&event=push',
    ], cwd=ROOT, timeout=120).stdout)
    return any(
        run.get('name') == 'Release source checks' and run.get('conclusion') == 'success'
        for page in runs for run in page.get('workflow_runs', [])
    )


def validate(environment):
    if environment.get('GITHUB_ACTIONS') != 'true' or environment.get('GITHUB_REPOSITORY') != REPO:
        raise ValueError('Expected the designated GitHub Actions repository')
    if environment.get('GITHUB_EVENT_NAME') != 'workflow_dispatch':
        raise ValueError('Repair must be manually dispatched')
    if environment.get('GITHUB_REF') != 'refs/heads/main':
        raise ValueError('Repair must be dispatched from main')
    event = json.loads(Path(environment['GITHUB_EVENT_PATH']).read_text())
    match = TAG.fullmatch((event.get('inputs') or {}).get('tag', ''))
    if not match:
        raise ValueError('Provide an existing vX.Y.Z tag')
    version, tag = match.group(1), 'v' + match.group(1)

    fetch_main()
    source = git('rev-parse', 'HEAD')
    if git('rev-parse', tag + '^{commit}') != source:
        raise ValueError('The checked-out tag does not match the requested tag')
    command(['git', 'merge-base', '--is-ancestor', source, 'origin/main'],
            cwd=ROOT, timeout=60)
    tags = [candidate for candidate in git('tag', '--list', 'v*', '--sort=-v:refname').splitlines()
            if TAG.fullmatch(candidate)]
    if not tags or tags[0] != tag:
        raise ValueError('Only the newest release tag can be repaired')

    if not checked_source_checks(source):
        raise ValueError('The release commit has no successful source checks')

    canonical_version, build = release_build.version_metadata(ROOT)
    if canonical_version != version:
        raise ValueError('VERSION and the tag disagree')
    existing = release_build.release_for_tag(tag)
    if existing is not None and not existing.get('draft'):
        raise ValueError('This release is already published; never replace its assets')
    return version, build, tag, existing


def run(environment):
    version, build, tag, existing = validate(environment)
    output = ROOT / 'build'
    output.mkdir(exist_ok=True)
    notes = output / 'release-notes.md'
    prepared = release_notes.section(version, ROOT)
    if prepared is None:
        raise ValueError('The prepared changelog section for this version is missing')
    notes.write_text(prepared)
    with signing_session(environment) as child:
        command(
            ['python3', 'scripts/semantic_release_build.py', version, build],
            cwd=ROOT, timeout=7200, capture=False, env=child)
        command(
            ['python3', 'scripts/semantic_release_publish.py', '--allow-ancestor',
             version, tag, notes],
            cwd=ROOT, timeout=900, capture=False, env=child)


if __name__ == '__main__':
    try:
        run(dict(os.environ))
    except (ValueError, RuntimeError, OSError, subprocess.SubprocessError) as error:
        stderr = getattr(error, 'stderr', None)
        if stderr:
            print(stderr, file=sys.stderr)
        raise SystemExit(str(error)) from None
    sys.exit(0)
