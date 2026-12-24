"""Guard public build defaults and required redistribution notices."""
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
def read(path):
    return (root / path).read_text(encoding="utf-8")

if not re.search(r'^    static let defaultAddress = ""$', read("Core/LinkSync.swift"), re.M):
    raise SystemExit("Leave the default sync address empty")
notices = read("Resources/Notices.txt")
for path in ("LICENSE", "LICENSE-lucide.txt"):
    if read(path).strip() not in notices:
        raise SystemExit("Missing bundled license: " + path)
for path in (root / ".github/workflows").glob("*.y*ml"):
    if re.search(r"self-hosted|secrets\s*[.\[]|pull_request_target|LAYOLINK_PUBLISH", read(path), re.I):
        raise SystemExit("Keep private infrastructure outside public workflows")
for path in root.rglob("*"):
    if path.suffix.lower() in {".mobileprovision", ".provisionprofile", ".p12", ".p8", ".pem", ".key"}:
        if path.relative_to(root).parts[0] not in {".git", "Build", "Delivery", "DerivedData"}:
            raise SystemExit("Remove signing material from the public source tree")
print("PASS   Empty sync default, bundled licenses and isolated public workflow")
