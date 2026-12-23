"""Writes apps.json, the source AltStore reads, from the IPA of a release.

usage: make_source.py IPA TAG REPOSITORY OLD_JSON|- OUT_JSON NOTES_FILE

AltStore refuses an update whose version, permissions or entitlements differ from what the source says:
here everything is read from the IPA itself."""
import hashlib
import json
import plistlib
import re
import struct
import sys
import zipfile
from datetime import datetime, timezone
from pathlib import Path

KEEP = 10
PICTURES = Path(__file__).resolve().parents[2] / "docs" / "screenshots"
MAGIC = b"\xfa\xde\x71\x71"


def entitlements(program):
    """They are a property list after a magic number in the code signature; an unsigned program has none."""
    keys, at = set(), program.find(MAGIC)
    while at >= 0:
        size = struct.unpack(">I", program[at + 4:at + 8])[0]
        body = program[at + 8:at + size]
        if body.lstrip().startswith(b"<?xml"):
            keys |= set(plistlib.loads(body))
        at = program.find(MAGIC, at + 8)
    return keys


def read(ipa):
    """The app's Info.plist, the reasons of its permissions and its entitlements, extensions included."""
    with zipfile.ZipFile(ipa) as z:
        names = z.namelist()
        app = next(n for n in names if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))
        plug_ins = re.escape(app.removesuffix("Info.plist")) + r"PlugIns/[^/]+\.appex/Info\.plist"
        info, privacy, rights = plistlib.loads(z.read(app)), {}, set()
        for name in [app] + [n for n in names if re.fullmatch(plug_ins, n)]:
            bundle = plistlib.loads(z.read(name))
            privacy |= {k: v for k, v in bundle.items() if k.endswith("UsageDescription")}
            rights |= entitlements(z.read(name.removesuffix("Info.plist") + bundle["CFBundleExecutable"]))
    return info, privacy, rights - {"application-identifier", "com.apple.developer.team-identifier", "get-task-allow"}


def source(ipa, tag, repository, before, notes):
    info, privacy, rights = read(ipa)
    data = Path(ipa).read_bytes()
    raw = f"https://raw.githubusercontent.com/{repository}/main"
    new = {
        "version": info["CFBundleShortVersionString"],
        "buildVersion": info["CFBundleVersion"],
        "date": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "localizedDescription": notes.strip() or "Miglioramenti e correzioni.",
        "downloadURL": f"https://github.com/{repository}/releases/download/{tag}/YNALab.ipa",
        "size": len(data),
        "sha256": hashlib.sha256(data).hexdigest(),
        "minOSVersion": info["MinimumOSVersion"],
    }
    older = [v for v in before if (v["version"], v.get("buildVersion")) != (new["version"], new["buildVersion"])]
    icon = f"{raw}/ios/YNALab/Resources/Assets.xcassets/AppIcon.appiconset/icon.png"
    return {
        "name": "YNA Lab",
        "subtitle": "Il tuo PC e Claude, sul telefono.",
        "iconURL": icon,
        "website": f"https://github.com/{repository}",
        "tintColor": "#22B0FF",
        "featuredApps": [info["CFBundleIdentifier"]],
        "apps": [{
            "name": "YNA Lab",
            "bundleIdentifier": info["CFBundleIdentifier"],
            "developerName": repository.split("/")[0],
            "subtitle": "Chiama Claude, usa il PC, riordina le foto.",
            "localizedDescription": "Parla con Claude, guarda e usa lo schermo del PC, sveglie, agenda, musica e foto.",
            "iconURL": icon,
            "tintColor": "#22B0FF",
            "category": "utilities",
            "screenshots": [f"{raw}/docs/screenshots/{p.name}" for p in sorted(PICTURES.glob("*.*"))],
            "versions": [new, *older][:KEEP],
            "appPermissions": {"entitlements": sorted(rights), "privacy": dict(sorted(privacy.items()))},
        }],
        "news": [],
    }


def versions(path):
    """The ones already in the source; the first time there is none."""
    if path == "-" or not Path(path).exists():
        return []
    return json.loads(Path(path).read_text(encoding="utf-8"))["apps"][0]["versions"]


if __name__ == "__main__":
    ipa, tag, repository, old, out, notes = sys.argv[1:7]
    made = source(ipa, tag, repository, versions(old), Path(notes).read_text(encoding="utf-8"))
    Path(out).write_text(json.dumps(made, ensure_ascii=False, indent=2) + "\n", encoding="utf-8", newline="\n")
    app = made["apps"][0]
    print(app["versions"][0]["version"], "entitlements:", app["appPermissions"]["entitlements"], "permissions:", len(app["appPermissions"]["privacy"]))
