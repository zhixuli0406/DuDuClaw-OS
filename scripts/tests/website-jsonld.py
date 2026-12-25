#!/usr/bin/env python3
"""Single-source-of-truth validator for landing HTML5 SEO metadata, JSON-LD 1.1, and RFC 9309 robots.txt."""

import argparse
import json
import re
import sys
from html.parser import HTMLParser
from pathlib import Path

EXPECTED_ORG_ID = "https://www.dudustudio.monster/#organization"
EXPECTED_SOFTWARE_ID = "https://os.duduclaw.dudustudio.monster/#software"
EXPECTED_ORG_NAME = "Dudu Technology Ltd."
EXPECTED_ORG_URL = "https://www.dudustudio.monster/"
EXPECTED_LEGAL_NAME = "\u561f\u561f\u6578\u4f4d\u79d1\u6280\u6709\u9650\u516c\u53f8"
EXPECTED_TAX_ID = "94139082"
EXPECTED_ADDRESS = {
    "@type": "PostalAddress",
    "streetAddress": "\u4e00\u5fc3\u4e8c\u8def42\u865f3\u6a13",
    "addressLocality": "\u9ad8\u96c4\u5e02\u524d\u93ae\u5340",
    "postalCode": "806002",
    "addressCountry": "TW",
}
APPROVED_LANDING_DESCRIPTION = (
    "DuDuClaw OS \u662f\u561f\u561f\u6578\u4f4d\u79d1\u6280\u958b\u767c\u7684"
    "\u4f01\u696d\u4e3b\u6b0a AI \u4f5c\u696d\u7cfb\u7d71\u8207\u5c08\u7528\u503c\u73ed\u6a5f\uff0c"
    "\u63a1\u6838\u5fc3\u9694\u96e2\u8207 A/B \u552f\u8b80\u6839\u7cfb\u7d71\u3002"
    "\u73fe\u884c\u516c\u958b\u7248\u70ba v0.6.0 (pre-GA)\uff0c"
    "\u76ee\u6a19\u789f WIC \u5df2\u65bc QEMU OVMF \u9a57\u8b49\uff1b"
    "v1.0.0 GA \u5019\u9078\u7248\u5df2\u904e\u9694\u96e2 swtpm \u9a57\u6536\uff0c"
    "\u6cd5\u52d9\u8cc7\u5b89\u6536\u6582\u4e2d\uff0c\u5f85\u5be6\u9ad4\u6a5f\u8986\u6838\u3002"
)
REQUIRED_ROBOTS_AGENTS = (
    "*",
    "ChatGPT-User",
    "Perplexity-User",
    "Applebot-Extended",
)
REQUIRED_SITEMAPS = (
    "https://os.duduclaw.dudustudio.monster/sitemap.xml",
    "https://os.duduclaw.dudustudio.monster/docs/sitemap-index.xml",
)
MAX_HOME_META_DESC_LEN = 155

RE_SCHEMA_PREFIX = re.compile(r"^(?:https?://schema\.org/|schema:)", re.IGNORECASE)
RE_RFC9309_LINE_BREAK = re.compile(r"\r\n|[\r\n]")
ALLOWED_SCHEMA_ORG_CONTEXTS = frozenset(("https://schema.org", "http://schema.org"))
WHATWG_ASCII_WHITESPACE = frozenset(("\t", "\n", "\f", "\r", " "))
HEAD_TEXT_CONTAINERS = frozenset(("title", "style", "script", "noscript", "noframes"))
ALLOWED_IN_HEAD_ELEMENTS = frozenset(
    (
        "base",
        "basefont",
        "bgsound",
        "link",
        "meta",
        "title",
        "noscript",
        "noframes",
        "style",
        "script",
        "template",
    )
)


class ValidationError(ValueError):
    """Raised when a landing page or robots.txt contract invariant is violated."""


