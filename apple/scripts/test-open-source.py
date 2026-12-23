"""Exercise open-source.py: license identification, reading LicensePlist's
output, and the whole list, once with a stand-in for the tool and once with the
pinned LicensePlist over a stand-in project and checkout."""
import importlib.util
import json
import plistlib
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parent

APACHE = "Apache License\n Version 2.0, January 2004\n http://www.apache.org/licenses/"
MIT = "MIT License\n\nCopyright (c) 2026 X\n\nPermission is hereby granted, free of charge, to any person obtaining a copy of this software"
ISC = "ISC License\n\nCopyright (c) 2026 X\n\nPermission to use, copy, modify, and/or distribute this software for any\npurpose with or without fee is hereby granted"
ISC_THEN_MIT = ISC + "\n\n----------\n\n" + MIT
BSD3 = "Redistribution and use in source and binary forms, with or without modification, are permitted. Neither the name of X"
BSD2 = "Redistribution and use in source and binary forms, with or without modification, are permitted."


def load():
    spec = importlib.util.spec_from_file_location("open_source", SCRIPTS / "open-source.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def plist_output(output, packages):
    """What LicensePlist writes: an index of panes, and a pane of license text for each."""
    (output / "com.mono0926.LicensePlist").mkdir(parents=True)
    index = [{"Type": "PSGroupSpecifier", "Title": "Licenses"}]
    for name, version, *bodies in packages:
        index.append({"Type": "PSChildPaneSpecifier", "Title": f"{name} ({version})", "File": f"com.mono0926.LicensePlist/{name}"})
        pane = [{"Type": "PSGroupSpecifier", "FooterText": body} for body in bodies]
        (output / "com.mono0926.LicensePlist" / f"{name}.plist").write_bytes(plistlib.dumps({"PreferenceSpecifiers": pane}))
    (output / "com.mono0926.LicensePlist.plist").write_bytes(plistlib.dumps({"PreferenceSpecifiers": index}))


class SpdxTest(unittest.TestCase):
    def test_each_license_is_named_by_its_wording(self):
        module = load()
        for expected, text in [("Apache-2.0", APACHE), ("MIT", MIT), ("ISC", ISC), ("BSD-3-Clause", BSD3), ("BSD-2-Clause", BSD2)]:
            self.assertEqual(module.spdx("p", text), expected)

    def test_the_first_license_in_a_text_names_it(self):
        self.assertEqual(load().spdx("lucide", ISC_THEN_MIT), "ISC")

    def test_a_license_it_does_not_know_stops_the_build_naming_the_package(self):
        with self.assertRaises(SystemExit) as stopped:
            load().spdx("mystery", "All rights reserved.")
        self.assertIn("mystery", str(stopped.exception))


class CollectTest(unittest.TestCase):
    def test_a_package_is_its_name_version_and_every_text_of_its_pane_in_order(self):
        with tempfile.TemporaryDirectory() as tmp:
            plist_output(Path(tmp), [("swift-foo", "1.2.3", "first", "second"), ("odd.name", "v2", "text")])
            self.assertEqual(
                load().collect(Path(tmp)),
                [("swift-foo", "1.2.3", "first\n\nsecond"), ("odd.name", "v2", "text")],
            )


class SourcePackagesTest(unittest.TestCase):
    def test_a_build_and_an_archive_find_the_derived_datas_checkouts(self):
        with tempfile.TemporaryDirectory() as tmp:
            derived = Path(tmp) / "DerivedData" / "RabbitEars-abc"
            (derived / "SourcePackages" / "checkouts").mkdir(parents=True)
            build = derived / "Build" / "Products"
            archive = derived / "Build" / "Intermediates.noindex" / "ArchiveIntermediates" / "RabbitEars" / "BuildProductsPath"
            archive.mkdir(parents=True)
            build.mkdir(parents=True)
            for folder in (build, archive):
                self.assertEqual(load().source_packages(folder), derived / "SourcePackages")
            with self.assertRaises(SystemExit):
                load().source_packages(Path(tmp))


class ListTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        module = load()
        (self.dir / "GRDB-LICENSE").write_text(MIT)
        (self.dir / "lucide-license.txt").write_text(ISC_THEN_MIT)
        (self.dir / "grdb-source.sh").write_text("GRDB_TAG=v7.12.0\n")
        (self.dir / "lucide-icons.json").write_text(json.dumps({"version": "1.95.0", "icons": []}))
        module.GRDB_LICENSE = self.dir / "GRDB-LICENSE"
        module.LUCIDE_LICENSE = self.dir / "lucide-license.txt"
        module.GRDB_SOURCE = self.dir / "grdb-source.sh"
        module.LUCIDE_LIST = self.dir / "lucide-icons.json"
        self.module = module

    def test_the_local_packages_come_from_their_own_files_at_their_pinned_versions(self):
        grdb, lucide = self.module.local_packages()
        self.assertEqual((grdb[0], grdb[2], grdb[3]), ("GRDB.swift", "v7.12.0", MIT))
        self.assertEqual((lucide[0], lucide[2], lucide[3]), ("lucide", "1.95.0", ISC_THEN_MIT))

    def test_the_list_is_alphabetical_ignoring_case_and_names_each_license(self):
        tool = self.dir / "tool"
        fixture = self.dir / "fixture"
        plist_output(fixture, [("swift-b", "2.0.0", APACHE), ("Swift-A", "1.0.0", MIT), ("GRDB.swift", "v7.12.0", MIT), ("lucide", "1.95.0", ISC)])
        tool.write_text(
            "#!/bin/sh\nwhile [ $# -gt 0 ]; do [ \"$1\" = --output-path ] && out=$2; shift; done\n"
            f"cp -R '{fixture}' \"$out\"\n"
        )
        tool.chmod(0o755)
        out = self.dir / "out" / "open-source.json"
        self.module.write(self.dir / "App.xcodeproj", self.dir / "SourcePackages", out, tool=tool)
        self.assertEqual(
            [(p["name"], p["version"], p["license"]) for p in json.loads(out.read_text())],
            [("GRDB.swift", "v7.12.0", "MIT"), ("lucide", "1.95.0", "ISC"), ("Swift-A", "1.0.0", "MIT"), ("swift-b", "2.0.0", "Apache-2.0")],
        )
        self.assertEqual(json.loads(out.read_text())[3]["text"], APACHE)


class PinnedToolTest(unittest.TestCase):
    """The real LicensePlist, so a release that changes what it writes or reads fails here."""

    def test_a_resolved_package_is_listed_from_its_checkout_with_its_pinned_version(self):
        subprocess.run([SCRIPTS / "license-plist.sh"], check=True)
        module = load()
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            project = tmp / "App.xcodeproj"
            (project / "project.xcworkspace" / "xcshareddata" / "swiftpm").mkdir(parents=True)
            pin = {"identity": "swift-foo", "kind": "remoteSourceControl", "location": "https://github.com/apple/swift-foo", "state": {"revision": "abc", "version": "1.2.3"}}
            (project / "project.xcworkspace" / "xcshareddata" / "swiftpm" / "Package.resolved").write_text(json.dumps({"pins": [pin], "version": 3}))
            checkout = tmp / "SourcePackages" / "checkouts" / "swift-foo"
            checkout.mkdir(parents=True)
            (checkout / "LICENSE").write_text(APACHE)
            (tmp / "GRDB-LICENSE").write_text(MIT)
            (tmp / "lucide-license.txt").write_text(ISC)
            (tmp / "grdb-source.sh").write_text("GRDB_TAG=v7.12.0\n")
            (tmp / "lucide-icons.json").write_text(json.dumps({"version": "1.95.0", "icons": []}))
            module.GRDB_LICENSE, module.LUCIDE_LICENSE = tmp / "GRDB-LICENSE", tmp / "lucide-license.txt"
            module.GRDB_SOURCE, module.LUCIDE_LIST = tmp / "grdb-source.sh", tmp / "lucide-icons.json"
            out = tmp / "open-source.json"
            module.write(project, tmp / "SourcePackages", out)
            self.assertEqual(
                [(p["name"], p["version"], p["license"]) for p in json.loads(out.read_text())],
                [("GRDB.swift", "v7.12.0", "MIT"), ("lucide", "1.95.0", "ISC"), ("swift-foo", "1.2.3", "Apache-2.0")],
            )


if __name__ == "__main__":
    unittest.main()
