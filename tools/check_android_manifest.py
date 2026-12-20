#!/usr/bin/env python3
"""Checks the merged release AndroidManifest.xml that Gradle builds.

The app's own manifest is only part of what ships: every plugin and library
adds to it. This reads the merged one and fails when:

- Android backup is on, or the backup rules are missing (keys, contacts and
  history must stay on the phone; the in-app encrypted backup is the copy);
- a Nordic DFU service is exported (no other app may start a firmware write);
- any other activity, service, receiver or provider is exported without a
  permission guarding it, except the launcher activity;
- a permission this app must never hold shows up.

It prints the permission list either way, so a reviewer sees what changed.

Usage: check_android_manifest.py path/to/merged/AndroidManifest.xml
"""

import sys
import xml.etree.ElementTree as ET

A = "{http://schemas.android.com/apk/res/android}"

# Exported with no permission on purpose.
EXPORTED_OK = {
    "MainActivity",  # Launcher, and opens meshcore:// links.
}

# Nothing in this app needs these. One appearing means a dependency added it.
NEVER = {
    "android.permission.READ_CONTACTS",
    "android.permission.WRITE_CONTACTS",
    "android.permission.READ_SMS",
    "android.permission.SEND_SMS",
    "android.permission.RECEIVE_SMS",
    "android.permission.READ_CALL_LOG",
    "android.permission.READ_PHONE_STATE",
    "android.permission.READ_PHONE_NUMBERS",
    "android.permission.RECORD_AUDIO",
    "android.permission.ACCESS_BACKGROUND_LOCATION",
    "android.permission.QUERY_ALL_PACKAGES",
    "android.permission.SYSTEM_ALERT_WINDOW",
    "android.permission.REQUEST_INSTALL_PACKAGES",
    "com.google.android.gms.permission.AD_ID",
}

COMPONENTS = ("activity", "activity-alias", "service", "receiver", "provider")


def problems(root):
    found = []

    app = root.find("application")
    if app is None:
        return ["no <application> element"]
    if app.get(A + "allowBackup") != "false":
        found.append('application: android:allowBackup must be "false"')
    for attr in ("dataExtractionRules", "fullBackupContent"):
        if not app.get(A + attr):
            found.append(f"application: android:{attr} is missing")

    for tag in COMPONENTS:
        for c in app.iter(tag):
            name = c.get(A + "name", "?")
            exported = c.get(A + "exported")
            if exported is None:
                # Before Android 12, a filter meant exported.
                exported = "true" if c.find("intent-filter") is not None else "false"
            if exported != "true":
                continue
            short = name.rsplit(".", 1)[-1]
            if "dfu" in name.lower():
                found.append(f"{tag} {name}: DFU must not be exported")
            elif short not in EXPORTED_OK and not c.get(A + "permission"):
                found.append(
                    f"{tag} {name}: exported with no permission "
                    "(set exported=false, or add it to EXPORTED_OK with a reason)"
                )

    for p in permissions(root):
        if p in NEVER:
            found.append(f"uses-permission {p}: this app must not ask for it")

    return found


def permissions(root):
    names = set()
    for tag in ("uses-permission", "uses-permission-sdk-23"):
        for p in root.iter(tag):
            if p.get(A + "name"):
                names.add(p.get(A + "name"))
    return sorted(names)


def main(argv):
    if len(argv) != 2:
        print(__doc__.strip().splitlines()[-1], file=sys.stderr)
        return 2
    root = ET.parse(argv[1]).getroot()
    print("Permissions in the merged manifest:")
    for p in permissions(root):
        print("  " + p)
    found = problems(root)
    if found:
        print(f"\n{len(found)} problem(s):", file=sys.stderr)
        for f in found:
            print("  " + f, file=sys.stderr)
        return 1
    print("\nBackup off, DFU not exported, nothing else exported unguarded.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
