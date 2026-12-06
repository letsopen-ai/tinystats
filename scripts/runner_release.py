#!/usr/bin/env python3
"""Build, tag and publish the version prepared by the reviewed release PR."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys

import release_build
import release_notes
from release_plan import latest_tag, version_tuple
from runner_process import command
from runner_release_session import signing_session

ROOT = Path(__file__).resolve().parents[1]
REPO = 'letsopen-ai/tinystats'


def git(*args, capture=True):
    return command(['git', *args], cwd=ROOT, timeout=120, capture=capture).stdout.strip()


def validate(environment):
    if environment.get('GITHUB_ACTIONS') != 'true' or environment.get('GITHUB_REPOSITORY') != REPO:
        raise ValueError('Expected the designated GitHub Actions repository')
    if environment.get('GITHUB_EVENT_NAME') != 'workflow_run':
        raise ValueError('Release must originate from a workflow_run event')
    event = json.loads(Path(environment['GITHUB_EVENT_PATH']).read_text())
    trigger = event.get('workflow_run') or {}
    if (trigger.get('head_branch') != 'main' or trigger.get('event') != 'push'
            or trigger.get('conclusion') != 'success'
            or (trigger.get('head_repository') or {}).get('full_name') != REPO
            or not re.fullmatch(r'[0-9a-f]{40}', trigger.get('head_sha') or '')):
        raise ValueError('Release source checks do not match a trusted main push')
    commit = trigger['head_sha']
    if git('rev-parse', 'HEAD') != commit:
        raise ValueError('Release checkout does not match the triggering commit')
    command(['git', '-c', 'credential.helper=', '-c', 'credential.helper=!gh auth git-credential',
             'fetch', 'origin', 'main', '--tags'], cwd=ROOT, timeout=120)
    command(['git', 'merge-base', '--is-ancestor', commit, 'origin/main'],
            cwd=ROOT, timeout=60)

    version, build = release_build.version_metadata(ROOT)
    latest = latest_tag()
    if latest is not None and version_tuple(version) <= version_tuple(latest):
        raise ValueError('VERSION has not advanced past the latest release tag')
    tag = 'v' + version
    if subprocess.run(['git', 'rev-parse', '--verify', '--quiet', 'refs/tags/' + tag],
                      cwd=ROOT, capture_output=True).returncode == 0:
        raise ValueError('The release tag already exists')
    return version, build, commit, tag


def run(environment):
    version, build, commit, tag = validate(environment)
    output = ROOT / 'build'
    output.mkdir(exist_ok=True)
    prepared = release_notes.section(version, ROOT)
    if prepared is None:
        raise ValueError('The prepared changelog section for this version is missing')
    (output / 'release-notes.md').write_text(prepared)
    with signing_session(environment) as child:
        command(
            ['python3', 'scripts/semantic_release_build.py', version, build],
            cwd=ROOT, timeout=7200, capture=False, env=child)
        command(['git', 'tag', tag, commit], cwd=ROOT, timeout=60, env=child)
        command(
            ['git', '-c', 'credential.helper=', '-c', 'credential.helper=!gh auth git-credential',
             'push', 'origin', tag],
            cwd=ROOT, timeout=120, env=child)
        command(
            ['python3', 'scripts/semantic_release_publish.py', '--allow-ancestor',
             version, tag, output / 'release-notes.md'],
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
