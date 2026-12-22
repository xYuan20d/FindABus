"""Produce the version used for a build, then sign the exact published APK metadata."""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

STORE = Path("android/app/findabus-release.keystore")
SIGNER = "dfdc16d4d9115677395f82f87b7c4005bccbc2ba42c9c00ce70d1498808221fc"


def require(ok, error):
    if not ok:
        raise ValueError(error)


def read_config():
    cfg = json.loads(Path("update.json").read_text(encoding="utf-8"))
    name, code = cfg["versionName"], cfg["versionCode"]
    require(re.fullmatch(r"[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}", name), "Invalid versionName")
    require(type(code) is int and 0 < code <= 2100000000, "Invalid versionCode")
    require(f"version: {name}+{code}" in Path("pubspec.yaml").read_text().splitlines(),
            "Synchronize update.json and pubspec.yaml versions")
    require(type(cfg["forceUpdate"]) is bool, "forceUpdate must be a boolean")
    notes = cfg["changelog"]
    require(type(notes) is list and 1 <= len(notes) <= 30, "Use 1 to 30 changes")
    for text in [cfg["title"], *notes]:
        require(type(text) is str and text.strip() and not re.search(r"[\x00-\x1f]", text),
                "Use nonempty single-line strings")
        limit = 80 if text == cfg["title"] else 500
        require(len(text.encode("utf-16-le")) <= 2*limit, "Update text too long")
    return {k: cfg[k] for k in ("versionName", "versionCode", "title", "changelog", "forceUpdate")}


def plan(directory, commit):
    cfg = read_config()
    previous = directory / "previous.json"
    if previous.exists():
        old = json.loads(previous.read_text())
        if old["commit"] == commit:
            print("SKIP_RELEASE=true")
            return
        cfg["versionCode"] = max(cfg["versionCode"], old["versionCode"] + 1)
    name, code = cfg["versionName"], cfg["versionCode"]
    require(code <= 2100000000, "Android version code exhausted")
    cfg["commit"] = commit
    (directory / "planned.json").write_text(json.dumps(cfg, ensure_ascii=False))
    (directory / "notes.md").write_text(cfg["title"] + "\n\n" +
        "\n".join("- " + s for s in cfg["changelog"]) + "\n")
    print(f"VERSION_NAME={name}\nVERSION_CODE={code}\nTAG=v{name}-{code}")
    print(f"ASSET=FindABus-{name}-{code}-arm64.apk")


def sign(directory, apk):
    cfg = json.loads((directory / "planned.json").read_text())
    name, code = cfg["versionName"], cfg["versionCode"]
    require(apk.name == f"FindABus-{name}-{code}-arm64.apk", "Wrong asset name")
    badging = subprocess.check_output(["aapt", "dump", "badging", str(apk)], text=True)
    require(f"package: name='cn.findabus.findabus' versionCode='{code}' versionName='{name}'" in badging
            and "application-debuggable" not in badging, "Unexpected package or build")
    cert = subprocess.check_output(["apksigner", "verify", "--print-certs", str(apk)], text=True)
    require("certificate SHA-256 digest: " + SIGNER in cert, "Signing identity has changed")
    cfg["size"] = apk.stat().st_size
    require(0 < cfg["size"] <= 512*1024*1024, "Invalid APK length")
    with apk.open("rb") as stream:
        cfg["sha256"] = hashlib.file_digest(stream, "sha256").hexdigest()
    lines = ["FindABus-Android-v1", str(code), name, str(cfg["forceUpdate"]).lower(),
             str(cfg["size"]), cfg["sha256"], cfg["title"], *cfg["changelog"]]
    cfg["signature"] = subprocess.check_output(["java", "tool/SignUpdate.java"],
        input="\n".join(lines).encode("utf-8")).decode("ascii")
    output = json.dumps(cfg, indent=2, ensure_ascii=False) + "\n"
    require(len(output.encode()) <= 65536, "Manifest too large")
    (directory / "update.json").write_text(output, encoding="utf-8")
    (directory / (apk.name + ".sha256")).write_text(cfg["sha256"] + "  " + apk.name + "\n")


if __name__ == "__main__":
    action = sys.argv[1]
    if action == "plan":
        plan(Path(sys.argv[2]), sys.argv[3])
    elif action == "sign":
        sign(Path(sys.argv[2]), Path(sys.argv[3]))
    elif action == "configure":
        config = json.loads(os.environ["FINDABUS_CONFIG_JSON"])
        require(all(config.get(k) for k in ["SIGN_KEY", "DATA_KEY", "AMAP_ANDROID_KEY"]),
                "Missing CI configuration")
        Path(sys.argv[2]).write_text(json.dumps(config))
        STORE.write_bytes(base64.b64decode(os.environ["ANDROID_KEYSTORE_BASE64"], validate=True))
    else:
        raise ValueError("Unknown operation")
