"""Export only the named fixture PNG attachments. No simulator logs or data containers."""
import json
from pathlib import Path
import re
import sys
import struct
import time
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
    # Check the original middle region AND the first content band. The simulator
    # can paint the bottom of a card while the entire top is still launch white.
    # The latter test starts below the status bar and excludes the navigation dock.
    def has_detail(start, stop):
        detailed = 0
        for y in range(start, stop, max(1, height // 350)):
            inner = rows[pitch*y + pitch//8 : pitch*(y+1) - pitch//8]
            if len(set(inner)) >= 20:
                detailed += 1
                if detailed >= 10:
                    return True
        return False

    return has_detail(height // 6, height * 5 // 6) and has_detail(height // 8, height * 3 // 8)


def capture_when_ready(path, take, finish, *, sleep=time.sleep, clock=time.monotonic):
    """Wait for the same launch to render. Only a validated frame enters the public directory."""
    # A busy simulator can return several launch frames in a row. Keep the original
    # samples and add a bounded tail, without relaunching or relaxing scene_ready.
    started = clock()
    # Keep a real PNG suffix for simctl, outside the cards/*.png upload path.
    pending = path.parent.parent / ("pending-" + path.name)
    try:
        for attempt, delay in enumerate((3.0, 1.25, 1.75, 2.5, 4.0, 5.0, 5.0, 5.0), 1):
            sleep(delay)
            take(pending)
            elapsed = clock() - started
            if scene_ready(pending):
                # The Home Screen also has plenty of detail if the app exits.
                # A failed simctl terminate must fail the run before publishing.
                finish()
                pending.replace(path)
                print(f"Rendered {path.name} on sample {attempt} at {elapsed:.2f}s", flush=True)
                return
            print(f"Waiting for content in {path.name}, sample {attempt}, {pending.stat().st_size} bytes at {elapsed:.2f}s",
                  flush=True)
            pending.unlink()
    finally:
        pending.unlink(missing_ok=True)
    raise SystemExit("No rendered content for " + path.name)


def export(directory):
    base = Path(directory).resolve()
    src = base / "screens"
    out = base / "cards"
    expected = {"settings","settings-brand","appearance","journal-locked","ledger","ledger-320","ledger-reviewed","ledger-320-reviewed"}
    expected.update(f"{page}-{kind}" for page in ("today","tasks","journal") for kind in ("rest","scroll"))
    expected.update(f"compact-{page}-dark" for page in ("today","tasks","journal"))
    expected.update(f"compact-{page}-end-dark" for page in ("today","tasks","journal"))
    expected.update(f"b50-{page}-end-320" for page in ("company","funds","trade-detail"))
    expected.update({"mixed-review", "settings-amounts", "project-edit", "add-task", "today-evening"})
    expected.update({"route-logbook", "route-today", "route-project", "route-archive"})
    expected.update({"b50-journal-soft", "b50-company-native", "b50-tasks-soft", "b50-today-native",
                     "b50-new-task-soft", "b50-project-native", "b50-settings-scroll-soft", "b50-transfer-soft",
                     "b50-transfer-disabled", "b50-service-authorized-320"})
    expected.update({"b50-journal-locked-320", "b50-today-locked-320",
                     "b50-project-before", "b50-project-expanded", "b50-project-restored"})
    expected.update({"b50-etf-index", "b50-company-form", "b50-quote-close", "b50-new-task-enabled",
                     "b50-trade-segments", "b50-reader-series-320"})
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
