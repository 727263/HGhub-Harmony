"""Validate this project's unsigned release layout before uploading a HAP."""
from hashlib import sha256
from pathlib import Path
from struct import unpack_from
from zipfile import ZipFile
import argparse
import json

ROOT = Path(__file__).resolve().parents[1]
RAW = "resources/rawfile/"


def check(condition, reason):
    if not condition:
        raise SystemExit("Rejected: " + reason)


def verify(path):
    version = json.loads((ROOT / "AppScope/app.json5").read_text("utf-8"))["app"]
    profile = (ROOT / "build-profile.json5").read_text("utf-8")
    check("signingConfig" not in profile, "local signing configuration")
    data = path.read_bytes()
    with ZipFile(path) as hap:
        names = set(hap.namelist())
        check(len(names) == len(hap.infolist()), "duplicate ZIP entries")
        # Hvigor emits ordinary ZIP records. A signed HAP adds a block
        # between the last file and the central directory. Reject unknown layouts.
        last = max(hap.infolist(), key=lambda item: item.header_offset)
        n, extra = unpack_from("<HH", data, last.header_offset + 26)
        end = last.header_offset + 30 + n + extra + last.compress_size
        check(not (last.flag_bits & 8) and end == hap.start_dir,
              "signing block or unexpected bytes before central directory")
        check(hap.testzip() is None, "corrupt ZIP entry")
        app = json.loads(hap.read("module.json"))["app"]
        check(app.get("buildMode") == "release" and app.get("debug") is False, "not release")
        for field in ("versionName", "versionCode", "bundleName"):
            check(app[field] == version[field], field + " mismatch")
        check({"ets/modules.abc", "libs/arm64-v8a/libentry.so"} <= names, "incomplete HAP")
        raw = {name for name in names if name.startswith(RAW)}
        check(raw == {RAW + "HPP-LICENSE.txt", RAW + "THIRD-PARTY-LICENSES.txt"},
              "unexpected raw resources")
        for name in raw:
            check(hap.read(name) == (ROOT / "entry/src/main" / name).read_bytes(),
                  "license content differs from source: " + name)
        for name in names:
            check(not name.lower().endswith((".js", ".mjs", ".hap", ".p12", ".p7b",
                                             ".pem", ".cer", ".key", ".keystore")),
                  "unexpected file: " + name)
    print(f"{sha256(data).hexdigest()}  {path.name}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("hap", type=Path)
    verify(parser.parse_args().hap)
