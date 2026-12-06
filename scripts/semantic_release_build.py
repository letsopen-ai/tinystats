#!/usr/bin/env python3
"""Build and notarize the signed release tree prepared by semantic-release."""
import argparse
import json
import os
import subprocess
import sys
from pathlib import Path

import release_build

ROOT = Path(__file__).resolve().parents[1]


def git(*args, capture=False):
    return subprocess.run(
        ['git', *args], cwd=ROOT, text=True, check=True, capture_output=capture).stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('version')
    parser.add_argument('build')
    args = parser.parse_args()
    try:
        if git('status', '--porcelain', capture=True).strip():
            raise RuntimeError('Build the signed release from a clean release commit')
        version, build = release_build.version_metadata(ROOT)
        if (version, build) != (args.version, str(args.build)):
            raise RuntimeError('Release metadata does not match the requested version')
        source = git('rev-parse', 'HEAD', capture=True).strip()
        identity, team = release_build.resolve_identity(os.environ)
        artifacts = release_build.build_release(
            version, build, source, identity, team, os.environ)
        result = ROOT / 'build' / 'build-result.json'
        result.write_text(json.dumps(artifacts) + '\n')
    except (RuntimeError, OSError, ValueError, subprocess.CalledProcessError) as error:
        stderr = getattr(error, 'stderr', None)
        if stderr:
            print(stderr, file=sys.stderr)
        raise SystemExit(str(error)) from None


if __name__ == '__main__':
    sys.exit(main())