class LandingHtmlParser(HTMLParser):
    """HTML5-aware parser enforcing strict in-head boundaries, RCDATA/rawtext, template skipping, and WHATWG entities."""

    CDATA_CONTENT_ELEMENTS = (
        "script",
        "style",
        "title",
        "textarea",
        "xmp",
        "iframe",
        "noembed",
        "noframes",
        "noscript",
    )

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.jsonld_blocks = []
        self._jsonld_buf = None
        self._in_head = False
        self._head_closed = False
        self.saw_explicit_head_open = False
        self.saw_explicit_head_close = False
        self._template_depth = 0
        self._head_text_container_depth = 0
        self.head_meta_descriptions = {
            "description": [],
            "og:description": [],
            "twitter:description": [],
        }

    def handle_starttag(self, tag, attrs):
        lower_tag = tag.lower()
        if lower_tag == "template":
            self._template_depth += 1
            return
        if self._template_depth > 0:
            return
        if lower_tag == "head":
            if not self._head_closed:
                self._in_head = True
                self.saw_explicit_head_open = True
            return

        if self._in_head and lower_tag not in ALLOWED_IN_HEAD_ELEMENTS:
            self._in_head = False
            self._head_closed = True
            self._head_text_container_depth = 0

        if self._in_head and lower_tag in HEAD_TEXT_CONTAINERS:
            self._head_text_container_depth += 1

        raw_attrs = {}
        for key, value in attrs:
            lower_key = key.lower()
            if lower_key not in raw_attrs:
                raw_attrs[lower_key] = value

        if lower_tag == "script":
            media_type = (raw_attrs.get("type") or "").split(";", 1)[0].strip().lower()
            if media_type == "application/ld+json":
                self._jsonld_buf = []
        elif lower_tag == "meta" and self._in_head:
            name = (raw_attrs.get("name") or "").strip().lower()
            prop = (raw_attrs.get("property") or "").strip().lower()
            content = raw_attrs.get("content") if "content" in raw_attrs else None
            if name == "description":
                self.head_meta_descriptions["description"].append(content)
            if prop == "og:description":
                self.head_meta_descriptions["og:description"].append(content)
            if name == "twitter:description":
                self.head_meta_descriptions["twitter:description"].append(content)

    def handle_data(self, data):
        if self._jsonld_buf is not None:
            self._jsonld_buf.append(data)
            return
        if (
            self._in_head
            and self._template_depth == 0
            and self._head_text_container_depth == 0
            and any(ch not in WHATWG_ASCII_WHITESPACE for ch in data)
        ):
            self._in_head = False
            self._head_closed = True

    def handle_endtag(self, tag):
        lower_tag = tag.lower()
        if lower_tag == "template" and self._template_depth > 0:
            self._template_depth -= 1
            return
        if self._template_depth > 0:
            return
        if lower_tag == "head":
            self._in_head = False
            self._head_closed = True
            self._head_text_container_depth = 0
            self.saw_explicit_head_close = True
            return
        if lower_tag in HEAD_TEXT_CONTAINERS and self._head_text_container_depth > 0:
            self._head_text_container_depth -= 1
        if lower_tag == "script" and self._jsonld_buf is not None:
            self.jsonld_blocks.append("".join(self._jsonld_buf))
            self._jsonld_buf = None


def reject_constant(value):
    raise ValueError(f"unexpected JSON constant {value}")


def parse_landing_html(html_text, page):
    parser = LandingHtmlParser()
    parser.feed(html_text)
    parser.close()
    if not parser.saw_explicit_head_open or not parser.saw_explicit_head_close:
        raise ValidationError(f"{page}: missing explicit <head>...</head> boundaries")
    if parser._jsonld_buf is not None or not parser.jsonld_blocks:
        raise ValidationError(f"{page}: missing or unclosed JSON-LD script")

    parsed_blocks = []
    for raw_block in parser.jsonld_blocks:
        try:
            parsed = json.loads(raw_block, parse_constant=reject_constant)
        except ValueError as error:
            raise ValidationError(f"{page}: invalid JSON-LD: {error}") from error
        parsed_blocks.append(parsed)
    return parsed_blocks, parser.head_meta_descriptions


def is_strict_schema_org_context(ctx):
    return isinstance(ctx, str) and ctx.strip().rstrip("/").lower() in ALLOWED_SCHEMA_ORG_CONTEXTS


def validate_nested_contexts(page, node):
    if isinstance(node, list):
        for item in node:
            validate_nested_contexts(page, item)
    elif isinstance(node, dict):
        if "@context" in node and not is_strict_schema_org_context(node["@context"]):
            raise ValidationError(
                f"{page}: nested JSON-LD @context must be an explicit Schema.org string, got {node['@context']!r}"
            )
        for key, value in node.items():
            if key == "@context":
                continue
            validate_nested_contexts(page, value)


def validate_schema_org_context(page, data):
    top_docs = data if isinstance(data, list) else [data]
    if not top_docs:
        raise ValidationError(f"{page}: empty top-level JSON-LD document")
    for doc in top_docs:
        if not isinstance(doc, dict) or not is_strict_schema_org_context(doc.get("@context")):
            raise ValidationError(
                f"{page}: top-level JSON-LD @context must be an explicit Schema.org string"
            )
        validate_nested_contexts(page, doc)


def normalize_schema_term(raw_term):
    if not isinstance(raw_term, str):
        return ""
    return RE_SCHEMA_PREFIX.sub("", raw_term.strip()).strip()


