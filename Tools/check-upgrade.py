"""Compare the last delivered IPA with the project release and optionally a local NAS feed."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import zipfile

from release_versions import RELEASES, VERSION, BUILD, stable_key


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def inspect(path):
    with zipfile.ZipFile(path) as archive:
        require(archive.testzip() is None, "Damaged IPA")
        info = plistlib.loads(archive.read("Payload/ChaoXi.app/Info.plist"))
    require(info["CFBundleIdentifier"] == "com.chengslog.chaoxi", "Wrong bundle")
    return info["CFBundleShortVersionString"], info["CFBundleVersion"]


def verify_file(path, entry):
    require(entry["size"] == path.stat().st_size, "Source size mismatch")
    with path.open("rb") as stream:
        digest = hashlib.sha256()
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    require(entry["sha256"] == digest.hexdigest(), "Source digest mismatch")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("previous", type=Path)
    parser.add_argument("--candidate", type=Path)
    parser.add_argument("--source", type=Path, help="Local source.json, never a URL")
    args = parser.parse_args()
    previous = inspect(args.previous)
    require(previous == RELEASES[-2], "Previous IPA differs from the penultimate release")
    if args.candidate:
        require(inspect(args.candidate) == (VERSION, BUILD), "Candidate differs from project")
    if args.source:
        apps = json.loads(args.source.read_bytes())["apps"]
        require(len(apps) == 1 and apps[0]["bundleIdentifier"] == "com.chengslog.chaoxi"
                and apps[0].get("marketplaceID") is None, "Expected the private SideStore app")
        versions = apps[0]["versions"]
        latest = versions[0]
        require((latest["version"], latest["buildVersion"]) == (VERSION, BUILD), "Unexpected latest")
        require(stable_key(latest["version"]) > stable_key(previous[0]), "No stable update")
        require(apps[0]["downloadURL"] == latest["downloadURL"], "Download target mismatch")
        if args.candidate:
            verify_file(args.candidate, latest)
        for entry in versions[1:]:
            if (entry["version"], entry["buildVersion"]) == previous:
                verify_file(args.previous, entry)
                break
        print("PASS   Private source version, build and download target")
    print("PASS   Upgrade", *previous, "->", VERSION, BUILD,
          "(candidate IPA)" if args.candidate else "(project metadata only)")


if __name__ == "__main__":
    main()
