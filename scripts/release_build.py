#!/usr/bin/env python3
"""Build, sign, notarize and package one TinyStats release.

This module never tags, uploads or publishes by itself. semantic-release owns
the release commit, tag and GitHub release; this code owns the signed universal
app and its verified sidecar files.
"""
import hashlib
import json
import plistlib
import re
import subprocess
import tempfile
from pathlib import Path

from notary_config import keychain_arguments
from signing_config import identity_keychain_arguments, verify_certificate_team

ROOT = Path(__file__).resolve().parents[1]
REPO = 'letsopen-ai/tinystats'
SEMVER = r'(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)'
TOKEN_NAMES = ('GH_TOKEN', 'GITHUB_TOKEN')


def run(args, capture=False, environment=None):
    return subprocess.run(
        list(map(str, args)), cwd=ROOT, text=True, check=True, capture_output=capture,
        env=environment)


def api(path):
    return json.loads(run(['gh', 'api', 'repos/' + REPO + '/' + path], True).stdout)


def releases():
    """All releases, including drafts, across every API page."""
    pages = json.loads(
        run(['gh', 'api', '--paginate', '--slurp', 'repos/' + REPO + '/releases'], True).stdout)
    return [release for page in pages for release in page]


def release_for_tag(tag):
    """Return the release (draft or published) for a tag, or None."""
    return next((release for release in releases() if release['tag_name'] == tag), None)


def version_metadata(root=ROOT):
    version = (root / 'VERSION').read_text().strip()
    info = plistlib.loads((root / 'Resources/Info.plist').read_bytes())
    if (not re.fullmatch(SEMVER, version)
            or info['CFBundleShortVersionString'] != version
            or info['CFBundleIdentifier'] != 'com.niechen.tinystats'):
        raise RuntimeError('Canonical app version or bundle identity mismatch')
    build = str(info['CFBundleVersion'])
    if not build.isdigit() or int(build) <= 0:
        raise RuntimeError('Canonical build number is invalid')
    return version, build


def check_notary(result):
    data = json.loads(result)
    if data.get('status') != 'Accepted' or not data.get('id'):
        raise RuntimeError('Apple notarization did not accept this archive')
    return data['id']


def assert_unpublished(version):
    tag = 'v' + version
    if release_for_tag(tag) is not None:
        raise RuntimeError('This version already has a release; never replace published artifacts')
    refs = api('git/matching-refs/tags/' + tag)
    if any(ref['ref'] == 'refs/tags/' + tag for ref in refs):
        raise RuntimeError('This version already has a tag; reconcile before retrying')


def verify_release_tag(version, sha):
    obj = api('git/ref/tags/v' + version)['object']
    while obj['type'] == 'tag':
        obj = api('git/tags/' + obj['sha'])['object']
    if obj['type'] != 'commit' or obj['sha'] != sha:
        raise RuntimeError('Release tag does not match the verified source commit')


def resolve_identity(environment):
    team = environment.get('APPLE_TEAM_ID', '')
    wanted = environment.get('TINYSTATS_DEVELOPER_ID', '')
    if not re.fullmatch(r'[A-Z0-9]{10}', team) or not re.fullmatch(r'[A-Fa-f0-9]{40}', wanted):
        raise RuntimeError('Invalid Apple team or signing fingerprint')
    listing = run(
        ['security', 'find-identity', '-v', '-p', 'codesigning',
         *identity_keychain_arguments(environment)],
        True, environment).stdout
    matches = [
        (key, name) for key, name in re.findall(
            r'([0-9A-Fa-f]{40}) "(Developer ID Application:[^"]+)"', listing)
        if (key.upper() == wanted.upper() or name == wanted) and name.endswith('(' + team + ')')
    ]
    if not matches:
        raise RuntimeError('Configured Developer ID identity is unavailable')
    identity = matches[0][0]
    verify_certificate_team(environment, identity, team)
    return identity, team


