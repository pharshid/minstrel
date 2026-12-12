#!/usr/bin/env python3
"""Build a deterministic UIKit guide from headings, paragraphs, lists and bold labels."""

import argparse
from pathlib import Path
import plistlib
import re


def units(text):
    """Foundation uses UTF-16 offsets even when Python counts one scalar."""
    return len(text.encode("utf-16-le")) // 2


def topic(title, lines):
    body = "\n".join(lines).strip()
    if not body:
        raise ValueError(f"Empty guide topic {title!r}")
    body = re.sub(r"^- ", "• ", body, flags=re.MULTILINE)
    parts = body.split("**")
    if len(parts) % 2 == 0:
        raise ValueError(f"Unclosed bold label in {title!r}")
    offset = 0
    bold = []
    for index, part in enumerate(parts):
        length = units(part)
        if index % 2:
            if not part.strip() or "\n" in part:
                raise ValueError(f"Invalid bold label in {title!r}")
            bold.append([offset, length])
        offset += length
    return {"title": title, "text": "".join(parts), "bold": bold}


def compile_guide(source):
    chapters = []
    seen = set()
    title = None
    lines = []
    for line in source.splitlines():
        if line.startswith("#"):
            expected = "# " if title is None else "## "
            if not line.startswith(expected) or not line[len(expected):].strip():
                raise ValueError("Expected a single title and level-two topics")
            if title is not None:
                chapters.append(topic(title, lines))
            title = line[len(expected):].strip()
            if title.casefold() in seen:
                raise ValueError(f"Duplicate guide title {title!r}")
            seen.add(title.casefold())
            lines = []
        elif title is None and line.strip():
            raise ValueError("Guide must start with its title")
        else:
            lines.append(line)
    if not chapters:
        raise ValueError("Guide needs a title, introduction and at least one topic")
    chapters.append(topic(title, lines))
    return plistlib.dumps(chapters, fmt=plistlib.FMT_BINARY, sort_keys=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    args.output.write_bytes(compile_guide(args.source.read_text(encoding="utf-8")))
