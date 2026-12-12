"""Rotate/One workloads, driven through main() with every process boundary faked."""
import contextlib
import importlib.util
import io
import json
import pathlib
import plistlib
import tempfile
import unittest
from types import SimpleNamespace
from unittest import mock

path = pathlib.Path(__file__).resolve().parents[1] / "benchmark-app.py"
spec = importlib.util.spec_from_file_location("benchmark_app", path)
benchmark = importlib.util.module_from_spec(spec)
spec.loader.exec_module(benchmark)

READOUTS = ["cpu", "gpu", "memory", "disks", "network", "sensors", "battery", "clock"]


class MenuBarLayoutWorkloadTests(unittest.TestCase):
    def run_main(self, *flags):
        """Return the seeded settings and the written result without launching anything."""
        commands = []
        clock = [0.0]
        process = mock.Mock(pid=1)
        process.poll.return_value = None
        fake_subprocess = SimpleNamespace(
            run=lambda command, **_: commands.append(command),
            Popen=mock.Mock(return_value=process), PIPE=-1, DEVNULL=-3)
        fake_time = SimpleNamespace(
            sleep=lambda seconds: clock.__setitem__(0, clock[0] + seconds),
            monotonic=lambda: clock[0])
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            contents = root / "Fake.app/Contents"
            (contents / "MacOS").mkdir(parents=True)
            (contents / "Info.plist").write_bytes(plistlib.dumps({"CFBundleShortVersionString": "0"}))
            (contents / "MacOS/TinyStats").write_bytes(b"not executable")
            output = root / "result.json"
            argv = ["benchmark-app.py", "--app", str(root / "Fake.app"), "--output", str(output), *flags]
            with mock.patch("sys.argv", argv), \
                    mock.patch.object(benchmark, "subprocess", fake_subprocess), \
                    mock.patch.object(benchmark, "time", fake_time), \
                    mock.patch.object(benchmark, "usage", lambda pid: benchmark.Usage()), \
                    mock.patch.object(benchmark.platform, "platform", lambda: "test"), \
                    contextlib.redirect_stdout(io.StringIO()):
                benchmark.main()
            result = json.loads(output.read_text())
        write = next(c for c in commands if c[:2] == ["defaults", "write"])
        self.assertTrue(write[2].startswith("TinyStats.Benchmark."))
        return json.loads(bytes.fromhex(write[-1])), result

    def test_rotate_seeds_the_saved_rotate_layout(self):
        settings, result = self.run_main("--menubar-rotate")
        self.assertEqual(settings["menuBarLayout"], "rotate")
        self.assertIs(settings["separateItems"], False)
        self.assertEqual(settings["readouts"], READOUTS)
        self.assertEqual(result["menubar_layout"], "rotate")
        self.assertEqual(result["mode"], "closed-popover")
        self.assertIn("rotate layout", result["preferences"])

    def test_one_matches_rotate_except_for_the_layout_key(self):
        one, result = self.run_main("--menubar-one")
        rotate, _ = self.run_main("--menubar-rotate")
        del rotate["menuBarLayout"]
        self.assertEqual(one, rotate)
        for key in ["styles", "appearances", "menuBarWeight", "menuBarLayout"]:
            self.assertNotIn(key, one)
        self.assertEqual(result["menubar_layout"], "one")

    def test_existing_workloads_seed_no_layout(self):
        for flags in [[], ["--menubar-mixed"]]:
            with self.subTest(flags=flags):
                settings, result = self.run_main(*flags)
                self.assertNotIn("menuBarLayout", settings)
                self.assertNotIn("separateItems", settings)
                self.assertIsNone(result["menubar_layout"])

    def assert_rejected(self, flags, message):
        error = io.StringIO()
        with mock.patch("sys.argv", ["benchmark-app.py", "--app", "/nonexistent/TinyStats.app", *flags]), \
                contextlib.redirect_stderr(error), self.assertRaises(SystemExit) as raised:
            benchmark.main()
        self.assertEqual(raised.exception.code, 2)
        self.assertIn(message, error.getvalue())

    def test_layouts_are_mutually_exclusive(self):
        self.assert_rejected(["--menubar-rotate", "--menubar-one"], "Choose --menubar-rotate or --menubar-one")

    def test_layouts_reject_conflicting_workloads(self):
        for layout in ["--menubar-rotate", "--menubar-one"]:
            for other in ["--menubar-mixed", "--clock-formats", "--clock-graphics"]:
                with self.subTest(layout=layout, other=other):
                    self.assert_rejected([layout, other], "another menu bar readout workload")
            self.assert_rejected([layout, "--settings", "--battery-formats"], "another menu bar readout workload")
            for other in ["--preview", "--popover", "--after-close", "--history", "--settings", "--settings-general"]:
                with self.subTest(layout=layout, other=other):
                    self.assert_rejected([layout, other], "closed-popover workloads")


if __name__ == "__main__":
    unittest.main()
