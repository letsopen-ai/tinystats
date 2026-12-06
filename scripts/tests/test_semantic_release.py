"""Unit tests for semantic-release versioning and release validation."""
import json
import pathlib
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))

import check_commit_messages
import release_build
import release_notes
import release_plan
import semantic_release_bump


PLIST = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
\t<key>CFBundleIdentifier</key>
\t<string>com.niechen.tinystats</string>
\t<key>CFBundleShortVersionString</key>
\t<string>0.38.0</string>
\t<key>CFBundleVersion</key>
\t<string>82</string>
</dict>
</plist>
"""


class BumpTests(unittest.TestCase):
    def fixture(self):
        root = pathlib.Path(tempfile.mkdtemp())
        (root / 'Resources').mkdir()
        (root / 'VERSION').write_text('0.38.0\n')
        (root / 'Resources/Info.plist').write_text(PLIST)
        return root

    def test_bump_advances_marketing_version_and_build(self):
        root = self.fixture()
        self.assertEqual(semantic_release_bump.bump(root, '0.39.0'),
                         {'version': '0.39.0', 'build': 83})
        self.assertEqual((root / 'VERSION').read_text(), '0.39.0\n')
        text = (root / 'Resources/Info.plist').read_text()
        self.assertIn('<string>0.39.0</string>', text)
        self.assertIn('<string>83</string>', text)
        self.assertIn('com.niechen.tinystats', text)

    def test_bump_rejects_invalid_or_non_increasing_versions(self):
        root = self.fixture()
        for version in ('0.38.0', '0.37.9', '0.39', 'v0.39.0', '00.39.0', ''):
            with self.subTest(version=version), self.assertRaises(RuntimeError):
                semantic_release_bump.bump(root, version)

    def test_bump_rejects_wrong_bundle_or_missing_keys(self):
        root = self.fixture()
        (root / 'Resources/Info.plist').write_text(PLIST.replace(
            'com.niechen.tinystats', 'com.example.other'))
        with self.assertRaises(RuntimeError):
            semantic_release_bump.bump(root, '0.39.0')
        (root / 'Resources/Info.plist').write_text(PLIST.replace(
            '<key>CFBundleVersion</key>\n\t<string>82</string>', ''))
        with self.assertRaises(RuntimeError):
            semantic_release_bump.bump(root, '0.39.0')


class CommitMessageTests(unittest.TestCase):
    def test_conventional_subjects_are_accepted(self):
        for subject in ('feat: add clock', 'fix(menu): keep scroll', 'chore!: drop old flow',
                        'docs: explain release', 'revert: feat: add clock',
                        'Revert "feat: add clock"'):
            with self.subTest(subject=subject):
                self.assertIsNone(check_commit_messages.problems(subject))

    def test_non_conventional_and_fixup_subjects_are_rejected(self):
        for subject in ('Add clock', 'fix add clock', 'fix(): empty scope',
                        'fixup! feat: add clock', 'WIP', 'feat:', 'feat: '):
            with self.subTest(subject=subject):
                self.assertIsNotNone(check_commit_messages.problems(subject))


class ReleaseValidationTests(unittest.TestCase):
    def test_notary_requires_accepted_status_and_id(self):
        self.assertEqual(release_build.check_notary(
            json.dumps({'status': 'Accepted', 'id': 'submission'})), 'submission')
        for payload in ({'status': 'Invalid', 'id': 'x'}, {'status': 'Accepted'},
                        {'output': 'garbage'}):
            with self.subTest(payload=payload), self.assertRaises(RuntimeError):
                release_build.check_notary(json.dumps(payload))

    def test_assert_unpublished_rejects_existing_release_or_tag(self):
        with patch.object(release_build, 'release_for_tag', return_value={'tag_name': 'v0.39.0'}), \
                self.assertRaises(RuntimeError):
            release_build.assert_unpublished('0.39.0')
        with patch.object(release_build, 'release_for_tag', return_value=None), \
                patch.object(release_build, 'api', return_value=[
                    {'ref': 'refs/tags/v0.39.0'}]), self.assertRaises(RuntimeError):
            release_build.assert_unpublished('0.39.0')
        with patch.object(release_build, 'release_for_tag', return_value=None), \
                patch.object(release_build, 'api', return_value=[]):
            release_build.assert_unpublished('0.39.0')

    def test_release_for_tag_includes_drafts(self):
        draft = {'tag_name': 'v0.39.0', 'draft': True}
        with patch.object(release_build, 'releases', return_value=[draft]):
            self.assertEqual(release_build.release_for_tag('v0.39.0'), draft)
        with patch.object(release_build, 'releases', return_value=[]):
            self.assertIsNone(release_build.release_for_tag('v0.39.0'))

    def test_verify_release_tag_follows_annotated_tags(self):
        commit = 'a' * 40
        with patch.object(release_build, 'api', side_effect=[
                {'object': {'type': 'tag', 'sha': 'b' * 40}},
                {'object': {'type': 'commit', 'sha': commit}}]):
            release_build.verify_release_tag('0.39.0', commit)
        with patch.object(release_build, 'api', return_value={
                'object': {'type': 'commit', 'sha': 'c' * 40}}), self.assertRaises(RuntimeError):
            release_build.verify_release_tag('0.39.0', commit)


if __name__ == '__main__':
    unittest.main()


class ReleaseNotesTests(unittest.TestCase):
    def test_extracts_only_the_prepared_section(self):
        root = pathlib.Path(tempfile.mkdtemp())
        (root / 'CHANGELOG.md').write_text(
            '# Changelog\n\nIntro.\n\n'
            '# [0.39.0](https://example/compare) (2026-12-07)\n\n'
            '### Features\n\n* add thing ([abc1234](https://example/commit/abc1234))\n\n'
            '## 0.38.0 — 2026-12-06\n\nOld.\n')
        text = release_notes.notes('0.39.0', root)
        self.assertIn('[0.39.0]', text)
        self.assertIn('add thing', text)
        self.assertNotIn('0.38.0', text)
        self.assertNotIn('Intro.', text)

    def test_missing_section_has_a_safe_fallback(self):
        root = pathlib.Path(tempfile.mkdtemp())
        (root / 'CHANGELOG.md').write_text('# Changelog\n')
        self.assertEqual(release_notes.notes('0.39.0', root),
                         '## TinyStats 0.39.0\n')


class ReleasePlanTests(unittest.TestCase):
    def test_version_ordering(self):
        self.assertGreater(release_plan.version_tuple('0.39.0'),
                           release_plan.version_tuple('0.38.9'))
        self.assertGreater(release_plan.version_tuple('1.0.0'),
                           release_plan.version_tuple('0.99.99'))
        with self.assertRaises(ValueError):
            release_plan.version_tuple('0.39')

    def test_plan_requires_a_version_above_the_latest_tag_and_no_tag(self):
        completed = __import__('subprocess').CompletedProcess([], 1)
        with patch.object(release_plan.release_build, 'version_metadata',
                          return_value=('0.39.0', '39000')), \
                patch.object(release_plan, 'latest_tag', return_value='0.38.0'), \
                patch.object(release_plan, 'tested_hashes', return_value=[]), \
                patch.object(release_plan.subprocess, 'run', return_value=completed):
            self.assertTrue(release_plan.plan()['release'])
        with patch.object(release_plan.release_build, 'version_metadata',
                          return_value=('0.39.0', '39000')), \
                patch.object(release_plan, 'latest_tag', return_value='0.38.0'), \
                patch.object(release_plan.subprocess, 'run',
                             return_value=__import__('subprocess').CompletedProcess([], 0)):
            self.assertFalse(release_plan.plan()['release'])
        with patch.object(release_plan.release_build, 'version_metadata',
                          return_value=('0.38.0', '38000')), \
                patch.object(release_plan, 'latest_tag', return_value='0.38.0'), \
                patch.object(release_plan.subprocess, 'run', return_value=completed):
            self.assertFalse(release_plan.plan()['release'])

        with patch.object(release_plan.release_build, 'version_metadata',
                          return_value=('0.39.0', '39000')), \
                patch.object(release_plan, 'latest_tag', return_value='0.38.0'), \
                patch.object(release_plan, 'tested_hashes',
                             return_value=[('abc1234', 'feat: late feature')]), \
                patch.object(release_notes, 'notes', return_value='old notes'), \
                patch.object(release_plan.subprocess, 'run', return_value=completed):
            data = release_plan.plan()
            self.assertFalse(data['release'])
            self.assertIn('late feature', data['reason'])
