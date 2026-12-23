#!/usr/bin/env python3
"""Writes an app's open-source.json: every third-party package the app ships,
alphabetical, each with its version, SPDX license identifier and license text.

Run by the app's build phase. LicensePlist, pinned by license-plist.sh, lists
the Swift packages the project resolved from their checkouts, offline; GRDB
(a local package) and Lucide (icons) are added from their own license files.
A license no fingerprint below names fails the build."""
import argparse
import json
import plistlib
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TOOL = ROOT / "build" / "license-plist" / "license-plist"
GRDB_SOURCE = ROOT / "apple" / "scripts" / "grdb-source.sh"
GRDB_LICENSE = ROOT / "build" / "grdb" / "LICENSE"
LUCIDE_LIST = ROOT / "apple" / "resources" / "lucide-icons.json"
LUCIDE_LICENSE = ROOT / "apple" / "resources" / "lucide-license.txt"

# A license is the one whose wording comes first in its text; of those that begin together, the earlier here.
FINGERPRINTS = {
    "Apache-2.0": r"Apache License\s+Version 2\.0",
    "MIT": r"Permission is hereby granted, free of charge, to any person obtaining a copy",
    "ISC": r"Permission to use, copy, modify, and/or distribute this software for any\s+purpose with or without fee",
    "BSD-3-Clause": r"Redistribution and use in source and binary forms.*?Neither the name",
    "BSD-2-Clause": r"Redistribution and use in source and binary forms",
}


def spdx(name, text):
    found = [
        (m.start(), rank, license_id)
        for rank, (license_id, pattern) in enumerate(FINGERPRINTS.items())
        if (m := re.search(pattern, text, re.S))
    ]
    if not found:
        sys.exit(f"open-source: the license of {name} is not one open-source.py knows; add its fingerprint")
    return min(found)[2]


def local_packages():
    """GRDB and Lucide, which no resolved package pin names."""
    grdb = re.search(r"^GRDB_TAG=(\S+)", GRDB_SOURCE.read_text(), re.M)[1]
    return [
        ("GRDB.swift", "https://github.com/groue/GRDB.swift", grdb, GRDB_LICENSE.read_text()),
        ("lucide", "https://lucide.dev", json.loads(LUCIDE_LIST.read_text())["version"], LUCIDE_LICENSE.read_text()),
    ]


def config(packages):
    """LicensePlist's config, JSON being YAML."""
    entries = [
        {"name": name, "source": source, "version": version, "body": text} for name, source, version, text in packages
    ]
    return json.dumps({"manual": entries})


def collect(output):
    """The packages LicensePlist wrote under `output`: (name, version, text) each."""
    index = plistlib.loads((output / "com.mono0926.LicensePlist.plist").read_bytes())
    found = []
    for item in index["PreferenceSpecifiers"]:
        if item.get("Type") != "PSChildPaneSpecifier":
            continue
        name, version = re.fullmatch(r"(.*) \((.*)\)", item["Title"]).groups()
        pane = plistlib.loads((output / f"{item['File']}.plist").read_bytes())
        text = "\n\n".join(s["FooterText"] for s in pane["PreferenceSpecifiers"] if s.get("FooterText"))
        found.append((name, version, text))
    return found


def source_packages(build_dir):
    """The SourcePackages folder of the derived data `build_dir` lies in, for a build or an archive."""
    for folder in [build_dir, *build_dir.parents]:
        if (folder / "SourcePackages" / "checkouts").is_dir():
            return folder / "SourcePackages"
    sys.exit(f"open-source: no SourcePackages above {build_dir}")


def write(project, sources, out, tool=TOOL):
    if not Path(tool).exists():
        sys.exit(f"open-source: {tool} is missing; run make deps")
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        (tmp / "config.yml").write_text(config(local_packages()))
        subprocess.run(
            [
                tool, "--xcodeproj-path", project, "--package-sources-path", sources, "--config-path", tmp / "config.yml",
                "--output-path", tmp / "out", "--add-version-numbers", "--force", "--sandbox-mode",
                "--fail-if-missing-license", "--silence-mode",
            ],
            check=True, cwd=tmp, stdout=subprocess.DEVNULL,
        )
        packages = [
            {"name": name, "version": version, "license": spdx(name, text), "text": text}
            for name, version, text in collect(tmp / "out")
        ]
    packages.sort(key=lambda p: (p["name"].casefold(), p["version"]))
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(packages, indent=2, ensure_ascii=False) + "\n")


def main(args):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", type=Path, required=True, help="the app's .xcodeproj")
    parser.add_argument("--build-dir", type=Path, required=True, help="Xcode's BUILD_DIR")
    parser.add_argument("--out", type=Path, required=True)
    parsed = parser.parse_args(args)
    write(parsed.project, source_packages(parsed.build_dir), parsed.out)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