def verify_app(app, version, build, team, environment):
    app = Path(app)
    run(['xcrun', 'stapler', 'validate', app], environment=environment)
    run(['codesign', '--verify', '--deep', '--strict', app], environment=environment)
    authority = run(['codesign', '-d', '-vv', app], True, environment).stderr
    if ('TeamIdentifier=' + team not in authority.splitlines()
            or 'Authority=Developer ID Application:' not in authority):
        raise RuntimeError('Signed application has the wrong Developer ID team')
    gatekeeper = run(['spctl', '--assess', '--type', 'execute', '-vv', app], True, environment)
    if 'Notarized Developer ID' not in (gatekeeper.stdout + gatekeeper.stderr):
        raise RuntimeError('Gatekeeper did not confirm notarized Developer ID')
    if set(run(['lipo', '-archs', app / 'Contents/MacOS/TinyStats'], True, environment).stdout.split()) != {
            'arm64', 'x86_64'}:
        raise RuntimeError('Production app is not universal')
    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    if ((info['CFBundleShortVersionString'], str(info['CFBundleVersion']),
         info['CFBundleIdentifier']) != (version, str(build), 'com.niechen.tinystats')):
        raise RuntimeError('Signed app metadata differs from release source')


def build_release(version, build, source_commit, identity, team, environment, output=None):
    if not re.fullmatch(SEMVER, version):
        raise RuntimeError('Invalid release version')
    if not str(build).isdigit() or int(build) <= 0:
        raise RuntimeError('Invalid release build number')
    if not re.fullmatch(r'[0-9a-f]{40}', source_commit):
        raise RuntimeError('Invalid release source commit')
    output = Path(output or ROOT / 'build')
    output.mkdir(parents=True, exist_ok=True)
    # Build tools never need the repository's write-scoped GitHub token.
    child = {key: value for key, value in environment.items() if key not in TOKEN_NAMES}
    child.pop('TINYSTATS_SIGN_IDENTITY', None)
    child['TINYSTATS_SIGN_IDENTITY'] = identity

    run(['scripts/build-app.sh', '--universal'], environment=child)
    submission = run(
        ['xcrun', 'notarytool', 'submit', 'build/TinyStats.zip',
         '--keychain-profile', environment.get('TINYSTATS_NOTARY_PROFILE', 'tinystats-notary'),
         *keychain_arguments(environment), '--wait', '--output-format', 'json'],
        True, child)
    submission_id = check_notary(submission.stdout)
    app = ROOT / 'build/TinyStats.app'
    run(['xcrun', 'stapler', 'staple', app], environment=child)
    verify_app(app, version, build, team, child)

    archive = output / ('TinyStats-' + version + '-macOS-universal.zip')
    run(['ditto', '-c', '-k', '--norsrc', '--noextattr', '--keepParent', app, archive],
        environment=child)
    # The uploaded ZIP, not just its staging app, must pass the same checks.
    with tempfile.TemporaryDirectory(prefix='tinystats-zip-verify-') as directory:
        run(['ditto', '-x', '-k', archive, directory], environment=child)
        verify_app(Path(directory) / 'TinyStats.app', version, build, team, child)

    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    manifest = output / 'release.json'
    manifest.write_text(json.dumps({
        'version': version,
        'build': str(build),
        'sourceCommit': source_commit,
        'sha256': digest,
        'file': archive.name,
        'notarizationSubmission': submission_id,
        'verification':
            'Developer ID; Apple notarization accepted; stapled; Gatekeeper accepted; arm64+x86_64',
    }, indent=2) + '\n')
    sums = output / 'SHA256SUMS.txt'
    sums.write_text(digest + '  ' + archive.name + '\n')
    return {
        'sourceCommit': source_commit,
        'archive': str(archive),
        'manifest': str(manifest),
        'sums': str(sums),
        'sha256': digest,
        'notarizationSubmission': submission_id,
    }
