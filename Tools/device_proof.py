"""Build proof shared by the Mac and the operator. No GitHub credentials or publishing."""
from __future__ import annotations

import argparse
import base64
from hashlib import sha256
from io import BytesIO
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import uuid
from zipfile import ZipFile

MIB = 1 << 20
IPA_MAX = 20 * MIB
SYMBOL_MAX = 128 * MIB
IPA = "LayoLink-unsigned.ipa"
APP = "Payload/ChaoXi.app/"
IMAGES = {"ChaoXi": "ChaoXi.app", "StudioShare": "StudioShare.appex"}
PROOF = "IOS_DELIVERY_V1 "
TRANSFER = Path("Build/SymbolTransfer/symbols.cms")
REPO = "chengslog/layolink-ios-public"
REPO_ID = 1509736385
OWNER = "chengslog"
OWNER_ID = 185405229
WORKFLOW = ".github/workflows/ios-check.yml"
WORKFLOW_ID = 466499828
SHA = r"[0-9a-f]{40}"
HEX = r"[0-9a-f]{64}"
TEST_BRANCH = r"verify-ipa-[0-9a-f]{8}"
VERSION = r"(?:0|[1-9][0-9]{0,7})(?:\.(?:0|[1-9][0-9]{0,7})){2}"
BUILD = r"[1-9][0-9]{0,9}"


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def digest(data):
    return sha256(data).hexdigest()


def strict_json(data):
    def unique(items):
        obj = dict(items)
        require(len(obj) == len(items), "duplicate JSON field")
        return obj
    return json.loads(data, object_pairs_hook=unique)


def release_branch(version, build):
    require(re.fullmatch(VERSION, version) and re.fullmatch(BUILD, build)
            and int(build) <= 4294967295, "invalid release version or build")
    return f"daily-{version}-{build}"


def members(archive, limit):
    files = archive.infolist()
    require(0 < len(files) < 4096 and len({f.filename for f in files}) == len(files),
            "empty archive or duplicate ZIP names")
    require(sum(f.file_size for f in files) <= limit, "expanded archive exceeds the limit")
    for f in files:
        kind = stat.S_IFMT(f.external_attr >> 16)
        require(kind in (0, stat.S_IFREG) and f.orig_filename == f.filename and not f.is_dir()
                and not (f.flag_bits & 0x41) and not (f.external_attr & 16)
                and not any(x in ("", ".", "..") for x in f.filename.split("/"))
                and "\\" not in f.filename and ":" not in f.filename, "unsafe or encrypted ZIP member")
    require(archive.testzip() is None, "archive CRC failed")
    return archive.namelist()


def unpack_single(data, filename, limit):
    require(0 < len(data) <= limit + MIB, "artifact ZIP size outside limit")
    with ZipFile(BytesIO(data)) as archive:
        require(members(archive, limit) == [filename] and archive.getinfo(filename).file_size > 0,
                f"artifact root must contain only {filename}")
        return archive.read(filename)


def macho(data, kind=2):
    """Read a thin arm64 MH_EXECUTE (2) or MH_DSYM (10) without executing it."""
    magic, cpu, _, filetype, count, size, _, _ = struct.unpack_from("<8I", data)
    require((magic, cpu, filetype) == (0xfeedfacf, 0x0100000c, kind)
            and 0 < count < 4096 and 32 + size <= len(data), "invalid arm64 Mach-O")
    cursor, ids, versions, sections = 32, [], [], {}
    for _ in range(count):
        cmd, length = struct.unpack_from("<II", data, cursor)
        require(8 <= length <= 32 + size - cursor and length % 8 == 0, "malformed Mach-O command")
        require(cmd != 0x1d, "unexpected code signature")
        if cmd in (0x21, 0x2c):
            require(length >= 20 and struct.unpack_from("<I", data, cursor + 16)[0] == 0, "encrypted executable")
        if cmd == 0x1b:
            require(length == 24, "invalid LC_UUID")
            ids.append(str(uuid.UUID(bytes=data[cursor+8:cursor+24])))
        if cmd == 0x32:
            require(length >= 24, "invalid LC_BUILD_VERSION")
            versions.append(struct.unpack_from("<III", data, cursor + 8))
        if cmd == 0x19:
            n = struct.unpack_from("<I", data, cursor + 64)[0]
            require(length == 72 + 80 * n, "invalid LC_SEGMENT_64")
            for i in range(n):
                key, seg, _, length_in_file, pos = struct.unpack_from("<16s16sQQI", data, cursor + 72 + i * 80)
                if seg.rstrip(b"\0") == (b"__DWARF" if kind == 10 else b"__TEXT"):
                    require(pos + length_in_file <= len(data), "truncated Mach-O section")
                    sections[key.rstrip(b"\0")] = length_in_file
        cursor += length
    require(cursor == 32 + size and len(ids) == 1 and uuid.UUID(ids[0]).int, "missing or duplicate UUID")
    if kind == 10:
        require(sections.get(b"__debug_info", 0) > 1024 and sections.get(b"__debug_line", 0) > 0,
                "incomplete DWARF debug sections")
    else:
        require(len(versions) == 1 and versions[0][:2] == (2, 0x110000) and sections.get(b"__text", 0) > 0,
                "expected iPhoneOS 17.0 arm64 device image with executable code")
    return dict(uuid=ids[0], sha256=digest(data), bytes=len(data), arch="arm64")


