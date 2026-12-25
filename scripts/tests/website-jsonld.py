#!/usr/bin/env python3
"""Check that each published landing page contains parseable JSON-LD."""

import json
from html.parser import HTMLParser
from pathlib import Path


class JsonLdParser(HTMLParser):
    def __init__(self):
        super().__init__()
        self.blocks = []
        self.content = None

    def handle_starttag(self, tag, attrs):
        if tag == "script" and dict(attrs).get("type") == "application/ld+json":
            self.content = []

    def handle_data(self, data):
        if self.content is not None:
            self.content.append(data)

    def handle_endtag(self, tag):
        if tag == "script" and self.content is not None:
            self.blocks.append("".join(self.content))
            self.content = None


def reject_constant(value):
    raise ValueError(f"unexpected JSON constant {value}")


website = Path(__file__).resolve().parents[2] / "website"
for page in ("index.html", "download.html", "privacy.html"):
    parser = JsonLdParser()
    parser.feed((website / page).read_text(encoding="utf-8"))
    parser.close()
    if parser.content is not None or not parser.blocks:
        raise SystemExit(f"{page}: missing or unclosed JSON-LD script")
    for block in parser.blocks:
        try:
            json.loads(block, parse_constant=reject_constant)
        except ValueError as error:
            raise SystemExit(f"{page}: invalid JSON-LD: {error}") from error
    print(f"{page}: {len(parser.blocks)} JSON-LD block(s) passed")
