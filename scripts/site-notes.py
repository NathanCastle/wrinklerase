#!/usr/bin/env python3
"""Regenerates the Release notes section of docs/index.html from release-notes/*.md.

  scripts/site-notes.py          rewrite the section
  scripts/site-notes.py --check  exit with an error if it's out of date

Notes are flat lists of "- " items. Links, **bold**, and `code` are supported.
"""
import html
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
PAGE = ROOT / "docs/index.html"
START, END = "  <!-- release-notes:start -->\n", "  <!-- release-notes:end -->\n"


def inline(text):
    text = html.escape(text, quote=False)
    text = re.sub(r"\[([^\]]+)\]\((https?://[^)\s\"]+)\)", r'<a href="\2">\1</a>', text)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    return re.sub(r"`(.+?)`", r"<code>\1</code>", text)


def section(path):
    items = []
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if not line.strip():
            continue
        if not line.startswith("- "):
            sys.exit(f"error: {path.relative_to(ROOT)}:{number}: every line must start with \"- \"")
        items.append(f"    <li>{inline(line[2:].strip())}</li>\n")
    if not items:
        sys.exit(f"error: {path.relative_to(ROOT)} is empty")
    return f"  <h3>Version {path.stem}</h3>\n  <ul>\n{''.join(items)}  </ul>\n"


def main():
    notes = sorted(
        (ROOT / "release-notes").glob("*.md"),
        key=lambda path: [int(part) for part in path.stem.split(".")], reverse=True)
    page = PAGE.read_text(encoding="utf-8")
    if page.count(START) != 1 or page.count(END) != 1:
        sys.exit("error: docs/index.html must have one pair of release-notes markers")
    before, rest = page.split(START)
    after = rest.split(END)[1]
    updated = before + START + "".join(map(section, notes)) + END + after
    if "--check" in sys.argv[1:]:
        if updated != page:
            sys.exit("error: the site's release notes are out of date. Run scripts/site-notes.py.")
    else:
        PAGE.write_text(updated, encoding="utf-8")


main()
