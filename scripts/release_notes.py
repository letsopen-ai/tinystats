#!/usr/bin/env python3
"""Extract the generated changelog section for a prepared version."""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def section(version, root=ROOT):
    text = (root / 'CHANGELOG.md').read_text()
    heading = re.compile(
        r'^#{1,2}\s+.*?(?<![0-9.])' + re.escape(version) + r'(?![0-9.])', re.M)
    match = heading.search(text)
    if not match:
        return None
    following = text[match.end():]
    next_heading = re.search(r'^#{1,2}\s+', following, re.M)
    end = match.end() + (next_heading.start() if next_heading else len(following))
    return text[match.start():end].strip() + '\n'


def notes(version, root=ROOT):
    return section(version, root) or '## TinyStats ' + version + '\n'


def write(version, path, root=ROOT):
    Path(path).write_text(notes(version, root))
