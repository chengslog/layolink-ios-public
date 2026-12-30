"""Export only the named fixture PNG attachments. No simulator logs or data containers."""
import json
from pathlib import Path
import re
import sys
import struct
import zlib


def scene_ready(path):
    """Reject launch screens using detail in the middle two thirds, excluding status and dock."""
    png = Path(path).read_bytes()
    if not png.startswith(b"\x89PNG\r\n\x1a\n") or png[-8:-4] != b"IEND" or len(png) >= 10_000_000:
        return False
    width, height, depth, mode, compression, filtering, interlace = struct.unpack(">IIBBBBB", png[16:29])
    if not (300 <= width <= 4096 and width < height <= 4096 and depth == 8 and mode in (2, 6)
            and not (compression or filtering or interlace)):
        return False
    blocks = []
    offset = 8
    while offset + 12 <= len(png):
        length = int.from_bytes(png[offset:offset+4], "big")
        if png[offset+4:offset+8] == b"IDAT":
            blocks.append(png[offset+8:offset+8+length])
        offset += length + 12
    pitch = width * (4 if mode == 6 else 3) + 1
    rows = zlib.decompress(b"".join(blocks))
    if len(rows) != pitch * height:
        return False
    # Uniform rows have near-constant PNG filter residuals. Multiple distinct edges on
    # ten independent scanlines avoid accepting just a status bar or the home indicator.
    detailed = 0
    for y in range(height // 6, height * 5 // 6, max(1, height // 350)):
        inner = rows[pitch*y + pitch//8 : pitch*(y+1) - pitch//8]
        if len(set(inner)) >= 20:
            detailed += 1
            if detailed >= 10:
                return True
    return False


def export(directory):
    base = Path(directory).resolve()
    src = base / "screens"
    out = base / "cards"
    expected = {"settings","settings-brand","appearance","journal-locked","ledger","ledger-320","ledger-reviewed","ledger-320-reviewed"}
    expected.update(f"{page}-{kind}" for page in ("today","tasks","journal") for kind in ("rest","scroll"))
    expected.update(f"compact-{page}-dark" for page in ("today","tasks","journal"))
    expected.update({"mixed-review", "settings-amounts", "project-edit", "add-task", "today-evening"})
    expected.update({"route-logbook", "route-today", "route-project", "route-archive"})
    expected.update({"b50-journal-soft", "b50-company-native", "b50-tasks-soft", "b50-today-native",
                     "b50-new-task-soft", "b50-project-native", "b50-settings-scroll-soft", "b50-transfer-soft"})
    expected.update(f"sync-{page}-{kind}" for page in ("today","tasks","journal") for kind in ("normal","large"))
    found = set()

    def visit(item):
        if isinstance(item,list):
            for value in item: visit(value)
        elif isinstance(item,dict):
            if "exportedFileName" in item:
                name = item.get("suggestedHumanReadableName", item.get("name",""))
                match = re.fullmatch(r"Layout49-([a-z0-9-]+)(?:_[0-9]+_[0-9A-Fa-f-]{36})?\.png", name)
                if not match or match[1] not in expected: return
                page = match[1]
                f = (src / item["exportedFileName"]).resolve()
                assert f.parent == src and f.is_file()
                data = f.read_bytes()
                assert scene_ready(f), "Blank or invalid UI capture " + page
                (out / ("test-"+page+".png")).write_bytes(data)
                found.add(page)
            else:
                for value in item.values(): visit(value)

    visit(json.loads((src/"manifest.json").read_bytes()))
    if expected != found:
        raise SystemExit(f"Missing named layout evidence {sorted(expected-found)}")
    print("PASS   Exported", len(found), "named UI test images")


if __name__ == "__main__":
    export(sys.argv[1])
