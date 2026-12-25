"""Reject a successful xcodebuild invocation that silently skipped expected UI test cases."""
import json
import re
from pathlib import Path
import sys

root = Path(__file__).resolve().parents[1]
directory = Path(sys.argv[1])
if len(sys.argv) > 2:
    log = (directory / "simulator.log").read_text(encoding="utf-8", errors="replace")
    for selector in sys.argv[2:]:
        name = selector.rsplit("/", 1)[-1]
        if not re.search(r"Test Case .* " + re.escape(name) + r"\]' passed", log):
            raise SystemExit("Missing successful test: " + name)
    # test-without-building reports TEST EXECUTE, while test reports TEST.
    if not re.search(r"^\*\* TEST (?:EXECUTE )?SUCCEEDED \*\*$", log, re.MULTILINE):
        raise SystemExit("Targeted simulator tests did not succeed")
    print("Targeted UI tests passed:", len(sys.argv) - 2)
    sys.exit(0)
expected = sum(len(re.findall(r"\bfunc\s+test\w+\s*\(", s.read_text(encoding="utf8")))
               for s in (root/"UITests").glob("*.swift"))
if expected == 0:
    raise SystemExit("No UI tests in project.")
summary = directory / "tests.json"
if summary.is_file() and summary.stat().st_size:
    info = json.loads(summary.read_bytes())
    if info.get("failedTests", 0) or info.get("skippedTests", 0) or info.get("passedTests", 0) < expected:
        raise SystemExit("Not all required UI tests passed. Inspect the result bundle.")
    print("Simulator UI tests passed:", info["passedTests"])
else:
    output = (directory/"simulator.log").read_text(encoding="utf-8", errors="replace")
    count = [int(n) for n in re.findall(r"Executed (\d+) tests?, with 0 failures", output)]
    if not count or max(count) < expected or "** TEST SUCCEEDED **" not in output:
        raise SystemExit("Could not confirm the UI test count. Inspect the result bundle.")
    print("UI tests confirmed in simulator log:", max(count))
