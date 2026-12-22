"""Exercise lucide-icons.py check, run from apple/ as make lint runs it, in a
throwaway repository whose output generate wrote from stand-in SVGs."""
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parent / "lucide-icons.py"
ICONS = ["chevron-right", "house"]


def load_script():
    spec = importlib.util.spec_from_file_location("lucide_icons", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class CheckTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.repo = Path(tmp.name)
        self.stack = self.repo / "apple"
        (self.stack / "resources").mkdir(parents=True)
        (self.stack / "sources" / "kit").mkdir(parents=True)
        (self.repo / "ios" / "sources").mkdir(parents=True)
        (self.stack / "resources" / "lucide-icons.json").write_text(
            json.dumps({"version": "1.95.0", "icons": ICONS})
        )
        svgs = self.repo / "svgs"
        svgs.mkdir()
        for name in ICONS:
            (svgs / f"{name}.svg").write_text("<svg/>")
        cwd = os.getcwd()
        os.chdir(self.stack)
        try:
            load_script().generate(svgs, ICONS)
        finally:
            os.chdir(cwd)

    def check(self, *flags):
        return subprocess.run(
            [sys.executable, SCRIPT, "check", *flags], cwd=self.stack, capture_output=True, text=True
        )

    def use(self, swift):
        (self.repo / "ios" / "sources" / "Use.swift").write_text(swift)

    def test_unlisted_asset_name_fails(self):
        self.use('let image = Image("lucide-tv")\n')
        result = self.check()
        self.assertEqual(result.returncode, 1)
        self.assertIn('"lucide-tv" is not in', result.stderr)

    def test_missing_and_extra_image_sets_fail(self):
        catalog = self.stack / "resources" / "Lucide.xcassets"
        (catalog / "lucide-house.imageset").rename(catalog / "lucide-tv.imageset")
        result = self.check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("lucide-house.imageset is missing", result.stderr)
        self.assertIn("lucide-tv.imageset is not in", result.stderr)

    def test_enum_behind_the_list_fails(self):
        lst = self.stack / "resources" / "lucide-icons.json"
        lst.write_text(json.dumps({"version": "1.95.0", "icons": ["chevron-right"]}))
        result = self.check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("LucideIcon.swift is stale", result.stderr)

    def test_unused_only_with_its_flag(self):
        self.use("let a = Image(lucide: .chevronRight)\n")
        self.assertEqual(self.check().returncode, 0)
        result = self.check("--unused")
        self.assertEqual(result.returncode, 1)
        self.assertIn("house in", result.stderr)
        self.assertNotIn("chevron-right in", result.stderr)


if __name__ == "__main__":
    unittest.main()