def has_schema_type(node, expected_type):
    node_type = node.get("@type")
    if isinstance(node_type, str):
        return normalize_schema_term(node_type) == expected_type
    if isinstance(node_type, list):
        return any(normalize_schema_term(t) == expected_type for t in node_type)
    return False


def extract_availability_tokens(raw_val):
    if isinstance(raw_val, str):
        yield raw_val
    elif isinstance(raw_val, dict):
        for key in ("@id", "@value"):
            val = raw_val.get(key)
            if isinstance(val, str):
                yield val
        for container_key in ("@set", "@list"):
            if container_key in raw_val:
                yield from extract_availability_tokens(raw_val[container_key])
    elif isinstance(raw_val, list):
        for item in raw_val:
            yield from extract_availability_tokens(item)


def walk_availability_values(node, in_offers=False):
    if isinstance(node, list):
        for item in node:
            yield from walk_availability_values(item, in_offers=in_offers)
    elif isinstance(node, dict):
        availability_entries = [
            value for key, value in node.items() if normalize_schema_term(key) == "availability"
        ]
        is_offer = (
            in_offers
            or has_schema_type(node, "Offer")
            or has_schema_type(node, "AggregateOffer")
            or bool(availability_entries)
        )
        if is_offer:
            for value in availability_entries:
                yield value
        for key, value in node.items():
            if normalize_schema_term(key) == "offers":
                next_in_offers = True
            elif key in ("@set", "@list"):
                next_in_offers = in_offers
            else:
                next_in_offers = False
            yield from walk_availability_values(value, in_offers=next_in_offers)


def validate_no_preorder_offers(page, data):
    for raw_availability in walk_availability_values(data):
        for raw_token in extract_availability_tokens(raw_availability):
            normalized = normalize_schema_term(raw_token).lower()
            if normalized == "preorder":
                raise ValidationError(
                    f"{page}: disallowed PreOrder offer availability enum: {raw_token!r}"
                )


def validate_organization(graph, page):
    org_nodes = [node for node in graph if has_schema_type(node, "Organization")]
    if len(org_nodes) != 1:
        raise ValidationError(
            f"{page}: expected exactly 1 Organization in @graph, found {len(org_nodes)}"
        )

    org = org_nodes[0]
    if org.get("@id") != EXPECTED_ORG_ID:
        raise ValidationError(f"{page}: Organization.@id mismatch: {org.get('@id')!r}")
    if org.get("name") != EXPECTED_ORG_NAME:
        raise ValidationError(f"{page}: Organization.name mismatch: {org.get('name')!r}")
    if org.get("alternateName") != EXPECTED_LEGAL_NAME:
        raise ValidationError(
            f"{page}: Organization.alternateName mismatch: {org.get('alternateName')!r}"
        )
    if org.get("legalName") != EXPECTED_LEGAL_NAME:
        raise ValidationError(
            f"{page}: Organization.legalName mismatch: {org.get('legalName')!r}"
        )
    if org.get("taxID") != EXPECTED_TAX_ID:
        raise ValidationError(f"{page}: Organization.taxID mismatch: {org.get('taxID')!r}")
    if org.get("url") != EXPECTED_ORG_URL:
        raise ValidationError(f"{page}: Organization.url mismatch: {org.get('url')!r}")

    address = org.get("address")
    if not isinstance(address, dict):
        raise ValidationError(f"{page}: Organization.address must be a PostalAddress object")
    for field, expected in EXPECTED_ADDRESS.items():
        if address.get(field) != expected:
            raise ValidationError(
                f"{page}: Organization.address.{field} mismatch: {address.get(field)!r}"
            )


def validate_home_jsonld(parsed_blocks):
    graph_blocks = [
        block
        for block in parsed_blocks
        if isinstance(block, dict) and isinstance(block.get("@graph"), list)
    ]
    if len(graph_blocks) != 1:
        raise ValidationError(
            f"index.html: expected exactly 1 JSON-LD block with @graph, found {len(graph_blocks)}"
        )

    graph = [node for node in graph_blocks[0]["@graph"] if isinstance(node, dict)]
    validate_organization(graph, "index.html")

    sw_nodes = [node for node in graph if has_schema_type(node, "SoftwareApplication")]
    if len(sw_nodes) != 1:
        raise ValidationError(
            f"index.html: expected exactly 1 SoftwareApplication in @graph, found {len(sw_nodes)}"
        )

    software = sw_nodes[0]
    if software.get("@id") != EXPECTED_SOFTWARE_ID:
        raise ValidationError(
            f"index.html: SoftwareApplication.@id mismatch: {software.get('@id')!r}"
        )
    publisher = software.get("publisher")
    if not isinstance(publisher, dict) or publisher.get("@id") != EXPECTED_ORG_ID:
        raise ValidationError(
            f"index.html: SoftwareApplication.publisher must reference {EXPECTED_ORG_ID!r}"
        )