def inspect_ipa(data, version, build):
    require(0 < len(data) <= IPA_MAX, "IPA exceeds 20 MiB or is empty")
    with ZipFile(BytesIO(data)) as archive:
        names = members(archive, 256 * MIB)
        for name in names:
            require(name.startswith(APP) and not re.search(
                r"(?i)(?:/(?:PlugIns|_CodeSignature|DWARF)(?:/|$)|\.(?:dSYM|appex|mobileprovision|"
                r"provisionprofile|entitlements|key|p8|p12|pem|cms|zip|ipa)(?:/|$))", name),
                "unexpected extension, symbols or signing data in free IPA")
        info = plistlib.loads(archive.read(APP + "Info.plist"))
        require(info["CFBundleIdentifier"] == "com.chengslog.chaoxi" and info["CFBundleDisplayName"] == "叠应"
                and info["CFBundleExecutable"] == "ChaoXi" and info["CFBundlePackageType"] == "APPL"
                and info["CFBundleSupportedPlatforms"] == ["iPhoneOS"] and info["UIDeviceFamily"] == [1]
                and info["MinimumOSVersion"] == "17.0" and info["DTSDKName"].startswith("iphoneos26."),
                "unexpected bundle identity, device family, minimum OS or SDK")
        require((info["CFBundleShortVersionString"], info["CFBundleVersion"]) == (version, build),
                "IPA version/build differs from the requested release")
        require(all(info.get("NS" + feature + "UsageDescription") for feature in
                    ("Microphone", "SpeechRecognition", "Camera", "FaceID"))
                and not any(info.get(field) for field in ("SIWCLocalTest", "SIWCClientID", "SIWCCallback")),
                "missing purpose strings or unexpected public client configuration")
        require(info["CFBundleIcons"]["CFBundlePrimaryIcon"]["CFBundleIconName"] == "AppIcon"
                and all(archive.getinfo(APP + f).file_size > 0 for f in
                        ("AppIcon60x60@2x.png", "Assets.car", "Notices.txt", "Preview.json")),
                "missing public bundle resources")
        binary = archive.read(APP + "ChaoXi")
        require((archive.getinfo(APP + "ChaoXi").external_attr >> 16) & stat.S_IXUSR
                and b"dynamic_agent_client" in binary and not any(token in binary for token in (
                    b"synthetic_client", b"SIWCLocalTest", b"-ChaoXiScreens", b"-TaskTiming52",
                    b"-TaskRows52", b"-TaskEditor52", b"task-editor-52.txt")), "invalid device executable or test fixture")
        return dict(sha256=digest(data), bytes=len(data), image=macho(binary),
                    bundle=info["CFBundleIdentifier"], minimum=info["MinimumOSVersion"], sdk=info["DTSDKName"])


def inspect_symbols(data, images):
    require(0 < len(data) <= SYMBOL_MAX and set(images) == set(IMAGES), "missing Release images or symbols")
    result = {}
    with ZipFile(BytesIO(data)) as archive:
        names = members(archive, 512 * MIB)
        expected = []
        for name, bundle in IMAGES.items():
            folder = bundle + ".dSYM/Contents/"
            info, dwarf = folder + "Info.plist", folder + "Resources/DWARF/" + name
            expected.extend([info, dwarf])
            require(plistlib.loads(archive.read(info))["CFBundlePackageType"] == "dSYM", "invalid dSYM plist")
            result[name] = macho(archive.read(dwarf), 10)
            require(result[name]["uuid"] == images[name]["uuid"], f"{name} dSYM UUID differs from Release image")
        require(sorted(names) == sorted(expected), "expected exactly the two dSYM plists and DWARF files")
    require(result["ChaoXi"]["uuid"] != result["StudioShare"]["uuid"], "duplicated image UUIDs")
    return dict(sha256=digest(data), bytes=len(data), dwarf=result)


