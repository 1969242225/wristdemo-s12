"""Validate the generated IPA's paired iPhone/watchOS bundle layout.

This is a structural check, not an Apple code signing or hardware test.
"""
from pathlib import PurePosixPath
from zipfile import ZipFile
import argparse
import plistlib
import sys

class ValidationError(ValueError):
    pass

def validate_ipa(path):
    with ZipFile(path) as archive:
        names = set(archive.namelist())
        corrupt = archive.testzip()
        if corrupt:
            raise ValidationError(f"CRC error: {corrupt}")

        def read_plist(name):
            try:
                value = plistlib.loads(archive.read(name))
            except Exception as exc:
                raise ValidationError(f"Invalid or missing Info.plist: {name}") from exc
            if not isinstance(value, dict):
                raise ValidationError(f"Not a dictionary: {name}")
            return value

        def check_executable(root, info):
            executable = info.get("CFBundleExecutable")
            if not isinstance(executable, str) or not executable or PurePosixPath(executable).name != executable:
                raise ValidationError(f"Invalid CFBundleExecutable in {root}")
            entry = root + "/" + executable
            if entry not in names:
                raise ValidationError(f"Missing executable: {entry}")
            with archive.open(entry) as f:
                magic = f.read(4)
            if magic not in {bytes.fromhex(s) for s in (
                "feedface", "cefaedfe", "feedfacf", "cffaedfe",
                "cafebabe", "bebafeca", "cafebabf", "bfbafeca"
            )}:
                raise ValidationError(f"Executable is not Mach-O: {entry}")

        phone_plists = sorted(n for n in names if len(PurePosixPath(n).parts) == 3
                              and n.startswith("Payload/") and n.endswith(".app/Info.plist"))
        if len(phone_plists) != 1:
            raise ValidationError(f"Expected 1 iPhone app, found {len(phone_plists)}")
        phone_plist = phone_plists[0]
        phone_root = phone_plist.removesuffix("/Info.plist")
        watch_plists = sorted(n for n in names if n.startswith(phone_root + "/Watch/")
                              and len(PurePosixPath(n).parts) == 5 and n.endswith(".app/Info.plist"))
        if len(watch_plists) != 1:
            raise ValidationError("Expected exactly 1 embedded Watch/*.app; WatchBridge requires this layout.")
        watch_plist = watch_plists[0]
        watch_root = watch_plist.removesuffix("/Info.plist")
        phone = read_plist(phone_plist)
        watch = read_plist(watch_plist)
        phone_id = phone.get("CFBundleIdentifier")
        watch_id = watch.get("CFBundleIdentifier")
        if not isinstance(phone_id, str) or not phone_id or not isinstance(watch_id, str):
            raise ValidationError("Missing bundle identifiers")
        if not watch_id.startswith(phone_id + "."):
            raise ValidationError("Watch bundle ID does not begin with iPhone bundle ID")
        if watch.get("WKCompanionAppBundleIdentifier") != phone_id:
            raise ValidationError("WKCompanionAppBundleIdentifier does not match iPhone bundle ID")
        if watch.get("WKApplication") is not True:
            raise ValidationError("Watch target is not a modern single-target watchOS app")
        if "iPhoneOS" not in phone.get("CFBundleSupportedPlatforms", []):
            raise ValidationError("iPhone target is not a device build")
        if "WatchOS" not in watch.get("CFBundleSupportedPlatforms", []):
            raise ValidationError("Watch target is not a device build")
        if phone.get("CFBundleVersion") != watch.get("CFBundleVersion"):
            raise ValidationError("iPhone and Watch build versions do not match")
        if phone.get("CFBundleShortVersionString") != watch.get("CFBundleShortVersionString"):
            raise ValidationError("iPhone and Watch marketing versions do not match")
        check_executable(phone_root, phone)
        check_executable(watch_root, watch)
        return {"iPhone": phone_id, "Watch": watch_id, "watch_path": watch_root,
                "iOS_minimum": phone.get("MinimumOSVersion"), "watchOS_minimum": watch.get("MinimumOSVersion")}

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa")
    args = parser.parse_args()
    try:
        result = validate_ipa(args.ipa)
        print("IPA bundle structure: PASS")
        for key, value in result.items():
            print(f"{key}: {value}")
    except (OSError, ValueError) as exc:
        print(f"IPA validation failed: {exc}", file=sys.stderr)
        sys.exit(1)