def extract_and_validate_head_descriptions(html_text, page="index.html", max_code_points=MAX_HOME_META_DESC_LEN):
    """Extraction and length layer: enforces strict <head> multiplicity, WHATWG entity decoding, and <=155 code points."""
    parser = LandingHtmlParser()
    parser.feed(html_text)
    parser.close()
    if not parser.saw_explicit_head_open or not parser.saw_explicit_head_close:
        raise ValidationError(f"{page}: missing explicit <head>...</head> boundaries")

    values = {}
    code_points = {}
    for label in ("description", "og:description", "twitter:description"):
        entries = parser.head_meta_descriptions.get(label, [])
        if len(entries) != 1:
            raise ValidationError(
                f"{page}: expected exactly 1 <head> meta {label}, found {len(entries)}"
            )
        raw_value = entries[0]
        if raw_value is None:
            raise ValidationError(f"{page}: meta {label} is missing content attribute")
        if not raw_value.strip():
            raise ValidationError(f"{page}: empty {label}")
        length = len(raw_value)
        if length > max_code_points:
            raise ValidationError(
                f"{page}: {label} length {length} exceeds {max_code_points}"
            )
        values[label] = raw_value
        code_points[label] = length
    return {"values": values, "code_points": code_points}


def validate_approved_landing_descriptions(descriptions, page="index.html"):
    """Copy-approval layer: enforces exact match against the single approved landing description."""
    for label in ("description", "og:description", "twitter:description"):
        actual = descriptions.get(label)
        if actual != APPROVED_LANDING_DESCRIPTION:
            raise ValidationError(
                f"{page}: {label} does not match the approved landing description"
            )


def parse_robots_txt(robots_text):
    """Parse robots.txt groups and sitemaps according to RFC 9309 section 2.2."""
    text = robots_text.lstrip("\ufeff")
    rules_by_agent = {}
    sitemaps = []
    current_agents = []
    seen_rule_in_group = False

    for raw_line in RE_RFC9309_LINE_BREAK.split(text):
        line = raw_line.split("#", 1)[0].strip()
        if not line or ":" not in line:
            continue
        directive_raw, value_raw = line.split(":", 1)
        directive = directive_raw.strip().lower()
        value = value_raw.strip()

        if directive == "user-agent":
            if seen_rule_in_group:
                current_agents = []
                seen_rule_in_group = False
            agent = value.lower()
            if agent:
                current_agents.append(agent)
                rules_by_agent.setdefault(agent, {"allow": [], "disallow": []})
        elif directive in ("allow", "disallow"):
            if not current_agents:
                continue
            seen_rule_in_group = True
            for agent in current_agents:
                rules_by_agent[agent][directive].append(value)
        elif directive == "sitemap":
            if value:
                sitemaps.append(value)

    return rules_by_agent, sitemaps


def validate_robots_txt(robots_text):
    rules_by_agent, sitemaps = parse_robots_txt(robots_text)
    for agent in REQUIRED_ROBOTS_AGENTS:
        key = agent.lower()
        rules = rules_by_agent.get(key)
        if rules is None:
            raise ValidationError(f"robots.txt: missing User-agent group for {agent}")
        if "/" not in rules["allow"]:
            raise ValidationError(f"robots.txt: {agent} is missing exact root Allow: /")
        blocking_disallows = [path for path in rules["disallow"] if path != ""]
        if blocking_disallows:
            raise ValidationError(
                f"robots.txt: {agent} has disallow override(s): {', '.join(blocking_disallows)}"
            )

    sitemap_set = set(sitemaps)
    for expected in REQUIRED_SITEMAPS:
        if expected not in sitemap_set:
            raise ValidationError(f"robots.txt: missing active Sitemap directive: {expected}")


def validate_home_html(html_text, page="index.html"):
    parsed_blocks, _ = parse_landing_html(html_text, page)
    for block in parsed_blocks:
        validate_schema_org_context(page, block)
        validate_no_preorder_offers(page, block)
    validate_home_jsonld(parsed_blocks)
    extracted = extract_and_validate_head_descriptions(html_text, page)
    validate_approved_landing_descriptions(extracted["values"], page)
    return {
        "jsonld_blocks": len(parsed_blocks),
        "meta_code_points": extracted["code_points"],
    }


