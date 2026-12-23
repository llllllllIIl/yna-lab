"""python -m unittest discover ios/tools"""
import plistlib
import struct
import tempfile
import unittest
import zipfile
from pathlib import Path

from make_source import KEEP, source


def ipa(folder, build):
    path = Path(folder) / f"{build}.ipa"
    rights = plistlib.dumps({"application-identifier": "x", "com.apple.developer.networking.multicast": True})
    signature = b"\xfa\xde\x71\x71" + struct.pack(">I", len(rights) + 8) + rights
    with zipfile.ZipFile(path, "w") as z:
        for name, extra, program in [("Payload/YNALab.app/", {"NSMicrophoneUsageDescription": "Per parlare"}, b"abc" + signature + b"def"),
                                     ("Payload/YNALab.app/PlugIns/Screen.appex/", {"NSCameraUsageDescription": "Per vedere"}, b"abc")]:
            z.writestr(name + "Info.plist", plistlib.dumps({
                "CFBundleIdentifier": "com.ynalab.app", "CFBundleExecutable": "program", "CFBundleShortVersionString": f"2.0.{build}",
                "CFBundleVersion": str(build), "MinimumOSVersion": "26.0", **extra}))
            z.writestr(name + "program", program)
    return path


class Source(unittest.TestCase):
    def test_versions_and_permissions(self):
        with tempfile.TemporaryDirectory() as folder:
            versions = []
            for build in [*range(1, 14), 13]:
                app = source(ipa(folder, build), f"v2.0.{build}", "someone/yna-lab", versions, "- Prima\n")["apps"][0]
                versions = app["versions"]
        self.assertEqual([v["buildVersion"] for v in versions], [str(n) for n in range(13, 13 - KEEP, -1)])
        self.assertEqual(versions[0]["downloadURL"], "https://github.com/someone/yna-lab/releases/download/v2.0.13/YNALab.ipa")
        self.assertEqual(versions[0]["localizedDescription"], "- Prima")
        self.assertEqual(app["appPermissions"], {"entitlements": ["com.apple.developer.networking.multicast"],
                                                 "privacy": {"NSCameraUsageDescription": "Per vedere", "NSMicrophoneUsageDescription": "Per parlare"}})


if __name__ == "__main__":
    unittest.main()
