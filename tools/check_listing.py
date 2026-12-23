"""Checks docs/APP_STORE.md against App Store Connect's limits.

Run from the repository root: python3 tools/check_listing.py
"""
import pathlib
import re
import sys

text = pathlib.Path("docs/APP_STORE.md").read_text()


def block(name):
    match = re.search(rf"<!-- {name} -->\n(.*?)\n<!-- /{name} -->", text, re.S)
    if not match:
        sys.exit(f"missing block: {name}")
    return match.group(1)


def row(label):
    match = re.search(rf"^\| {re.escape(label)} \| (.+?) \|$", text, re.M)
    if not match:
        sys.exit(f"missing row: {label}")
    return match.group(1)


checks = [
    ("Name", row("Name"), 30),
    ("Subtitle", row("Subtitle"), 30),
    ("Promotional text", block("promo"), 170),
    ("Description", block("description"), 4000),
    ("Keywords", block("keywords"), 100),
    ("What's New", block("whatsnew"), 4000),
    ("Review notes", block("review"), 4000),
]
for match in re.finditer(r"^\| com\.samsec\.studio\.pro\.\w+ \| [^|]+ \| [^|]+ \| ([^|]+) \| ([^|]+) \|$", text, re.M):
    checks.append(("IAP display name", match.group(1).strip(), 35))
    checks.append(("IAP description", match.group(2).strip(), 55))

failed = False
for label, value, limit in checks:
    length = len(value)
    status = "ok" if length <= limit else "TOO LONG"
    failed |= length > limit
    print(f"{label:18} {length:5} / {limit:<5} {status}")
keywords = block("keywords")
if " ," in keywords or ", " in keywords:
    print("Keywords: remove spaces after commas (they count towards the limit)")
    failed = True
for label, value in [("Description", block("description")), ("Promotional text", block("promo"))]:
    if "\u2014" in value:
        print(f"{label}: contains an em dash")
        failed = True
sys.exit(1 if failed else 0)
