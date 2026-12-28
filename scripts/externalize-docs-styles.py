#!/usr/bin/env python3
"""Move generated Starlight style blocks and attributes into local stylesheets."""

from hashlib import sha256
from html import escape
from html.parser import HTMLParser
from pathlib import Path
import re
import sys


ATTRIBUTE = re.compile(
    r"""\s+([^\s=/>]+)(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+))?"""
)


class DocsStyles(HTMLParser):
    def __init__(self, source, prefix, assets):
        super().__init__(convert_charrefs=False)
        self.source = source
        self.prefix = prefix
        self.assets = assets
        self.declarations = {}
        self.line_offsets = [0] + [match.end() for match in re.finditer("\n", source)]
        self.edits = []
        self.open_style = None
        self.head_end = None

    def source_offset(self):
        line, column = self.getpos()
        return self.line_offsets[line - 1] + column

    def handle_starttag(self, tag, attrs):
        attributes = dict(attrs)
        if any(name.startswith("on") for name in attributes):
            raise ValueError(f"inline event handler on <{tag}>")
        raw = self.get_starttag_text()
        start = self.source_offset()
        if tag == "style":
            self.open_style = (start, start + len(raw), attributes.get("media"))
            return
        if "style" not in attributes:
            return
        css = (attributes["style"] or "").strip()
        if "{" in css or "}" in css:
            raise ValueError("unexpected CSS block in style attribute")
        digest = sha256(css.encode()).hexdigest()[:20]
        self.declarations[digest] = css
        tag_end = re.match(r"<[^\s/>]+", raw).end()
        new_attrs = ATTRIBUTE.sub(
            lambda attr: f' data-csp-style="{digest}"' if attr[1].lower() == "style" else attr[0],
            raw[tag_end:],
        )
        self.edits.append((start, start + len(raw), raw[:tag_end] + new_attrs))

    def handle_endtag(self, tag):
        start = self.source_offset()
        if tag == "head":
            self.head_end = start
        if tag == "style" and self.open_style:
            begin, body_start, media = self.open_style
            css = self.source[body_start:start]
            name = f"style-{sha256(css.encode()).hexdigest()[:20]}.css"
            self.assets[name] = css
            media_attr = f' media="{escape(media, quote=True)}"' if media else ""
            link = f'<link rel="stylesheet" href="{self.prefix}/{name}"{media_attr}>'
            self.edits.append((begin, self.source.index(">", start) + 1, link))
            self.open_style = None

    def render(self):
        self.feed(self.source)
        self.close()
        if self.open_style or self.head_end is None:
            raise ValueError("incomplete generated HTML document")
        if self.declarations:
            # Preserve the priority of inline declarations over ordinary selectors.
            css = "".join(
                f':is(#inline-specificity#inline-specificity,[data-csp-style="{digest}"]){{{value}}}\n'
                for digest, value in sorted(self.declarations.items())
            )
            name = f"attributes-{sha256(css.encode()).hexdigest()[:20]}.css"
            self.assets[name] = css
            self.edits.append((
                self.head_end,
                self.head_end,
                f'<link rel="stylesheet" href="{self.prefix}/{name}">',
            ))
        output = []
        position = 0
        for start, end, replacement in sorted(self.edits):
            output.extend((self.source[position:start], replacement))
            position = end
        output.append(self.source[position:])
        return "".join(output)


def main():
    docs = Path(sys.argv[1])
    prefix = "/" + "/".join(part for part in sys.argv[2].split("/") if part) + "/_astro"
    assets = {}
    pages = sorted(docs.rglob("*.html"))
    for page in pages:
        try:
            parser = DocsStyles(page.read_text(encoding="utf-8"), prefix, assets)
            page.write_text(parser.render(), encoding="utf-8")
        except ValueError as error:
            raise SystemExit(f"{page}: {error}") from error
    asset_dir = docs / "_astro"
    asset_dir.mkdir(exist_ok=True)
    for name, css in assets.items():
        (asset_dir / name).write_text(css, encoding="utf-8")
    print(f"Externalized styles across {len(pages)} docs pages into {len(assets)} local CSS files")


if __name__ == "__main__":
    main()
