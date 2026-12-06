#!/usr/bin/env python3
"""Check iCloud Drive signing on an exported iOS app before delivery.

Run on macOS: python3 scripts/check-icloud-signing.py path/to/baker.app
The app must contain its embedded distribution provisioning profile.
"""
import argparse
from datetime import datetime, timezone
from pathlib import Path
import plistlib
import subprocess
import sys


def validate(info, entitlements, profile, now=None):
    """Return errors without printing signing identities or profile contents."""
    errors = []
    bundle = info.get("CFBundleIdentifier")
    if not isinstance(bundle, str) or not bundle or "$" in bundle:
        return ["The app has no resolved bundle identifier."]
    container = "iCloud." + bundle
    for label, values in (("App", entitlements), ("Profile", profile.get("Entitlements", {}))):
        for key in ("com.apple.developer.icloud-container-identifiers",
                    "com.apple.developer.ubiquity-container-identifiers"):
            if container not in values.get(key, []):
                errors.append(f"{label} does not authorize the expected {key}.")
        services = values.get("com.apple.developer.icloud-services", [])
        authorizes_cloud_docs = (
            (label == "Profile" and services == "*")
            or (isinstance(services, list) and "CloudDocuments" in services)
        )
        if not authorizes_cloud_docs:
            errors.append(f"{label} does not authorize CloudDocuments.")
        app_id = values.get("application-identifier", "")
        # Check the exact app, not a wildcard or another app's distribution profile.
        if not app_id.endswith("." + bundle):
            errors.append(f"{label} application identifier does not match the app.")
        if values.get("get-task-allow", False):
            errors.append(f"{label} allows debugging; use a distribution export.")
    signed_id = entitlements.get("application-identifier")
    if signed_id != profile.get("Entitlements", {}).get("application-identifier"):
        errors.append("App and profile application identifiers differ.")
    declared = info.get("NSUbiquitousContainers", {}).get(container, {})
    if declared.get("NSUbiquitousContainerIsDocumentScopePublic") is not True:
        errors.append("The expected iCloud container is not visible in Files.")
    if declared.get("NSUbiquitousContainerSupportedFolderLevels") != "Any":
        errors.append("The iCloud container does not support backup subfolders.")
    expiry = profile.get("ExpirationDate")
    if not isinstance(expiry, datetime):
        errors.append("The profile has no expiration date.")
    elif expiry.replace(tzinfo=timezone.utc) <= (now or datetime.now(timezone.utc)):
        errors.append("The provisioning profile has expired.")
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, help="exported, signed .app directory")
    args = parser.parse_args()
    try:
        info = plistlib.loads((args.app / "Info.plist").read_bytes())
        signed = subprocess.run(["codesign", "-d", "--entitlements", ":-", str(args.app)],
                                check=True, capture_output=True)
        entitlements = plistlib.loads(signed.stdout)
        decoded = subprocess.run(["security", "cms", "-D", "-i",
                                  str(args.app / "embedded.mobileprovision")],
                                 check=True, capture_output=True)
        profile = plistlib.loads(decoded.stdout)
        subprocess.run(["codesign", "--verify", "--strict", str(args.app)],
                       check=True, capture_output=True)
        errors = validate(info, entitlements, profile)
    except (OSError, ValueError, plistlib.InvalidFileException, subprocess.CalledProcessError):
        print("FAIL: Could not inspect the signed app. Run on macOS with an exported .app and embedded profile.", file=sys.stderr)
        return 1
    if errors:
        for error in errors:
            print("FAIL: " + error, file=sys.stderr)
        return 1
    print("PASS: App and profile authorize the expected iCloud Drive container. Device upload/restore remains unverified.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
