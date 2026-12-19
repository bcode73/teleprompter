"""Turns compiler errors and warnings in xcodebuild logs into GitHub
annotations, plus one summary annotation listing every error."""
import os
import re
import sys

pattern = re.compile(r"^(/[^:\n]+):(\d+):(?:(\d+):)? (error|warning): (.*)$")
workspace = os.environ.get("GITHUB_WORKSPACE", os.getcwd()).rstrip("/") + "/"

errors, warnings, seen = [], [], set()
for path in sys.argv[1:]:
    if not os.path.exists(path):
        continue
    with open(path, errors="replace") as log:
        for line in log:
            match = pattern.match(line.strip())
            if not match:
                continue
            file, row, col, level, message = match.groups()
            key = (file, row, col, level, message)
            if key in seen:
                continue
            seen.add(key)
            relative = file[len(workspace):] if file.startswith(workspace) else file
            (errors if level == "error" else warnings).append((relative, row, col or "1", message))

def escape(text):
    return text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")

for relative, row, col, message in errors[:40]:
    print(f"::error file={relative},line={row},col={col}::{escape(message)}")
for relative, row, col, message in warnings[:40]:
    print(f"::warning file={relative},line={row},col={col}::{escape(message)}")

if errors:
    summary = "\n".join(f"{r}:{l}:{c}: {m}" for r, l, c, m in errors[:150])
    print(f"::error title=Compiler errors ({len(errors)})::{escape(summary)}")
if warnings:
    summary = "\n".join(f"{r}:{l}:{c}: {m}" for r, l, c, m in warnings[:150])
    print(f"::warning title=Compiler warnings ({len(warnings)})::{escape(summary)}")
print(f"{len(errors)} errors, {len(warnings)} warnings")
