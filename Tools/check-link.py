"""Windows. Build the actual Go protocol test adapter and talk only to 127.0.0.1."""
from pathlib import Path
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

root = Path(__file__).resolve().parents[1]
projects = Path(os.environ.get("LAYOLINK_PROJECTS", root.parent)).resolve()
repo = projects / "layolink-server"
server = Path(os.environ.get("LAYOLINK_SERVER_SOURCE", repo)).resolve()
desktop = root / "Delivery/Desktop"
if sys.platform != "win32" or not subprocess.check_output(["node", "--version"]).startswith(b"v24."):
    raise SystemExit("Run on Windows with Node 24, Go and Swift installed.")
if not (desktop / "build-bridge.py").is_file():
    raise SystemExit("The companion source bundle belongs in Delivery/Desktop. See LinkSetup.md.")


def run(*args, cwd=root, env=None):
    subprocess.run(args, cwd=cwd, check=True, env=env)


with tempfile.TemporaryDirectory(prefix="layolink-check-") as temp:
    tmp = Path(temp)
    service = tmp / "server"
    service.mkdir()
    # Only tracked source files and embedded web assets. Never copy a volume or live credentials.
    for pattern in ("*.go", "go.mod", "go.sum", "*.mjs"):
        for file in server.glob(pattern):
            shutil.copyfile(file, service / file.name)
    for folder in ("web", "router"):
        if (server / folder).is_dir():
            shutil.copytree(server / folder, service / folder)
    for name in ("store.go", "sync.go", "handoff.go", "packet.go"):
        print("SHA256", name, hashlib.sha256((service/name).read_bytes()).hexdigest(), flush=True)
    adapter = tmp / "adapter.exe"
    run("go", "test", "-c", "-o", adapter, ".", cwd=service)
    legacy = tmp / "legacy.zip"
    run("git", "-C", repo, "archive", "272f2e91099f6a59e8c0a26ba9e6ef38bd711ab3",
        "-o", legacy, "server.mjs", "exchange.mjs", "client.mjs", "drive.mjs")
    with zipfile.ZipFile(legacy) as old:
        old.extractall(tmp / "legacy")
    run("node", "--test", "test.mjs", cwd=service,
        env=dict(os.environ, GO_SERVER=str(adapter), REAL_LEASE="1", LEGACY_SERVER=str(tmp/"legacy/server.mjs")))
    run(sys.executable, desktop / "build-bridge.py")
    version = json.loads((desktop / "Bridge/plugin.json").read_bytes())["version"]
    with zipfile.ZipFile(root / ("Build/LayoLink-NAS-" + version) / "siyuan-chaoxi-link.zip") as package:
        assert package.testzip() is None
        assert set(package.namelist()) == {"index.js", "plugin.json", "README.md", "icon.png", "i18n/zh_CN.json", "i18n/en_US.json"}
        for name in package.namelist():
            assert package.read(name) == (desktop/"Bridge"/name).read_bytes()
    retired = re.compile(r"WebDAV|davFolder|davUser|davPassword|syncOnOpen|If-None-Match|If-Match|\bBasic ", re.I)
    for folder, pattern in ((root/"App", "*.swift"), (root/"Core", "*.swift"), (desktop/"Bridge", "*.js")):
        for file in folder.glob(pattern):
            assert not retired.search(file.read_text("utf8")), file
    run("node", "--check", "Bridge/index.js", cwd=desktop)
    run("node", "transport-test.cjs", cwd=desktop)
    run("node", "check-wire.cjs", cwd=desktop)
    run("node", "Validation/link-vault.cjs")
    run("swiftc", "-swift-version", "5", "-warnings-as-errors", "-whole-module-optimization", "-num-threads", "3",
        *sys.argv[1:], *sorted((root/"Core").glob("*.swift")), root/"Validation/LinkLive.swift", "-o", tmp/"sync.exe")
    for mode in [None, "empty-pc", "empty-phone", "phone-first", "lost-phone", "lost-pc", "race-pc",
                 "race-phone", "conflict", "phone-conflict", "mixed-conflict", "tags", "full-library", "lost-order", "pc-library"]:
        run("node", "Validation/link-live.cjs", adapter, tmp/"sync.exe", *([mode] if mode else []),
            env=dict(os.environ, LAYOLINK_PROJECTS=str(projects)))
    print("PASS   isolated Go server, independent Windows workspaces, iPhone Swift sync core and offline exchange")
