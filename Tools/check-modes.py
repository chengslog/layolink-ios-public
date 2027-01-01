"""Reject stale packaging workflows before dispatch and again before Xcode starts."""
from __future__ import annotations

import argparse
from hashlib import sha256
from pathlib import Path
import re

# Only the two previous-release refs vary. Any other edit requires review of the full template.
TEMPLATE = "ceb57015b21ad71080c6bdf3815e6b4dfc811759aa5559dee48843a1903beb40"
PUBLIC_BUILD = {
    "Tools/check-mac.sh": "dcfb28b6a08996627dc27a8d148a9850b53a92b0d1491d93da84a2f89e3fa81f",
    "Tools/check-device-symbols.py": "b00cb7faef3df15e32423aca5074ad6850a30c63c69227e02d4ca369f89f105a",
    "Tools/package-device.py": "4027bf31d95edfeb472d05e972bb985b9cdf551a3302cb6847b3bfa08b8c491e",
    "Tools/check-public.py": "7e87cfe382614f1935f343aae3d3407c56fff3eee64e30bdf39ee6764a2afb85",
}


def check(root):
    flow = (root / ".github/workflows/ios-check.yml").read_text("utf8")
    ref = r"(?m)^          ref: ([0-9a-f]{40})$"
    pins = re.findall(ref, flow)
    if len(pins) != 2 or pins[0] != pins[1]:
        raise ValueError("expected two identical previous-release commit pins")
    if sha256(re.sub(ref, "          ref: @PREVIOUS@", flow).encode()).hexdigest() != TEMPLATE:
        raise ValueError("unreviewed ios-check.yml or old delivery template, regenerate the public branch")
    if {f.name for f in (root / ".github/workflows").iterdir() if f.suffix.lower() in (".yaml", ".yml")} != {"ios-check.yml"}:
        raise ValueError("unexpected active workflows on the delivery branch")
    for path, expected in PUBLIC_BUILD.items():
        file = root / path
        if file.is_symlink() or sha256(file.read_bytes()).hexdigest() != expected:
            raise ValueError(f"unreviewed public Release build input: {path}")
    print("PASS   Reviewed public jobs, one IPA upload for package/full, encrypted transfer in its own run")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    try:
        check(parser.parse_args().root)
    except (OSError, ValueError) as error:
        raise SystemExit(str(error))
