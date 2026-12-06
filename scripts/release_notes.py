#!/usr/bin/env python3
"""Extract the generated changelog section for a prepared version."""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def notes(version, root=ROOT):
    text = (root / 'CHANGELOG.md').read_text()
    heading = re.compile(r'^#{1,2}\s+.*?' + re.escape(version) + r'.*$', re.M)
    match = heading.search(text)
    if not match:
        return '## TinyStats ' + version + '\n'
    following = text[match.end():]
    next_heading = re.search(r'^#{1,2}\s+', following, re.M)
    end = match.end() + (next_heading.start() if next_heading else len(following))
    return text[match.start():end].strip() + '\n'


def write(version, path):
    Path(path).write_text(notes(version))
