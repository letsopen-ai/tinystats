#!/usr/bin/env python3
"""Run semantic-release with job-scoped Developer ID and notarization credentials."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys

from runner_process import command
from runner_release_session import signing_session

ROOT = Path(__file__).resolve().parents[1]
REPO = 'letsopen-ai/tinystats'


def git(*args):
    return command(['git', *args], cwd=ROOT, timeout=60).stdout.strip()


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
             'fetch', 'origin', 'main'], cwd=ROOT, timeout=120)
    if git('rev-parse', 'origin/main') != commit:
        raise ValueError('Release checkout is no longer main')
    return commit


def run(environment):
    validate(environment)
    with signing_session(environment) as child:
        command(
            [ROOT / 'node_modules/.bin/semantic-release'],
            cwd=ROOT, timeout=9000, capture=False, env=child)


if __name__ == '__main__':
    try:
        run(dict(os.environ))
    except (ValueError, RuntimeError, OSError, subprocess.SubprocessError) as error:
        stderr = getattr(error, 'stderr', None)
        if stderr:
            print(stderr, file=sys.stderr)
        raise SystemExit(str(error)) from None
    sys.exit(0)