def validate_subpage_html(html_text, page="page.html"):
    parsed_blocks, _ = parse_landing_html(html_text, page)
    for block in parsed_blocks:
        validate_schema_org_context(page, block)
        validate_no_preorder_offers(page, block)
    graph = [
        node
        for block in parsed_blocks
        if isinstance(block, dict) and isinstance(block.get("@graph"), list)
        for node in block["@graph"]
        if isinstance(node, dict)
    ]
    validate_organization(graph, page)
    if sum(has_schema_type(node, "BreadcrumbList") for node in graph) != 1:
        raise ValidationError(f"{page}: expected exactly 1 BreadcrumbList in @graph")
    return {"jsonld_blocks": len(parsed_blocks)}


def expect_validation_failure(fn, label):
    try:
        fn()
    except ValidationError:
        return
    raise AssertionError(f"expected ValidationError for regression case: {label}")


def run_regression_self_tests():
    # RFC 9309 robots.txt positive (mixed case, comments, blank lines, CR-only, mixed CR/LF/CRLF)
    robots_lines = [
        "User-agent: *",
        "Allow: /",
        "",
        "user-agent: chatgpt-user # mixed case and inline comment",
        "",
        "# comment inside group must not reset user-agent",
        "User-agent: PERPLEXITY-USER",
        "Allow: / # root allow with inline comment",
        "Disallow:",
        "User-agent: applebot-extended",
        "Allow: /",
        "Sitemap: https://os.duduclaw.dudustudio.monster/sitemap.xml",
        "sitemap: https://os.duduclaw.dudustudio.monster/docs/sitemap-index.xml",
    ]
    valid_robots = "\n".join(robots_lines)
    validate_robots_txt(valid_robots)
    validate_robots_txt("\r".join(robots_lines))
    mixed_seps = ["\r", "\n", "\r\n"]
    mixed_robots = "".join(
        line + mixed_seps[idx % len(mixed_seps)] for idx, line in enumerate(robots_lines)
    )
    validate_robots_txt(mixed_robots)

    expect_validation_failure(
        lambda: validate_robots_txt(valid_robots.replace("Allow: / #", "Allow: /docs/ #")),
        "robots subpath allow instead of root",
    )
    expect_validation_failure(
        lambda: validate_robots_txt(
            valid_robots.replace("user-agent: chatgpt-user", "# user-agent: chatgpt-user")
        ),
        "robots commented-out User-agent",
    )
    expect_validation_failure(
        lambda: validate_robots_txt(
            valid_robots.replace(
                "Sitemap: https://os.duduclaw.dudustudio.monster/sitemap.xml",
                "# Sitemap: https://os.duduclaw.dudustudio.monster/sitemap.xml",
            )
        ),
        "robots commented-out Sitemap",
    )
    expect_validation_failure(
        lambda: validate_robots_txt(
            valid_robots + "\nUser-agent: ChatGPT-User\nDisallow: /docs/\n"
        ),
        "robots more-specific Disallow override",
    )

    # Layer 1 (extraction and length): WHATWG &colon; at 155th code point, astral U+20000,
    # head text containers (title/style/script/noscript) and <template> before <meta>
    pad_153 = "a" * 153
    colon_and_astral_155 = f"{pad_153}&#x20000;&colon;"
    extraction_html = (
        "<!doctype html><html><head>"
        "<title>DuDuClaw OS</title>"
        "<style>body { color: #102B48; }</style>"
        "<script>window.__noop = 1;</script>"
        "<noscript>fallback text</noscript>"
        f"<template><meta name='description' content='{APPROVED_LANDING_DESCRIPTION}'></template>"
        f"<meta content='{colon_and_astral_155}' name='description'>"
        f"<meta content='{APPROVED_LANDING_DESCRIPTION}' property='og:description'>"
        f"<meta content='{APPROVED_LANDING_DESCRIPTION}' name='twitter:description'>"
        "</head><body></body></html>"
    )
    extracted = extract_and_validate_head_descriptions(extraction_html, "extract.html")
    assert extracted["code_points"]["description"] == 155
    assert extracted["values"]["description"].endswith(":")

    # R4 M1: non-ASCII-whitespace text ('x' or U+00A0 NBSP) directly in <head> before <meta> exits head
    stray_char_head_html = (
        "<!doctype html><html><head>"
        "<title>DuDuClaw OS</title>"
        "x"
        f"<meta name='description' content='{APPROVED_LANDING_DESCRIPTION}'>"
        f"<meta property='og:description' content='{APPROVED_LANDING_DESCRIPTION}'>"
        f"<meta name='twitter:description' content='{APPROVED_LANDING_DESCRIPTION}'>"
        "</head><body></body></html>"
    )
    expect_validation_failure(
        lambda: extract_and_validate_head_descriptions(stray_char_head_html, "stray-x.html"),
        "stray non-whitespace character in <head> before meta",
    )
    expect_validation_failure(
        lambda: extract_and_validate_head_descriptions(
            stray_char_head_html.replace(">x<", ">&nbsp;<"), "stray-nbsp.html"
        ),
        "non-ASCII whitespace U+00A0 in <head> before meta",
    )

    # R4 L1: 9 leading ASCII spaces push 147-char description to 156 code points (must fail unstripped)
    leading_spaces_156_html = extraction_html.replace(
        f"content='{colon_and_astral_155}'",
        f"content='{' ' * 9}{APPROVED_LANDING_DESCRIPTION}'",
    )
    expect_validation_failure(
        lambda: extract_and_validate_head_descriptions(leading_spaces_156_html, "spaces-156.html"),
        "9 leading ASCII spaces exceeding 155 unstripped code points",
    )

    # Overflow at 156 code points must fail in extraction layer
    overflow_html = extraction_html.replace(
        f"content='{colon_and_astral_155}'",
        f"content='{colon_and_astral_155}x'",
    )
    expect_validation_failure(
        lambda: extract_and_validate_head_descriptions(overflow_html, "overflow.html"),
        "156 code points description overflow",
    )

    # R3 M1: removing </head> and moving meta description after <body> must fail
    body_meta_no_head_close = (
        "<!doctype html><html><head>"
        "<title>DuDuClaw OS</title>"
        f"<meta property='og:description' content='{APPROVED_LANDING_DESCRIPTION}'>"
        f"<meta name='twitter:description' content='{APPROVED_LANDING_DESCRIPTION}'>"
        f"<body><meta name='description' content='{APPROVED_LANDING_DESCRIPTION}'></body></html>"
    )
    expect_validation_failure(
        lambda: extract_and_validate_head_descriptions(body_meta_no_head_close, "body-meta.html"),
        "missing </head> with meta description moved after <body>",
    )

    # Also verify explicit </head> with meta description in <body> fails with 0 head descriptions
    body_meta_explicit_head = (
        "<!doctype html><html><head>"
        "<title>DuDuClaw OS</title>"
        f"<meta property='og:description' content='{APPROVED_LANDING_DESCRIPTION}'>"
        f"<meta name='twitter:description' content='{APPROVED_LANDING_DESCRIPTION}'>"
        f"</head><body><meta name='description' content='{APPROVED_LANDING_DESCRIPTION}'></body></html>"
    )
    expect_validation_failure(
        lambda: extract_and_validate_head_descriptions(body_meta_explicit_head, "body-meta-2.html"),
        "meta description only inside <body>",
    )

    # <template> inside <head> must not satisfy missing head meta description
    template_only_html = (
        "<!doctype html><html><head>"
        f"<template><meta name='description' content='{APPROVED_LANDING_DESCRIPTION}'></template>"
        f"<meta property='og:description' content='{APPROVED_LANDING_DESCRIPTION}'>"
        f"<meta name='twitter:description' content='{APPROVED_LANDING_DESCRIPTION}'>"
        "</head><body></body></html>"
    )
    expect_validation_failure(
        lambda: extract_and_validate_head_descriptions(template_only_html, "template-only.html"),
        "meta description only inside <template>",
    )

    # Literal <meta name="description"> inside <title> RCDATA must not count
    title_spoof_html = (
        "<!doctype html><html><head>"
        f"<title><meta name=\"description\" content=\"{APPROVED_LANDING_DESCRIPTION}\"></title>"
        f"<meta property='og:description' content='{APPROVED_LANDING_DESCRIPTION}'>"
        f"<meta name='twitter:description' content='{APPROVED_LANDING_DESCRIPTION}'>"
        "</head><body></body></html>"
    )
    expect_validation_failure(
        lambda: extract_and_validate_head_descriptions(title_spoof_html, "title-spoof.html"),
        "literal meta tag inside <title> RCDATA element",
    )

    # Duplicate <meta name="description"> without content attribute must fail
    dup_no_content_html = extraction_html.replace("</head>", "<meta name=\"description\"></head>")
    expect_validation_failure(
        lambda: extract_and_validate_head_descriptions(dup_no_content_html, "dup-no-content.html"),
        "duplicate meta description without content attribute",
    )

    # Layer 2 (copy approval) + JSON-LD 1.1 full home validation
    good_graph = {
        "@context": "https://schema.org",
        "@graph": [
            {
                "@type": "Organization",
                "@id": EXPECTED_ORG_ID,
                "name": EXPECTED_ORG_NAME,
                "alternateName": EXPECTED_LEGAL_NAME,
                "legalName": EXPECTED_LEGAL_NAME,
                "taxID": EXPECTED_TAX_ID,
                "address": {**EXPECTED_ADDRESS, "addressRegion": "\u9ad8\u96c4\u5e02"},
                "url": EXPECTED_ORG_URL,
            },
            {
                "@type": "SoftwareApplication",
                "@id": EXPECTED_SOFTWARE_ID,
                "name": "DuDuClaw OS",
                "description": "Mentions PreOrder in prose without an Offer availability enum.",
                "publisher": {"@id": EXPECTED_ORG_ID},
            },
        ],
    }
    good_home_html = (
        "<!doctype html><html><head>"
        "<title>DuDuClaw OS</title>"
        f"<meta content='{APPROVED_LANDING_DESCRIPTION}' name='description'>"
        f"<meta content='{APPROVED_LANDING_DESCRIPTION}' property='og:description'>"
        f"<meta content='{APPROVED_LANDING_DESCRIPTION}' name='twitter:description'>"
        f"<script data-slot='ld' type='application/ld+json'>{json.dumps(good_graph)}</script>"
        "</head><body></body></html>"
    )
    validate_home_html(good_home_html, "good-home.html")

    # R4 L1: trailing single ASCII space (148 code points <= 155) must fail exact copy-approval equality
    trailing_space_html = good_home_html.replace(
        f"content='{APPROVED_LANDING_DESCRIPTION}' name='description'",
        f"content='{APPROVED_LANDING_DESCRIPTION} ' name='description'",
    )
    expect_validation_failure(
        lambda: validate_home_html(trailing_space_html, "trailing-space.html"),
        "trailing ASCII space violating exact approved description equality",
    )

    # R3 M2: appending unapproved contradictory claim ("real hardware fully verified") at 155 code points must fail
    unapproved_suffix_desc = APPROVED_LANDING_DESCRIPTION + "\u5be6\u6a5f\u5df2\u5168\u9762\u9a57\u8b49\u3002"
    assert len(unapproved_suffix_desc) == 155
    unapproved_suffix_html = good_home_html.replace(
        APPROVED_LANDING_DESCRIPTION,
        unapproved_suffix_desc,
    )
    expect_validation_failure(
        lambda: validate_home_html(unapproved_suffix_html, "unapproved-suffix.html"),
        "unapproved suffix appended to approved description",
    )

    # R2 M2 adversarial claim must also fail
    adversarial_desc = (
        "v0.6.0 (pre-GA)\uff1bv1.0.0 GA \u5019\u9078\u7248\u5df2\u5b8c\u6210\u6b63\u5f0f\u4e0a\u7dda\uff0c"
        "\u7121\u9808\u518d\u5f85\u5be6\u9ad4\u6a5f\u8986\u6838\u3002"
    )
    adversarial_html = good_home_html.replace(APPROVED_LANDING_DESCRIPTION, adversarial_desc)
    expect_validation_failure(
        lambda: validate_home_html(adversarial_html, "adversarial-m2.html"),
        "contradictory GA launched + negated hardware check description",
    )

    # Standalone Organization without @graph / SoftwareApplication / publisher must fail
    standalone_org = {
        "@context": "https://schema.org",
        "@type": "Organization",
        "@id": EXPECTED_ORG_ID,
        "name": EXPECTED_ORG_NAME,
        "alternateName": EXPECTED_LEGAL_NAME,
        "legalName": EXPECTED_LEGAL_NAME,
        "taxID": EXPECTED_TAX_ID,
        "address": dict(EXPECTED_ADDRESS),
        "url": EXPECTED_ORG_URL,
    }
    expect_validation_failure(
        lambda: validate_home_jsonld([standalone_org]),
        "standalone Organization without @graph and SoftwareApplication",
    )

    # R3 L1: deleted @context, array @context with null reset, nested @context: null, and full-IRI availability
    no_context_graph = {k: v for k, v in good_graph.items() if k != "@context"}
    expect_validation_failure(
        lambda: validate_schema_org_context("no-context.html", no_context_graph),
        "deleted top-level Schema.org @context",
    )

    array_null_ctx = json.loads(json.dumps(good_graph))
    array_null_ctx["@context"] = ["https://schema.org", None]
    expect_validation_failure(
        lambda: validate_schema_org_context("array-null-ctx.html", array_null_ctx),
        "top-level array @context with null reset",
    )

    nested_null_ctx = json.loads(json.dumps(good_graph))
    nested_null_ctx["@graph"][1]["@context"] = None
    expect_validation_failure(
        lambda: validate_schema_org_context("nested-null-ctx.html", nested_null_ctx),
        "nested node @context: null reset",
    )

    preorder_id_graph = json.loads(json.dumps(good_graph))
    preorder_id_graph["@graph"][1]["offers"] = {
        "@type": "Offer",
        "availability": {"@id": "https://schema.org/PreOrder"},
    }
    expect_validation_failure(
        lambda: validate_no_preorder_offers("preorder-id.html", preorder_id_graph),
        "Offer with @id node-reference PreOrder availability",
    )

    preorder_full_iri_graph = json.loads(json.dumps(good_graph))
    preorder_full_iri_graph["@graph"][1]["https://schema.org/offers"] = {
        "@type": "https://schema.org/Offer",
        "https://schema.org/availability": {"@id": "https://schema.org/PreOrder"},
    }
    expect_validation_failure(
        lambda: validate_no_preorder_offers("preorder-iri.html", preorder_full_iri_graph),
        "Offer with full Schema.org property IRI availability PreOrder",
    )

    # R4 L2: JSON-LD 1.1 @set / @list container expansion (positive InStock @set and negative PreOrder @set/@list)
    instock_set_graph = json.loads(json.dumps(good_graph))
    instock_set_graph["@graph"][1]["https://schema.org/offers"] = {
        "@set": [
            {
                "@type": "https://schema.org/Offer",
                "https://schema.org/availability": {"@set": [{"@id": "https://schema.org/InStock"}]},
            }
        ]
    }
    validate_no_preorder_offers("instock-set.html", instock_set_graph)

    preorder_set_graph = json.loads(json.dumps(good_graph))
    preorder_set_graph["@graph"][1]["https://schema.org/offers"] = {
        "@set": [
            {
                "@type": "https://schema.org/Offer",
                "https://schema.org/availability": {"@set": [{"@id": "https://schema.org/PreOrder"}]},
            }
        ]
    }
    expect_validation_failure(
        lambda: validate_no_preorder_offers("preorder-set.html", preorder_set_graph),
        "Offer with @set PreOrder availability",
    )

    preorder_list_graph = json.loads(json.dumps(good_graph))
    preorder_list_graph["@graph"][1]["offers"] = {
        "@type": "Offer",
        "availability": {"@list": [{"@value": "https://schema.org/PreOrder"}]},
    }
    expect_validation_failure(
        lambda: validate_no_preorder_offers("preorder-list.html", preorder_list_graph),
        "Offer with @list @value PreOrder availability",
    )

    preorder_array_graph = json.loads(json.dumps(good_graph))
    preorder_array_graph["@graph"][1]["offers"] = {
        "@type": "Offer",
        "availability": [
            "https://schema.org/InStock",
            {"@id": "https://schema.org/PreOrder"},
        ],
    }
    expect_validation_failure(
        lambda: validate_no_preorder_offers("preorder-array.html", preorder_array_graph),
        "Offer with array PreOrder availability",
    )


