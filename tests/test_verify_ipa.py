"""Synthetic fixtures exercise the structure checker; they are never deployable IPAs."""
import plistlib
import sys
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from verify_ipa import ValidationError, validate_ipa

class VerifyIPATests(unittest.TestCase):
    def fixture(self, temp, *, missing_watch=False, mismatch=False, simulator=False, invalid_exec=False, widget=False, bad_widget_id=False):
        file = Path(temp) / "fixture.ipa"
        phone = {"CFBundleIdentifier": "com.wristdemo.installcheck", "CFBundleExecutable": "WristDemo",
                 "CFBundleSupportedPlatforms": ["iPhoneOS"], "CFBundleVersion": "1",
                 "CFBundleShortVersionString": "0.1.0"}
        watch = {"CFBundleIdentifier": phone["CFBundleIdentifier"] + ".watchkitapp",
                 "WKCompanionAppBundleIdentifier": "wrong.id" if mismatch else phone["CFBundleIdentifier"],
                 "CFBundleExecutable": "WristDemoWatch",
                 "WKApplication": True, "CFBundleSupportedPlatforms": ["WatchSimulator" if simulator else "WatchOS"],
                 "CFBundleVersion": "1", "CFBundleShortVersionString": "0.1.0"}
        if widget:
            watch["CFBundleURLTypes"] = [{"CFBundleURLSchemes": ["wristai"]}]
        with ZipFile(file, "w") as z:
            root = "Payload/WristDemo.app"
            z.writestr(root + "/Info.plist", plistlib.dumps(phone))
            z.writestr(root + "/WristDemo", bytes.fromhex("cffaedfe"))
            if not missing_watch:
                w = root + "/Watch/WristDemoWatch.app"
                z.writestr(w + "/Info.plist", plistlib.dumps(watch))
                z.writestr(w + "/WristDemoWatch", b"invalid" if invalid_exec else bytes.fromhex("cffaedfe"))
                if widget:
                    wr = w + "/PlugIns/WristAIComplication.appex"
                    wi = {"CFBundleIdentifier": "wrong.id" if bad_widget_id else watch["CFBundleIdentifier"] + ".startalkwidget",
                          "CFBundleExecutable": "WristAIComplication",
                          "CFBundleSupportedPlatforms": ["WatchOS"], "CFBundleVersion": "1",
                          "CFBundleShortVersionString": "0.1.0",
                          "NSExtension": {"NSExtensionPointIdentifier": "com.apple.widgetkit-extension"}}
                    z.writestr(wr + "/Info.plist", plistlib.dumps(wi))
                    z.writestr(wr + "/WristAIComplication", bytes.fromhex("cffaedfe"))
        return file

    def test_valid_layout(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(validate_ipa(self.fixture(tmp))["Watch"], "com.wristdemo.installcheck.watchkitapp")

    def test_missing_watch(self):
        with tempfile.TemporaryDirectory() as tmp, self.assertRaisesRegex(ValidationError, "embedded Watch"):
            validate_ipa(self.fixture(tmp, missing_watch=True))

    def test_companion_id_mismatch(self):
        with tempfile.TemporaryDirectory() as tmp, self.assertRaisesRegex(ValidationError, "does not match"):
            validate_ipa(self.fixture(tmp, mismatch=True))

    def test_simulator_rejected(self):
        with tempfile.TemporaryDirectory() as tmp, self.assertRaisesRegex(ValidationError, "not a device build"):
            validate_ipa(self.fixture(tmp, simulator=True))

    def test_bad_executable_rejected(self):
        with tempfile.TemporaryDirectory() as tmp, self.assertRaisesRegex(ValidationError, "not Mach-O"):
            validate_ipa(self.fixture(tmp, invalid_exec=True))

    def test_valid_widget(self):
        with tempfile.TemporaryDirectory() as tmp:
            result = validate_ipa(self.fixture(tmp, widget=True), require_widget=True)
            self.assertEqual(result["WidgetKit"], ["com.wristdemo.installcheck.watchkitapp.startalkwidget"])

    def test_missing_required_widget(self):
        with tempfile.TemporaryDirectory() as tmp, self.assertRaisesRegex(ValidationError, "embedded Watch WidgetKit"):
            validate_ipa(self.fixture(tmp), require_widget=True)

    def test_bad_widget_id(self):
        with tempfile.TemporaryDirectory() as tmp, self.assertRaisesRegex(ValidationError, "Widget ID"):
            validate_ipa(self.fixture(tmp, widget=True, bad_widget_id=True), require_widget=True)

if __name__ == "__main__":
    unittest.main()
