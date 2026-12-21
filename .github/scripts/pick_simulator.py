"""Prints the UDID of the newest available iPhone simulator whose iOS
runtime is not newer than the selected Xcode's simulator SDK."""
import json
import re
import sys

devices = json.load(open(sys.argv[1]))["devices"]
sdk = tuple(int(part) for part in sys.argv[2].split(".")[:2])

best = None
for runtime, entries in devices.items():
    match = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not match:
        continue
    version = (int(match.group(1)), int(match.group(2)))
    if version > sdk:
        continue
    for device in entries:
        if not device.get("isAvailable", False) or not device["name"].startswith("iPhone"):
            continue
        # Prefer the newest runtime, then a non-"Plus"/"Max" model.
        rank = (version, "Pro" in device["name"] and "Max" not in device["name"])
        if best is None or rank > best[0]:
            best = (rank, device["udid"], device["name"], runtime)

if best is None:
    sys.exit("No suitable iPhone simulator found")
print(f"Selected {best[2]} ({best[3]})", file=sys.stderr)
print(best[1])
