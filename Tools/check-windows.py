"""Run the same domain and navigation code as the iOS app, using Swift for Windows."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def main():
    if sys.platform != "win32":
        raise SystemExit("This check targets Windows. On a Mac, use bash Tools/check-mac.sh.")
    swift = shutil.which("swiftc.exe")
    if not swift:
        raise SystemExit("Swift for Windows is required. See https://www.swift.org/install/windows/manual/")
    core = sorted(map(str, (ROOT / "Core").glob("*.swift")))
    app = sorted(map(str, (ROOT / "App").glob("*.swift")))
    tests = sorted(map(str, (ROOT / "UITests").glob("*.swift")))
    if not (core and app and tests):
        raise SystemExit("Missing application sources.")
    subprocess.run([swift, "--version"], check=True)
    with tempfile.TemporaryDirectory(prefix="ChaoXi-") as tmp:
        binary = str(Path(tmp) / "CheckChaoXi.exe")
        # The unoptimised domain harness keeps nested workspace and assistant
        # snapshots on the main thread. Only this temporary Windows executable
        # needs a larger stack. Keep an explicit caller override if supplied.
        stack = [] if any(arg.lower().startswith(("/stack:", "-stack:")) for arg in sys.argv[1:]) else ["-Xlinker", "/STACK:4194304"]
        build = [swift, "-swift-version", "5", "-warnings-as-errors", "-whole-module-optimization", "-num-threads", "3", *stack, *sys.argv[1:], *core,
                 str(ROOT / "Validation" / "main.swift"), "-o", binary]
        subprocess.run(build, cwd=ROOT, check=True)
        subprocess.run([binary, str(ROOT)], cwd=ROOT, check=True)
    # This parses Swift syntax. Windows cannot resolve Apple SDK types or link an iOS application.
    env = dict(os.environ)
    env.pop("SDKROOT", None)
    share = [str(ROOT / "Share/ShareController.swift"), str(ROOT / "Core/ShareInbox.swift")]
    for sources in (core + app, tests, share):
        subprocess.run([swift, "-frontend", "-parse", "-target", "arm64-apple-ios17.0", *sources],
                       cwd=ROOT, check=True, env=env)
    print(f"PASS   iOS syntax only: {len(core + app)} app source files, {len(tests)} UI test source file(s), native share extension")
    print("PENDING   iOS SDK type checking, device build, simulator tests and device signing")


if __name__ == "__main__":
    main()
