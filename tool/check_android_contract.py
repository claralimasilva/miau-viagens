#!/usr/bin/env python3
"""Validate the generated Android manifest before native tests and signing."""
from pathlib import Path
import xml.etree.ElementTree as ET

MAIN = Path("android/app/src/main")
NS = "{http://schemas.android.com/apk/res/android}"

def attr(node, key):
    return node.get(NS + key)

def check(manifest, paths, widget, extraction):
    app = manifest.find("application")
    assert app is not None, "Missing application"
    for key in ("allowBackup", "fullBackupContent", "usesCleartextTraffic"):
        assert attr(app, key) == "false", f"Unsafe application setting: {key}"
    assert attr(app, "dataExtractionRules") == "@xml/viagens_data_extraction"
    forbidden = {
        "MANAGE_EXTERNAL_STORAGE", "READ_EXTERNAL_STORAGE", "WRITE_EXTERNAL_STORAGE",
        "READ_MEDIA_IMAGES", "READ_MEDIA_VIDEO", "READ_MEDIA_AUDIO",
        "ACCESS_BACKGROUND_LOCATION",
    }
    permissions = {attr(p, "name") for p in manifest.findall("uses-permission")}
    assert not {f"android.permission.{p}" for p in forbidden} & permissions
    for name, kind in [
        (".PlacesMapActivity", "activity"), (".VaultQrCaptureActivity", "activity"),
        (".TravelReminder", "receiver"), (".PassportWidget", "receiver"),
        (".CollaborationPushService", "service"),
    ]:
        node = next((n for n in app.findall(kind) if attr(n, "name") == name), None)
        assert node is not None and attr(node, "exported") == "false", name
    job = next(n for n in app.findall("service")
               if attr(n, "name") == ".CollaborationBackgroundJob")
    assert attr(job, "permission") == "android.permission.BIND_JOB_SERVICE"
    provider = next(n for n in app.findall("provider")
                    if attr(n, "authorities") == "${applicationId}.updates")
    assert attr(provider, "exported") == "false"
    assert attr(provider, "grantUriPermissions") == "true"
    # FileProvider XML uses unqualified name/path attributes, unlike the manifest.
    assert paths.tag == "paths" and len(paths) == 2
    assert {(n.tag, n.get("name"), n.get("path")) for n in paths} == {
        ("cache-path", "updates", "updates/"),
        ("cache-path", "diary-share", "diary-share/"),
    }, "FileProvider scope changed"
    assert attr(widget, "updatePeriodMillis") == "0", "Periodic widget refresh"
    for kind in ("cloud-backup", "device-transfer"):
        section = extraction.find(kind)
        assert section is not None
        assert not section.findall("include"), "Unexpected Android backup inclusion"
        # Android data-extraction-rules also uses unqualified attributes.
        domains = {n.get("domain") for n in section.findall("exclude")
                   if n.get("path") == "."}
        assert {"root", "file", "database", "sharedpref", "external",
                "device_root", "device_file", "device_database",
                "device_sharedpref"} <= domains, f"Incomplete {kind} exclusion"

if __name__ == "__main__":
    check(
        ET.parse(MAIN / "AndroidManifest.xml").getroot(),
        ET.parse(MAIN / "res/xml/viagens_update_paths.xml").getroot(),
        ET.parse(MAIN / "res/xml/passport_widget_info.xml").getroot(),
        ET.parse(MAIN / "res/xml/viagens_data_extraction.xml").getroot(),
    )
    print("Android manifest, FileProvider, widget and OS backup contracts passed.")
