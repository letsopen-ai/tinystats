#!/usr/bin/env python3
"""Require Conventional Commit subjects so semantic-release can version a merge."""
import argparse
import re
import subprocess
import sys

TYPES = ('feat', 'fix', 'perf', 'refactor', 'docs', 'test', 'build', 'ci', 'chore', 'revert')
CONVENTIONAL = re.compile(
    r'^(?:' + '|'.join(TYPES) + r')(?:\([^()\r\n]+\))?!?: \S.*$')
GITHUB_REVERT = re.compile(r'^Revert ".+"$')
PLACEHOLDER = re.compile(r'^(?:fixup!|squash!|wip\b|WIP\b)')


def subjects(base, head):
    result = subprocess.run(
        ['git', 'log', '--no-merges', '--format=%s', base + '..' + head],
        check=True, capture_output=True, text=True)
    return [line for line in result.stdout.splitlines() if line.strip()]


def problems(subject):
    if GITHUB_REVERT.fullmatch(subject):
        return None
    if PLACEHOLDER.match(subject):
        return 'fixup/squash/WIP commits must be squashed before merge'
    if not CONVENTIONAL.fullmatch(subject):
        return 'use type(scope): imperative summary (feat, fix, perf, refactor, docs, test, build, ci, chore, revert)'
    return None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--base')
    parser.add_argument('--head')
    parser.add_argument('--title')
    args = parser.parse_args()
    if not args.title and not (args.base and args.head):
        parser.error('provide --title or both --base and --head')
    failed = False
    checked = ([args.title.strip()] if args.title else [])
    if args.base and args.head:
        checked.extend(subjects(args.base, args.head))
    for subject in checked:
        problem = problems(subject)
        if problem:
            failed = True
            print('invalid: ' + subject + '\n  ' + problem)
    if failed:
        raise SystemExit('Rewrite the pull request commits with Conventional Commit subjects.')
    print('All pull request commit subjects follow Conventional Commits.')


if __name__ == '__main__':
    sys.exit(main())