def openssl(*args, data=None):
    # On macOS the system openssl can be LibreSSL. Prefer the runner's Homebrew OpenSSL.
    paths = [f"{base}/opt/openssl@3/bin/openssl" for base in ("/opt/homebrew", "/usr/local")]
    exe = next((p for p in paths if sys.platform == "darwin" and Path(p).is_file()), shutil.which("openssl"))
    require(exe, "OpenSSL 3+ is required for encrypted symbol transport")
    proc = subprocess.run([exe, *map(str, args)], input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    require(proc.returncode == 0, f"OpenSSL {args[0]} failed (check certificate, private key and OpenSSL 3+)")
    return proc.stdout


def read_recipient(value):
    require(0 < len(value) <= 8192, "missing public recipient certificate, use Tools/request-check.py")
    der = base64.b64decode(value, validate=True)
    cert = openssl("x509", "-inform", "DER", "-outform", "PEM", data=der)
    require(openssl("x509", "-outform", "DER", data=cert) == der, "expected one DER public certificate only")
    return cert


def recipient_digest(cert):
    # macOS writes LF while OpenSSL on Windows can emit CRLF for the same certificate.
    return digest(cert.replace(b"\r\n", b"\n"))


def seal(data, cert):
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "recipient.cer"
        path.write_bytes(cert)
        return openssl("cms", "-encrypt", "-binary", "-aes-256-gcm", "-outform", "DER",
                       "-recip", path, "-keyopt", "rsa_padding_mode:oaep",
                       "-keyopt", "rsa_oaep_md:sha256", data=data)


def preflight(env, version, build):
    require(env["GITHUB_REPOSITORY"] == REPO and env["GITHUB_REPOSITORY_ID"] == str(REPO_ID)
            and env["GITHUB_ACTOR"] == env["GITHUB_TRIGGERING_ACTOR"] == OWNER
            and env["GITHUB_ACTOR_ID"] == str(OWNER_ID)
            and env["GITHUB_EVENT_NAME"] == "workflow_dispatch" and env["GITHUB_RUN_ATTEMPT"] == "1"
            and env["GITHUB_REF_TYPE"] == "branch" and re.fullmatch(SHA, env["GITHUB_SHA"]),
            "require trusted first-attempt manual public dispatch")
    branch = env["GITHUB_REF_NAME"]
    require(branch == release_branch(version, build) or re.fullmatch(TEST_BRANCH, branch),
            "expected the release branch or an isolated package test branch")
    return read_recipient(env["SYMBOL_RECIPIENT"])


def seal_build(root, version, build, cert, env):
    products = root / "device/Build/Products/Release-iphoneos"
    app = products / "ChaoXi.app"
    images = {}
    for name, bundle in IMAGES.items():
        executable = (app if name == "ChaoXi" else app / "PlugIns" / bundle) / name
        images[name] = macho(executable.read_bytes())
        dwarf = products / (bundle + ".dSYM") / "Contents/Resources/DWARF" / name
        subprocess.run(["xcrun", "dwarfdump", "--verify", str(dwarf)], stdout=subprocess.DEVNULL, check=True)
    ipa = inspect_ipa((root / "evidence" / IPA).read_bytes(), version, build)
    require(ipa["image"] == images["ChaoXi"], "IPA executable differs from Release product")
    raw = (root / "evidence/device-symbols.zip").read_bytes()
    symbols = inspect_symbols(raw, images)
    encrypted = seal(raw, cert)
    TRANSFER.parent.mkdir(exist_ok=False, parents=True)
    with TRANSFER.open("xb") as target:
        target.write(encrypted)
    proof = dict(run=int(env["GITHUB_RUN_ID"]), attempt=1, sha=env["GITHUB_SHA"], branch=env["GITHUB_REF_NAME"],
                 version=version, build=build, ipa=ipa, images=images, symbols=symbols,
                 recipient=recipient_digest(cert), ciphertext=digest(encrypted))
    print(PROOF + json.dumps(proof, sort_keys=True, separators=(",", ":")))


if __name__ == "__main__":
    from release_versions import VERSION as version, BUILD as build
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("preflight", "seal"))
    parser.add_argument("root", type=Path, nargs="?")
    args = parser.parse_args()
    recipient = preflight(os.environ, version, build)
    if args.action == "seal":
        seal_build(args.root, version, build, recipient, os.environ)
