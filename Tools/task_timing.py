"""Synthetic main-loop measurements. Emit numeric fixture values only."""
from collections import Counter
from pathlib import Path
import math
import re
import shutil


TEST = "testTaskPageTiming52"
EDITOR_TEST = "testLongTaskListInteraction52"
ROUTES = ("inbox", "today", "logbook", "project", "update", "back")


def editor_events(device, output):
    container = Path(output(["xcrun", "simctl", "get_app_container", device, "com.chengslog.chaoxi", "data"]))
    path = container / "tmp/task-editor-52.txt"
    if not container.is_absolute() or path.is_symlink() or not path.is_file() or path.stat().st_size > 400:
        raise ValueError("missing editor sequence")
    events = path.read_text("ascii").split()
    known = {"focus", "blur", "change", "inside", "outside", "submit", "saved", "rejected", "fade", "recovery", "finish"}
    if not 1 <= len(events) <= 40 or not set(events) <= known:
        raise ValueError("invalid editor sequence")
    print("D52 EDITOR", *events, flush=True)
    actions = [e for e in events if e not in ("focus", "blur", "inside", "fade")]
    if actions[-4:] == ["outside", "saved", "recovery", "finish"]:
        del actions[-2]
    if (actions[-3:] != ["outside", "saved", "finish"] or not actions[:-3]
            or set(actions[:-3]) != {"change"}):
        raise ValueError("incomplete editor sequence")
    return events


def samples(device, output):
    container = Path(output(["xcrun", "simctl", "get_app_container", device, "com.chengslog.chaoxi", "data"]))
    path = container / "tmp/task-timing-52.txt"
    if not container.is_absolute() or path.is_symlink() or not path.is_file() or path.stat().st_size > 10000:
        raise ValueError("timing file missing")
    text = path.read_text("ascii")
    events = []
    for line in text.splitlines():
        if not re.fullmatch(r"(inbox|today|logbook|project|back|update)(?: \d{1,9}){9}", line):
            raise ValueError("unknown timing event")
        name, *values = line.split()
        events.append((name, *map(int, values)))
    expected = Counter({k: 20 if k == "back" else 5 for k in ROUTES})
    if Counter(row[0] for row in events) != expected:
        print("TIMING incomplete counts", dict(Counter(row[0] for row in events)), flush=True)
        raise ValueError("missing or duplicated events")
    return events


def summarize(events, label):
    for name in ROUTES:
        rows = [r for r in events if r[0] == name]
        print("TIMING", label, name, "us(first,peak),ge250,rows(first,total)",
              " ".join(",".join(map(str, r[1:6])) for r in rows), flush=True)
        print("TIMING detail", label, name, "us(rowStart,firstCPU,peakCPU),slideReaders",
              " ".join(",".join(map(str, r[6:])) for r in rows), flush=True)
        if any(r[1] <= 0 or r[2] <= 0 or (name not in ("back", "update") and not r[4]) for r in rows):
            raise ValueError("missing frame or main-loop interval")
        if any(r[7] <= 0 or r[8] <= 0 or (name in ROUTES[:4] and not 0 < r[6] <= r[1]) for r in rows):
            raise ValueError("missing CPU or first row interval")
    for name, rows in [("enter", [r for r in events if r[0] in ROUTES[:4]]),
                       ("back", [r for r in events if r[0] == "back"]),
                       ("update", [r for r in events if r[0] == "update"])]:
        first = sorted(r[1] for r in rows)
        p50, p95 = [first[math.ceil(len(first) * p) - 1] for p in (0.5, 0.95)]
        print("SUMMARY", label, name, "count", len(rows), "p50us", p50, "p95us", p95,
              "maxBusyUs", max(r[2] for r in rows), "busyGe250", sum(r[3] for r in rows), flush=True)


def measured(root, scratch):
    """Make a disposable *profiling* copy. The pinned upgrade seed stays untouched."""
    previous = root / "Build/Previous"
    if "// TASK_TIMING_FIXTURE_BEGIN" in (previous / "App/Tasks.swift").read_text("utf8"):
        import route_profile
        return route_profile.instrument(root, previous, scratch)
    scratch.mkdir()
    for folder in ("Core", "App", "Share", "UITests", "ChaoXi.xcodeproj", "Resources", "Brand"):
        if (previous / folder).is_dir():
            shutil.copytree(previous / folder, scratch / folder)
    for file in ("Info.plist", "Main.xcconfig", "SIWC.entitlements"):
        if (previous / file).is_file():
            shutil.copyfile(previous / file, scratch / file)

    def section(source, left, right):
        if source.count(left) != 1 or source.count(right) != 1:
            raise ValueError("unexpected fixture boundaries")
        return source.split(left, 1)[1].split(right, 1)[0]

    def insert(path, before, after):
        file = scratch / path
        source = file.read_text("utf8")
        if source.count(before) != 1:
            raise ValueError("ambiguous profiling hook")
        file.write_text(source.replace(before, after), "utf8")

    app = "App/Tasks.swift"
    page = "App/TaskPage.swift"
    core = "Core/AppStore.swift"
    tests = "UITests/ChaoXiUITests.swift"
    # Only these explicitly delimited test hooks and one synthetic test are added.
    for path, left, right in (
        (core, "            if oldValue != path {\n", "                // The native back button"),
        (core, '            if test && archive.file.lastPathComponent.hasPrefix("ui-") {\n',
         '                if let n = args.firstIndex(of:"-Scene49")'),
        (page, "    private func complete(_ row: TodoItem) {\n", "        guard active, let current = book.task"),
    ):
        extra = section((root / path).read_text("utf8"), left, right)
        if "TaskTimingProbe" not in extra or len(extra) > 700:
            raise ValueError("unexpected profiling harness")
        insert(path, left, left + extra)
    code = (root / app).read_text("utf8")
    hook = section(code, "    private func toggle() {\n        guard !selecting, !app.isSelecting else { return }",
                   "        let due = scope == .list(.logbook)")
    hook = hook.split("    var body: some View {\n")[-1]
    if "TaskTimingProbe" not in hook or len(hook) > 280:
        raise ValueError("unexpected row hook")
    marker = "        let due = scope == .list(.logbook)"
    insert(app, marker, hook + marker)
    fixture = section(code, "// TASK_TIMING_FIXTURE_BEGIN", "// TASK_TIMING_FIXTURE_END")
    with (scratch / app).open("a", encoding="utf8") as stream:
        stream.write("\n#if DEBUG && targetEnvironment(simulator)\n" + fixture + "\n#endif\n")
    test = section((root / tests).read_text("utf8"), "// TASK_TIMING_TEST_BEGIN", "// TASK_TIMING_TEST_END")
    anchor = "    @MainActor func testTaskPageRoundTrips() {"
    insert(tests, anchor, test.rstrip() + "\n\n" + anchor)
    return scratch / "ChaoXi.xcodeproj"
