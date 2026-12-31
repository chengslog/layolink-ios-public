"""Check the unsigned Release products and retain only matching symbol bundles."""
import argparse
import hashlib
from pathlib import Path
import re
import subprocess
import zipfile


def output(*args):
    return subprocess.check_output(["xcrun", *map(str, args)], text=True).strip()


def image_id(path):
    ids = re.findall(r"^UUID: ([a-fA-F0-9-]{36}) \(([^)]+)\)", output("dwarfdump", "--uuid", path), re.M)
    if len(ids) != 1 or ids[0][1] != "arm64":
        raise ValueError("Expected one arm64 image")
    return ids[0][0].lower()


def validated(app):
    if app.name != "ChaoXi.app" or app.parent.name != "Release-iphoneos":
        raise ValueError("Expected the Release device product")
    for bundle, exe in [(app, "ChaoXi"), (app / "PlugIns/StudioShare.appex", "StudioShare")]:
        image = bundle / exe
        symbols = app.parent / (bundle.name + ".dSYM")
        dwarf = symbols / "Contents/Resources/DWARF" / exe
        info = symbols / "Contents/Info.plist"
        identity = image_id(image)
        if (identity != image_id(dwarf) or dwarf.stat().st_size < 4096 or not info.is_file()
                or output("lipo", "-archs", image) != "arm64"
                or "LC_CODE_SIGNATURE" in output("otool", "-l", image)
                or any(f.is_symlink() for f in (image, symbols, info, dwarf))):
            raise ValueError("Missing or mismatched device symbols")
        print("RELEASE", exe, "arm64", identity, "sha256", hashlib.sha256(image.read_bytes()).hexdigest(),
              "dwarf-bytes", dwarf.stat().st_size)
        yield info
        yield dwarf


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("app", type=Path)
    parser.add_argument("--archive", type=Path)
    args = parser.parse_args()
    files = list(validated(args.app))
    if args.archive:
        with zipfile.ZipFile(args.archive, "x", compression=zipfile.ZIP_DEFLATED) as archive:
            for path in files:
                archive.write(path, path.relative_to(args.app.parent).as_posix())
        print("SYMBOLS sha256", hashlib.sha256(args.archive.read_bytes()).hexdigest())


if __name__ == "__main__":
    main()
