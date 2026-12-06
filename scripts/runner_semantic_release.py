#!/usr/bin/env python3
"""Run semantic-release with job-scoped Developer ID and notarization credentials."""
import json
import os
from pathlib import Path
import re
import sys

from runner_keychain import signing_keychain
from runner_macos_secrets import hosted_temp, materialize
from runner_process import command

ROOT = Path(__file__).resolve().parents[1]
REPO = 'letsopen-ai/tinystats'
SECRET_NAMES = ('MACOS_CERTIFICATE_P12_BASE64', 'MACOS_CERTIFICATE_PASSWORD',
                'APPLE_NOTARY_API_KEY_P8', 'APPLE_NOTARY_KEY_ID', 'APPLE_NOTARY_ISSUER_ID')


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
    os.umask(0o077)
    for name in SECRET_NAMES:
        os.environ.pop(name, None)
    parent = hosted_temp(environment)
    if not environment.get('GH_TOKEN'):
        raise ValueError('A job-scoped GitHub token is required')
    team = environment.get('APPLE_TEAM_ID', '')
    fingerprint = environment.get('MACOS_CERTIFICATE_FINGERPRINT', '')
    if not re.fullmatch(r'[A-Z0-9]{10}', team) or not re.fullmatch(r'[A-Fa-f0-9]{40}', fingerprint):
        raise ValueError('Signing identity anchor is missing')
    with materialize(environment, parent) as root:
        with signing_keychain(
                root, root / 'certificate.p12', environment['MACOS_CERTIFICATE_PASSWORD']) as keychain:
            child = {key: value for key, value in environment.items() if key not in SECRET_NAMES}
            child.update({
                'TINYSTATS_DEVELOPER_ID': fingerprint,
                'APPLE_TEAM_ID': team,
                'TINYSTATS_NOTARY_PROFILE': 'tinystats-ci',
                'TINYSTATS_SIGNING_KEYCHAIN': str(keychain),
                'TINYSTATS_NOTARY_KEYCHAIN': str(keychain),
            })
            command([
                'xcrun', 'notarytool', 'store-credentials', 'tinystats-ci',
                '--key', root / 'AuthKey.p8', '--key-id', environment['APPLE_NOTARY_KEY_ID'],
                '--issuer', environment['APPLE_NOTARY_ISSUER_ID'], '--keychain', keychain,
            ], cwd=ROOT, timeout=120, env=child)
            command(
                [ROOT / 'node_modules/.bin/semantic-release'],
                cwd=ROOT, timeout=9000, capture=False, env=child)


if __name__ == '__main__':
    try:
        run(dict(os.environ))
    except (ValueError, RuntimeError, OSError) as error:
        raise SystemExit(str(error)) from None
    sys.exit(0)
