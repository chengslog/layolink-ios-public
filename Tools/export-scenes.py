"""Export only the named fixture PNG attachments. No simulator logs or data containers."""
import json
from pathlib import Path
import re
import sys

base = Path(sys.argv[1]).resolve()
src = base / "screens"
out = base / "cards"
expected = {"settings","appearance","journal-locked","ledger","ledger-320","ledger-reviewed","ledger-320-reviewed"}
expected.update(f"{page}-{kind}" for page in ("today","tasks","journal") for kind in ("rest","scroll"))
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
            assert data.startswith(b"\x89PNG\r\n\x1a\n") and data[-8:-4] == b"IEND" and len(data) < 10_000_000
            (out / ("test-"+page+".png")).write_bytes(data)
            found.add(page)
        else:
            for value in item.values(): visit(value)

visit(json.loads((src/"manifest.json").read_bytes()))
if expected != found:
    raise SystemExit(f"Missing named layout evidence {sorted(expected-found)}")
print("PASS   Exported", len(found), "named UI test images")