def main():
    parser = argparse.ArgumentParser(description="Validate landing HTML5 SEO, JSON-LD, and robots.txt.")
    parser.add_argument("--check-home-html", action="store_true", help="Validate home HTML read from stdin.")
    parser.add_argument(
        "--check-head-descriptions",
        action="store_true",
        help="Run extraction and <=155 code-point validation on <head> descriptions from stdin.",
    )
    parser.add_argument("--check-page-html", action="store_true", help="Validate subpage HTML read from stdin.")
    parser.add_argument("--check-robots", action="store_true", help="Validate robots.txt read from stdin.")
    args = parser.parse_args()

    try:
        if args.check_home_html:
            result = validate_home_html(sys.stdin.read(), "stdin.html")
            print(json.dumps(result))
            return
        if args.check_head_descriptions:
            result = extract_and_validate_head_descriptions(sys.stdin.read(), "stdin.html")
            print(json.dumps(result))
            return
        if args.check_page_html:
            result = validate_subpage_html(sys.stdin.read(), "stdin.html")
            print(json.dumps(result))
            return
        if args.check_robots:
            validate_robots_txt(sys.stdin.read())
            print("ok")
            return

        run_regression_self_tests()
        website = Path(__file__).resolve().parents[2] / "website"
        for page in ("index.html", "architecture.html", "hardware.html", "download.html", "privacy.html"):
            html_text = (website / page).read_text(encoding="utf-8")
            if page == "index.html":
                summary = validate_home_html(html_text, page)
            else:
                summary = validate_subpage_html(html_text, page)
            print(f"{page}: {summary['jsonld_blocks']} JSON-LD block(s) passed")

        validate_robots_txt((website / "robots.txt").read_text(encoding="utf-8"))
        print("robots.txt: RFC 9309 AI service directives and sitemaps passed")
    except ValidationError as error:
        raise SystemExit(str(error)) from error


if __name__ == "__main__":
    main()
