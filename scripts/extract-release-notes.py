#!/usr/bin/env python3
"""Extract exactly one version's changelog section for a GitHub Release."""

from __future__ import annotations

import pathlib
import re
import sys


VERSION_HEADING = re.compile(r"^## v(\d+\.\d+\.\d+)(?:\s|$)")
VERSION_PATTERN = re.compile(r"\d+\.\d+\.\d+")


def main() -> int:
    if len(sys.argv) != 4:
        print(
            "Usage: extract-release-notes.py VERSION README.md OUTPUT.md",
            file=sys.stderr,
        )
        return 2

    version, source_name, output_name = sys.argv[1:]
    if not VERSION_PATTERN.fullmatch(version):
        raise SystemExit(f"Invalid release version: {version!r}")

    source = pathlib.Path(source_name)
    output = pathlib.Path(output_name)
    lines = source.read_text(encoding="utf-8").splitlines()

    matches = [
        index
        for index, line in enumerate(lines)
        if (match := VERSION_HEADING.match(line)) and match.group(1) == version
    ]
    if len(matches) != 1:
        raise SystemExit(
            f"Expected exactly one '## v{version}' section in {source}; "
            f"found {len(matches)}"
        )

    start = matches[0]
    end = len(lines)
    for index in range(start + 1, len(lines)):
        if VERSION_HEADING.match(lines[index]):
            end = index
            break

    section = "\n".join(lines[start:end]).strip()
    if not section:
        raise SystemExit(f"Release notes for v{version} are empty")

    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(section + "\n", encoding="utf-8")
    print(f"Generated {output} from README section v{version} ({len(section)} chars)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
