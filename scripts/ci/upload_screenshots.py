#!/usr/bin/env python3
"""Put the rendered App Store screenshots in App Store Connect, in place of the ones there.

Usage: upload_screenshots.py --version X.Y.Z --dir MARKETING_OUT [--dry-run]

MARKETING_OUT is the folder `marketing/render.mjs` writes (screenshots/iphone-6.3/NN-<id>.png). The same
screenshots go on every language of the version. Per language the old ones in the display type are deleted and these
come in file order. Only the iPhone 6.3-inch slot is uploaded: the Duo and the product page header have no display
type in the API yet, so they stay manual. Nothing is submitted for review. Needs ASC_KEY_ID, ASC_ISSUER_ID and
ASC_PRIVATE_KEY (see Docs/Release.md).
"""
import argparse
import hashlib
import os
import sys
import urllib.error
import urllib.request
from typing import Dict, List, Optional, Sequence

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import release_notes as rn  # noqa: E402

# render.mjs folder -> App Store Connect display type. 1206x2622 is the "iPhone with Dynamic Island (medium
# display)" size Apple requires; the API files it under the 6.1-inch type.
DISPLAY_TYPES = {"screenshots/iphone-6.3": "APP_IPHONE_61"}
PNG_SIG = b"\x89PNG\r\n\x1a\n"


def png_files(directory: str) -> List[str]:
    """The PNGs in directory in name order (01-..., 02-...); that order is the order in the App Store."""
    if not os.path.isdir(directory):
        return []
    return [os.path.join(directory, name) for name in sorted(os.listdir(directory)) if name.endswith(".png")]


def check_png(path: str) -> None:
    with open(path, "rb") as handle:
        if handle.read(8) != PNG_SIG:
            raise ValueError("%s is not a PNG" % path)


def upload_file(set_id: str, path: str) -> None:
    """Apple's three steps for one file: reserve it, send its parts where Apple says, then say it is complete."""
    with open(path, "rb") as handle:
        data = handle.read()
    name = os.path.basename(path)
    reserved = rn.asc("POST", "/v1/appScreenshots", {"data": {
        "type": "appScreenshots", "attributes": {"fileName": name, "fileSize": len(data)},
        "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": set_id}}},
    }})["data"]
    for op in reserved["attributes"]["uploadOperations"]:
        headers = {h["name"]: h["value"] for h in op["requestHeaders"]}
        request = urllib.request.Request(op["url"], data=data[op["offset"]:op["offset"] + op["length"]],
                                         method=op["method"], headers=headers)
        try:
            urllib.request.urlopen(request, timeout=180).read()
        except urllib.error.HTTPError as error:
            raise RuntimeError("uploading %s: HTTP %d" % (name, error.code))
    rn.asc("PATCH", "/v1/appScreenshots/%s" % reserved["id"], {"data": {
        "type": "appScreenshots", "id": reserved["id"],
        "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()},
    }})


def find_version(version: str) -> Dict:
    apps = rn.asc("GET", "/v1/apps?filter[bundleId]=%s" % rn.BUNDLE_ID)["data"]
    if not apps:
        raise RuntimeError("no app with bundle id %s in App Store Connect" % rn.BUNDLE_ID)
    found = rn.asc("GET", "/v1/apps/%s/appStoreVersions?filter[versionString]=%s&filter[platform]=IOS"
                   % (apps[0]["id"], version))["data"]
    if not found:
        raise RuntimeError("App Store version %s does not exist yet: publish the final release (or run "
                           "Release: notes) first, that makes it" % version)
    return found[0]


def upload(version: str, directory: str, dry_run: bool) -> List[str]:
    lines = []
    slots = {slot: png_files(os.path.join(directory, slot)) for slot in DISPLAY_TYPES}
    if not any(slots.values()):
        raise RuntimeError("no screenshots in %s/%s" % (directory, ", ".join(DISPLAY_TYPES)))
    for files in slots.values():
        for path in files:
            check_png(path)
    if dry_run:
        for slot, files in slots.items():
            lines.append("Dry run, %s: %s" % (slot, ", ".join(os.path.basename(f) for f in files)))
        return lines
    store_version = find_version(version)
    state = store_version["attributes"].get("appStoreState")
    if state not in rn.EDITABLE_STATES:
        return ["Version %s is in state %s: screenshots not uploaded, upload them by hand." % (version, state)]
    lines.append("Found App Store version %s (%s)." % (version, state))
    localizations = rn.asc("GET", "/v1/appStoreVersions/%s/appStoreVersionLocalizations?limit=200"
                           % store_version["id"])["data"]
    for loc in localizations:
        locale = loc["attributes"]["locale"]
        sets = rn.asc("GET", "/v1/appStoreVersionLocalizations/%s/appScreenshotSets?limit=50" % loc["id"])["data"]
        for slot, files in slots.items():
            if not files:
                continue
            display_type = DISPLAY_TYPES[slot]
            try:
                current: Optional[dict] = next(
                    (s for s in sets if s["attributes"]["screenshotDisplayType"] == display_type), None)
                if current is None:
                    current = rn.asc("POST", "/v1/appScreenshotSets", {"data": {
                        "type": "appScreenshotSets", "attributes": {"screenshotDisplayType": display_type},
                        "relationships": {"appStoreVersionLocalization": {
                            "data": {"type": "appStoreVersionLocalizations", "id": loc["id"]}}},
                    }})["data"]
                old = rn.asc("GET", "/v1/appScreenshotSets/%s/appScreenshots?limit=50" % current["id"])["data"]
                for shot in old:
                    rn.asc("DELETE", "/v1/appScreenshots/%s" % shot["id"])
                for path in files:
                    upload_file(current["id"], path)
                lines.append("%s %s: %d screenshots set (%d replaced)." % (locale, display_type, len(files), len(old)))
            except RuntimeError as error:
                lines.append("%s %s: not set (%s)" % (locale, display_type, error))
    return lines


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--version", required=True, help="App Store version, X.Y.Z")
    parser.add_argument("--dir", required=True, help="marketing render output folder")
    parser.add_argument("--dry-run", action="store_true", help="list the files, never touch App Store Connect")
    args = parser.parse_args(argv)
    lines = upload(args.version, args.dir, args.dry_run)
    print("\n".join(lines))
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a") as handle:
            handle.write("### App Store screenshots for %s\n\n%s\n" % (args.version, "\n".join("- " + l for l in lines)))
    return 1 if any("not set" in line for line in lines) else 0


if __name__ == "__main__":
    sys.exit(main())
