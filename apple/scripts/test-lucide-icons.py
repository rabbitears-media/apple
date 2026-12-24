"""Exercise lucide-icons.py check, run from apple/ as make lint runs it, in a
throwaway repository whose output generate wrote from stand-in SVGs."""
import importlib.util
import json
import os
import re
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parent / "lucide-icons.py"
ICONS = ["chevron-right", "house", "play", "play:filled"]


def load_script():
    spec = importlib.util.spec_from_file_location("lucide_icons", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def svg(*shapes):
    return (
        '<!-- @license lucide-static v1.95.0 - ISC -->\n<svg\n  xmlns="http://www.w3.org/2000/svg"\n'
        '  viewBox="0 0 24 24"\n  fill="none"\n  stroke="currentColor"\n>\n'
        + "".join(f"  {shape}\n" for shape in shapes)
        + "</svg>\n"
    )


def drawn(text):
    """The shape elements outside any mask, one per line."""
    outside = re.sub(r"<mask.*?</mask>", "", text, flags=re.S)
    return [line.strip() for line in outside.splitlines() if re.match(r"\s*<(path|circle|rect|polygon|line)\b", line)]


class FormTest(unittest.TestCase):
    LOCK = svg('<rect width="18" height="11" x="3" y="11" rx="2" ry="2" />', '<path d="M7 11V7a5 5 0 0 1 10 0v4" />')
    SKIP = svg('<polygon points="5 4 15 12 5 20 5 4" />', '<line x1="19" x2="19" y1="5" y2="19" />')
    CONTRAST = svg('<circle cx="12" cy="12" r="10" />', '<path d="M12 18a6 6 0 0 0 0-12z" />')
    TICK = svg('<circle cx="12" cy="12" r="10" />', '<path d="m9 12 2 2 4-4" />')

    def form(self, text, filled=False, mirrored=False):
        return load_script().form_svg(text, filled, mirrored)

    def test_plain_form_is_the_source(self):
        self.assertEqual(self.form(self.LOCK), self.LOCK)

    def test_filled_fills_closed_shapes_and_leaves_open_ones_stroked(self):
        body, shackle = drawn(self.form(self.LOCK, filled=True))
        self.assertIn('fill="currentColor"', body)
        self.assertNotIn("fill=", shackle)
        polygon, line = drawn(self.form(self.SKIP, filled=True))
        self.assertIn('fill="currentColor"', polygon)
        self.assertNotIn("fill=", line)

    def test_filled_keeps_the_stroke_and_the_header(self):
        text = self.form(self.LOCK, filled=True)
        self.assertTrue(text.startswith("<!-- @license lucide-static v1.95.0 - ISC -->\n<svg"))
        self.assertIn('stroke="currentColor"', text)

    def test_filled_leaves_the_outline_that_encloses_another_closed_shape(self):
        circle, half = drawn(self.form(self.CONTRAST, filled=True))
        self.assertNotIn("fill=", circle)
        self.assertIn('fill="currentColor"', half)

    def test_filled_cuts_an_open_shape_out_of_the_shape_around_it(self):
        text = self.form(self.TICK, filled=True)
        self.assertIn('<mask id="knockout-0"', text)
        mask = text[text.index("<mask") : text.index("</mask>")]
        self.assertIn('<path d="m9 12 2 2 4-4" stroke="black" />', mask)
        (disc,) = drawn(text)
        self.assertIn("<circle", disc)
        self.assertIn('mask="url(#knockout-0)"', disc)
        self.assertIn('fill="currentColor"', disc)
        self.assertEqual(text.count("m9 12 2 2 4-4"), 1)

    def test_mirrored_flips_the_drawing_about_x_12(self):
        text = self.form(self.CONTRAST, mirrored=True)
        self.assertIn('<g transform="matrix(-1 0 0 1 24 0)">', text)
        inside = text[text.index("<g ") : text.index("</g>")]
        self.assertIn("<circle", inside)
        self.assertIn("<path", inside)
        self.assertNotIn("<g", self.form(self.CONTRAST))

    def test_filled_and_mirrored_combine(self):
        text = self.form(self.CONTRAST, filled=True, mirrored=True)
        inside = text[text.index("<g ") : text.index("</g>")]
        self.assertIn('fill="currentColor"', inside)

    def pie(self, step):
        return load_script().form_svg(self.RING, False, False, step)

    RING = svg('<circle cx="12" cy="12" r="10" />')

    def test_pie_keeps_the_ring_and_adds_an_unstroked_wedge(self):
        ring, wedge = drawn(self.pie(40))
        self.assertEqual(ring, '<circle cx="12" cy="12" r="10" />')
        self.assertEqual(
            wedge, '<path d="M12 12L17.878 20.090A10 10 0 1 1 12 2Z" fill="currentColor" stroke="none" />'
        )

    def test_pie_clears_clockwise_from_twelve_and_takes_the_short_arc_from_half(self):
        def d(step):
            return drawn(self.pie(step))[1].split('"')[1]

        self.assertEqual(d(5), "M12 12L15.090 2.489A10 10 0 1 1 12 2Z")
        self.assertEqual(d(25), "M12 12L22.000 12.000A10 10 0 1 1 12 2Z")
        self.assertEqual(d(50), "M12 12L12.000 22.000A10 10 0 0 1 12 2Z")
        self.assertEqual(d(75), "M12 12L2.000 12.000A10 10 0 0 1 12 2Z")
        self.assertEqual(d(95), "M12 12L8.910 2.489A10 10 0 0 1 12 2Z")

    def test_pie_keeps_the_header(self):
        self.assertTrue(self.pie(5).startswith("<!-- @license lucide-static v1.95.0 - ISC -->\n<svg"))

    def test_entries_name_their_forms(self):
        script = load_script()
        self.assertEqual(script.parse("play"), ("play", False, False, None))
        self.assertEqual(script.parse("play:filled"), ("play", True, False, None))
        self.assertEqual(script.parse("contrast:filled:mirrored"), ("contrast", True, True, None))
        self.assertEqual(script.parse("circle:pie-5"), ("circle", False, False, 5))
        self.assertEqual(script.parse("circle:pie-95"), ("circle", False, False, 95))
        self.assertEqual(script.asset_name("circle:pie-45"), "circle-pie-45")
        self.assertEqual(script.asset_name("play"), "play")
        self.assertEqual(script.asset_name("play:filled"), "play-filled")
        self.assertEqual(script.asset_name("contrast:filled:mirrored"), "contrast-filled-mirrored")
        for entry in (
            "play:solid", "contrast:mirrored:filled", "play:filled:filled", "circle:pie-0", "circle:pie-100",
            "circle:pie-7", "circle:pie-05", "circle:filled:pie-5", "circle:pie-5:pie-10",
        ):
            with self.subTest(entry), self.assertRaises(ValueError):
                script.parse(entry)

    def test_swift_names_escape_keywords_and_join_forms(self):
        source = load_script().swift_source(["circle:pie-5", "contrast:filled:mirrored", "repeat", "repeat-1", "x"])
        self.assertIn('case circlePie5 = "lucide-circle-pie-5"', source)
        self.assertIn('case contrastFilledMirrored = "lucide-contrast-filled-mirrored"', source)
        self.assertIn('case `repeat` = "lucide-repeat"', source)
        self.assertIn('case repeat1 = "lucide-repeat-1"', source)
        self.assertIn('// swiftlint:disable:next identifier_name\n    case x = "lucide-x"', source)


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
        for name in {entry.split(":")[0] for entry in ICONS}:
            (svgs / f"{name}.svg").write_text(svg('<polygon points="6 3 20 12 6 21" />'))
        cwd = os.getcwd()
        os.chdir(self.stack)
        try:
            load_script().generate(svgs, ICONS, "ISC License\n")
        finally:
            os.chdir(cwd)

    def check(self, *flags):
        return subprocess.run(
            [sys.executable, SCRIPT, "check", *flags], cwd=self.stack, capture_output=True, text=True
        )

    def use(self, swift):
        (self.repo / "ios" / "sources" / "Use.swift").write_text(swift)

    def test_a_missing_license_fails(self):
        (self.stack / "resources" / "lucide-license.txt").unlink()
        result = self.check()
        self.assertEqual(result.returncode, 1)
        self.assertIn("lucide-license.txt is missing", result.stderr)

    def test_the_license_is_written_beside_the_icons(self):
        self.assertEqual((self.stack / "resources" / "lucide-license.txt").read_text(), "ISC License\n")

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
        self.use("let a = Image(lucide: .chevronRight)\nlet b = LucideIcon.play\nlet c: LucideIcon = .playFilled\n")
        self.assertEqual(self.check().returncode, 0)
        result = self.check("--unused")
        self.assertEqual(result.returncode, 1)
        self.assertIn("house in", result.stderr)
        self.assertNotIn("chevron-right in", result.stderr)
        self.assertNotIn("play in", result.stderr)
        self.assertNotIn("play:filled in", result.stderr)

    def test_a_form_is_used_on_its_own(self):
        self.use("let a = Image(lucide: .play)\nlet b = Image(lucide: .chevronRight)\nlet c = Image(lucide: .house)\n")
        result = self.check("--unused")
        self.assertEqual(result.returncode, 1)
        self.assertIn("play:filled in", result.stderr)

    def test_a_case_named_outside_lucide_code_is_not_a_use(self):
        self.use("let a = Image(lucide: .chevronRight)\nlet b = Image(lucide: .house)\nlet c = Image(lucide: .play)\n")
        (self.repo / "ios" / "sources" / "Other.swift").write_text("enum Kind { case playFilled }\nlet k = Kind.playFilled\n")
        self.assertIn("play:filled in", self.check("--unused").stderr)

    def test_unlisted_form_asset_name_fails(self):
        self.use('let image = Image("lucide-house-filled")\n')
        self.assertIn('"lucide-house-filled" is not in', self.check().stderr)

    def test_generated_form_assets_carry_the_form(self):
        catalog = self.stack / "resources" / "Lucide.xcassets" / "lucide-play-filled.imageset"
        self.assertIn('fill="currentColor"', (catalog / "play-filled.svg").read_text())
        self.assertNotIn("fill=", (self.stack / "resources" / "Lucide.xcassets" / "lucide-play.imageset" / "play.svg").read_text().split("<svg", 1)[1].replace('fill="none"', ""))


if __name__ == "__main__":
    unittest.main()
