#!/usr/bin/env python3
"""Check that every document carries both its languages, in full.

The convention is one file holding both: English first, then a `## 中文` section with the same
structure. A translated *file* beside the original drifts from it, and a summary section
cannot say what the document says — so this checks for a real translation, not a placeholder.

    python3 scripts/verify-bilingual.py [path ...]

Exit status: 0 every document has a complete second language, 1 otherwise.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MARKER = re.compile(r"^## 中文\s*$", re.M)
HEADING = re.compile(r"^(#{1,4}) (.+)$", re.M)

failures: list[str] = []
passes = 0


def check(name: str, ok: bool, detail: str = "") -> None:
    global passes
    if ok:
        passes += 1
        print(f"ok   {name}")
    else:
        failures.append(name)
        print(f"FAIL {name}" + (f"\n     {detail}" if detail else ""))


def documents() -> list[Path]:
    # AGENTS.md is an operating agreement, not a reader-facing document; the convention
    # applies to what a reader opens.
    return sorted(
        p for p in list((ROOT / "docs").glob("*.md")) + [ROOT / "README.md"]
        if p.exists()
    )


def split(text: str) -> tuple[str, str] | None:
    m = MARKER.search(text)
    if not m:
        return None
    return text[: m.start()], text[m.end():]


def test_each_document_has_a_chinese_section() -> None:
    missing = [p.name for p in documents() if split(p.read_text(encoding="utf-8")) is None]
    check("every document carries a 中文 section", not missing, ", ".join(missing))


def test_the_section_is_not_a_placeholder() -> None:
    """A stub is worse than an absence: it looks translated in a diff and reads as nothing."""
    stubs = []
    for p in documents():
        text = p.read_text(encoding="utf-8")
        parts = split(text)
        if parts is None:
            continue
        body = parts[1].strip()
        if not body or "待补" in body or len(body) < 200:
            stubs.append(p.name)
    check("the 中文 section is real prose, not a placeholder", not stubs, ", ".join(stubs))


def test_structure_matches() -> None:
    """Same number of sections, so a reader moving between languages lands in the same place."""
    mismatched = []
    for p in documents():
        parts = split(p.read_text(encoding="utf-8"))
        if parts is None:
            continue
        en, zh = parts
        # Heading counts below the language marker; the marker itself is not a section.
        # The marker `## 中文` is not a section of either language.
        n_en = len(HEADING.findall(en))
        n_zh = len(HEADING.findall(zh))
        if n_en != n_zh:
            mismatched.append(f"{p.name}: {n_en} vs {n_zh}")
    check("both languages have the same number of sections", not mismatched, "; ".join(mismatched))


def test_language_link_points_at_the_section() -> None:
    """The top link must reach the section in this file, not a second file that does not exist."""
    broken = []
    for p in documents():
        text = p.read_text(encoding="utf-8")
        if "## 中文" not in text:
            continue
        m = re.search(r"\[中文\]\(([^)]+)\)", text)
        if m and m.group(1) != "#中文":
            broken.append(f"{p.name} -> {m.group(1)}")
    check("the language link points at #中文", not broken, ", ".join(broken))


def test_no_second_language_file() -> None:
    """A `*.zh.md` beside the original is the arrangement this convention replaced."""
    stray = [p.name for p in (ROOT / "docs").glob("*.zh.md")]
    check("no separate translated files", not stray, ", ".join(stray))


def test_links_resolve() -> None:
    broken = []
    for p in documents():
        for m in re.finditer(r"\]\(([A-Za-z0-9_./-]+\.md)(?:#[^)]*)?\)", p.read_text(encoding="utf-8")):
            target = (p.parent / m.group(1)).resolve()
            if not target.exists():
                broken.append(f"{p.name} -> {m.group(1)}")
    check("every relative markdown link resolves", not broken, ", ".join(broken))


def main() -> int:
    tests = [v for k, v in sorted(globals().items()) if k.startswith("test_")]
    for t in tests:
        t()
    print(f"\npassed: {passes}  failed: {len(failures)}")
    if failures:
        print("\nfailures:")
        for f in failures:
            print(f"  {f}")
    return 0 if not failures else 1


if __name__ == "__main__":
    sys.exit(main())
