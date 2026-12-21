#!/usr/bin/env python3
"""Switch the app target's Release configuration to manual signing.

Signing settings passed on the xcodebuild command line also apply to the
local Swift package, which refuses a provisioning profile, so they are
written into the app target's own Release build settings instead. Only
the CI checkout is changed; nothing is committed.

Usage: use_manual_signing.py PROJECT_PBXPROJ BUNDLE_ID TEAM_ID IDENTITY PROFILE_NAME
"""
import re
import sys


def quote(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def main() -> int:
    path, bundle_id, team, identity, profile = sys.argv[1:6]
    text = open(path, encoding="utf-8").read()

    # Each build configuration: `ID /* Release */ = { ... buildSettings = { ... }; name = Release; };`
    pattern = re.compile(r"(\w+ /\* Release \*/ = \{\s*isa = XCBuildConfiguration;\s*buildSettings = \{)(.*?)(\n\t\t\t\};\s*name = Release;)", re.S)
    matches = [m for m in pattern.finditer(text) if re.search(r"PRODUCT_BUNDLE_IDENTIFIER = " + re.escape(bundle_id) + ";", m.group(2))]
    if len(matches) != 1:
        print(f"error: expected one Release configuration for {bundle_id}, found {len(matches)}", file=sys.stderr)
        return 1

    match = matches[0]
    settings = match.group(2)
    for key in ("CODE_SIGN_STYLE", "DEVELOPMENT_TEAM", "CODE_SIGN_IDENTITY", "PROVISIONING_PROFILE_SPECIFIER"):
        settings = re.sub(r"\n\t\t\t\t" + key + r"(\[[^\]]*\])? = [^;]*;", "", settings)
    settings = (
        f"\n\t\t\t\tCODE_SIGN_STYLE = Manual;"
        f"\n\t\t\t\tDEVELOPMENT_TEAM = {quote(team)};"
        f"\n\t\t\t\tCODE_SIGN_IDENTITY = {quote(identity)};"
        f"\n\t\t\t\tPROVISIONING_PROFILE_SPECIFIER = {quote(profile)};"
        + settings
    )
    text = text[: match.start(2)] + settings + text[match.end(2):]
    open(path, "w", encoding="utf-8").write(text)
    print(f"Release signing for {bundle_id}: manual, team {team}, profile {profile!r}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
