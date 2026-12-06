#!/usr/bin/env python3
"""Materialize job-scoped signing credentials and a scrubbed child environment."""
from contextlib import contextmanager
import os
import re

from runner_keychain import signing_keychain
from runner_macos_secrets import hosted_temp, materialize
from runner_process import command

SECRET_NAMES = ('MACOS_CERTIFICATE_P12_BASE64', 'MACOS_CERTIFICATE_PASSWORD',
                'APPLE_NOTARY_API_KEY_P8', 'APPLE_NOTARY_KEY_ID', 'APPLE_NOTARY_ISSUER_ID')


@contextmanager
def signing_session(environment):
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
            ], cwd=root, timeout=120, env=child)
            # The temporary keychain profile now owns the notary key. Do not leave
            # either private-key file on disk for the long build.
            for name in ('AuthKey.p8', 'certificate.p12'):
                path = root / name
                if path.exists():
                    path.unlink()
            yield child
