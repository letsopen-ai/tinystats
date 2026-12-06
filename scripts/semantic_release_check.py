#!/usr/bin/env python3
"""Fail before any push when the computed version already has a tag or release."""
import sys

import release_build


def main():
    if len(sys.argv) != 2:
        raise SystemExit('usage: semantic_release_check.py <version>')
    version = sys.argv[1]
    try:
        release_build.assert_unpublished(version)
    except (RuntimeError, OSError, ValueError) as error:
        stderr = getattr(error, 'stderr', None)
        if stderr:
            print(stderr, file=sys.stderr)
        raise SystemExit(str(error)) from None


if __name__ == '__main__':
    main()
