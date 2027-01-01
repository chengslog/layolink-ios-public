"""Synthetic task-route controls. Instrument disposable UI copies only."""
from __future__ import annotations

from collections import Counter
import hashlib
from pathlib import Path
import re
import shutil
import subprocess
import time
import uuid

CONTROL = "testTaskRouteControls53"
INSPECT = "testTaskRouteLookups53"
DEFERRED = "testTaskRouteDeferredQueries53"
TAP_MODES = ("taps", "deferred")
BUNDLE = "com.chengslog.chaoxi"
KEYS = ("inbox", "today", "logbook", "project", "someday")
FIELDS = """
first firstCPU timestamp targetTick wait waitCPU body row rowCPU lastRow lastRowCPU
label lastLabel geometry geometryCPU lastGeometry firstRows unique mounted visible layouts rows allUnique
labels passes groups sections directory dataCalls cold data dataCPU slides slideCost drops dropCost positions
peak peakCPU worstCPU slow pre post late cpuSlow busy busyCPU nested stable nav transitions
ticks gap slowTicks tickCost scroll lastScroll scrollStable scrollPeak scrollSlow scrollRows
elapsed totalCPU interrupted
fresh firstActions firstMarks firstAreas actions marks areas endMounted endVisible
""".split()
WORK = ("rows unique labels areas layouts positions passes sections slots sectionCPU dataCalls dataCPU "
        "progressCalls progressCPU").split()
PHASES = "start delayed wake wakeCPU wakes earlyWait earlyCPU earlyRows earlyLayouts".split() + [
    phase + "_" + key for phase in ("wait", "first", "end") for key in WORK]


def tap_hooks(old):
    """Surround the three real operations without issuing any extra AX queries."""
    result = old
    for tap, first_query, last_query in (
        ('tap(app, entry)', r'let row = find(app, "task.\(key)-0")', "XCTAssertTrue(row.isHittable)"),
        (r'tap(app, "check.inbox-\(i)")', r'XCTAssertTrue(app.buttons["task.inbox-\(i)"].waitForNonExistence(timeout: 4))',
         r'XCTAssertTrue(find(app, "task.inbox-\(i + 1)").isHittable)'),
        ('tap(app, "back")', None, 'XCTAssertTrue(find(app, entry).exists)'),
    ):
        lines = [tap, *([first_query] if first_query else []), last_query]
        indent = " " * (24 if "check.inbox" in tap else 16)
        join = "\n" + indent
        if result.count(join.join(lines)) != 1:
            raise ValueError("timing test changed")
        # Back performs find and exists together. An empty first interval
        # there is intentional. Keep the original post-assertion wait.
        result = result.replace(join.join(lines), join.join([
            "tapClock53 = []", tap, "stamp53()", *lines[1:-1], "stamp53()", last_query, "stamp53()",
            "Thread.sleep(forTimeInterval: 2.65)", "emitClock53()"]))
    return result


def instrument(root, source, scratch):
    """Add the exact same hooks to both versions. Never touch either checkout."""
    scratch.mkdir()
    for d in ("App", "Core", "Share", "Resources", "Brand", "ChaoXi.xcodeproj", "UITests"):
        if (source / d).is_dir():
            shutil.copytree(source / d, scratch / d, ignore=shutil.ignore_patterns("xcuserdata", "project.xcworkspace"))
    for name in ("Info.plist", "Main.xcconfig", "SIWC.entitlements"):
        if (source / name).is_file():
            shutil.copyfile(source / name, scratch / name)

    def edit(name, before, after):
        file = scratch / name
        s = file.read_text("utf8")
        if s.count(before) != 1:
            raise ValueError("ambiguous simulator-only profiling hook: " + name)
        file.write_text(s.replace(before, after), "utf8")

    def after(name, anchor, line):
        edit(name, anchor, anchor + "\n" + line)

    def before(name, anchor, line):
        edit(name, anchor, line + "\n" + anchor)

    core = "Core/AppStore.swift"
    tasks = "App/Tasks.swift"
    page = "App/TaskPage.swift"
    touch = "App/Touch.swift"
    tests = "UITests/ChaoXiUITests.swift"
    for path, start, end in [(tasks, "// TASK_TIMING_FIXTURE_BEGIN", "// TASK_TIMING_FIXTURE_END"),
                             (tests, "// TASK_TIMING_TEST_BEGIN", "// TASK_TIMING_TEST_END")]:
        def region(folder):
            value = (folder / path).read_text("utf8")
            if value.count(start) != 1 or value.count(end) != 1:
                raise ValueError("expected a single synthetic measurement fixture")
            return value.split(start)[1].split(end)[0].strip("\n")
        if region(root) != region(scratch):
            raise ValueError("fixture or measurement method changed between releases")

    # Run exactly the same real swipe and return on the predecessor as on
    # the candidate. Only a test method is imported into the disposable copy.
    source_tests = (root / tests).read_text("utf8")
    signature = "    @MainActor func " + CONTROL + "() {"
    if source_tests.count(signature) != 1:
        raise ValueError("ambiguous scroll probe")
    begin = source_tests.index(signature)
    method = source_tests[begin:source_tests.index("\n    }\n", begin) + 6]
    compiled_tests = (scratch / tests).read_text("utf8")
    if signature not in compiled_tests:
        before(tests, "    // TASK_TIMING_TEST_BEGIN", method + "\n")
    elif compiled_tests.count(signature) != 1 or method not in compiled_tests:
        raise ValueError("inconsistent scroll operation")

    # The additional selector calls the original method unchanged. Copy its
    # test-only switch to the predecessor too, never to the upgrade seed.
    marker = "    // TASK_TIMING_TEST_BEGIN"
    start = "    @MainActor private var deferQueries53 = false"
    signature = "    @MainActor func " + DEFERRED + "() {"
    if source_tests.count(signature) != 1 or source_tests.count(start) != 1:
        raise ValueError("ambiguous deferred control")
    wrapper = source_tests[source_tests.index(start):source_tests.index("\n    }\n", source_tests.index(signature)) + 6]
    delay = '        if deferQueries53 && id != "tab.tasks" { Thread.sleep(forTimeInterval: 3) }'
    nav = '        let isNavRow = id.hasPrefix("folder.project.") || id.hasPrefix("folder.area.")'
    if start not in compiled_tests and DEFERRED not in compiled_tests and delay not in compiled_tests:
        before(tests, marker, wrapper + "\n")
        before(tests, nav, delay)
    elif compiled_tests.count(wrapper) != 1 or compiled_tests.count(delay) != 1:
        raise ValueError("inconsistent deferred control")

    # Use the same monotonic clock as the app on this simulator. Only the
    # disposable runner sees clock origins. Export relative durations below.
    before(tests, start, """    @MainActor private var tapClock53: [Int]? = nil
    @MainActor private var tapIndex53 = 0
    @MainActor private var retry53 = 0
    @MainActor private func stamp53() {
        tapClock53?.append(Int((CACurrentMediaTime() * 1e6).rounded()))
    }
    @MainActor private func emitClock53() {
        guard let marks = tapClock53 else { return }
        tapIndex53 += 1
        print("ROUTE_CLOCK", tapIndex53, retry53, marks.map { String($0) }.joined(separator: " "))
        tapClock53 = nil
        retry53 = 0
    }
""")
    edit(tests, "        control.tap()\n" + delay + "\n" + nav,
         "        stamp53()\n        control.tap()\n        stamp53()\n" + delay + "\n        stamp53()\n" + nav)
    after(tests, "            && control.exists && !control.frame.isEmpty && control.isHittable {",
          "            retry53 = 1")
    edit(tests, '["-TaskRows52", "-TaskTiming52"]',
         '["-TaskRows52", "-TaskTiming52", "-RouteTrace53", deferQueries53 ? "deferred" : "taps"]')
    s = (scratch / tests).read_text("utf8")
    old = s.split("// TASK_TIMING_TEST_BEGIN", 1)[1].split("// TASK_TIMING_TEST_END", 1)[0]
    edit(tests, old, tap_hooks(old))

    after(core, '                    workspace.prepareTaskRows(on: day)',
          '                    if args.contains("-InspectRoutes53") {\n'
          '                        let marker = FileManager.default.temporaryDirectory.appendingPathComponent("route-inspect.pid")\n'
          '                        try Data(String(ProcessInfo.processInfo.processIdentifier).utf8).write(to: marker, options: .atomic)\n'
          '                    }')
    after(core, '                    if args.contains("-TaskTiming52") { TaskTimingProbe.start() }',
          '                    if args.contains("-TaskTiming52") { RouteTrace53.start(self, arguments: args) }')
    after(core, "    func pageBuckets(_ scope: TaskScope, filter: String?, adding: TaskDraft?) -> [TaskBucket] {",
          "        let traceStamp = RouteTrace53.current?.open()\n"
          "        defer { RouteTrace53.current?.data(traceStamp) }")
    after(core, "    func taskProgress(_ scope: TaskScope) -> (done: Int, total: Int, ratio: Double) {",
          "        let progressStart53 = RouteTrace53.current?.open()\n"
          "        defer { RouteTrace53.current?.progress(progressStart53) }")
    before(core, "        let result = workspace.buckets(scope, day: date, filter: filter, adding: adding, source: taskSource())",
           "        RouteTrace53.current?.miss()")
    after(tasks, "    mutating func prepareTaskRows(on day: DayBoundary) {",
          '        let traceArgs = ProcessInfo.processInfo.arguments\n'
          '        let control = traceArgs.firstIndex(of: "-RouteTrace53").flatMap { traceArgs.indices.contains($0+1) ? traceArgs[$0+1] : nil }')
    edit(tasks, "            for i in 0..<count {\n                var row = TodoItem(id: \"\\(key)-\\(i)\"",
         "            for i in 0..<(control == \"short\" ? min(12, count) : count) {\n"
         "                var row = TodoItem(id: \"\\(key)-\\(i)\"")
    edit(tasks, "row.completedDate = day.start - Int64(i) * 1000",
         'row.completedDate = day.start - Int64(i) * (control == "dates" ? 86400000 : 1000)')
    after(tasks, "        busyCPU = startCPU",
          "        RouteTrace53.current?.begin(target, wall: started, cpu: startCPU)")
    after(tasks, "    private func observe(_ activity: CFRunLoopActivity) {",
          "        if activity == .beforeWaiting { RouteTrace53.current?.sleep() }")
    edit(tasks, 'if rows > 0 || event == "back" || event == "update" { ready = true }',
         'if rows > 0 || event == "back" || event == "update" || event == "someday" { ready = true }')
    after(tasks, "        slideReaders = activeSlideReaders()",
          "        RouteTrace53.current?.primary(first: first, cpu: firstCPU, timestamp: link?.timestamp ?? 0,"
          " target: link?.targetTimestamp ?? 0)")
    after(tasks, "            let _ = TaskTimingProbe.active?.rowBody(scope: scope, simple: simple)",
          "            let _: Void? = simple ? nil : RouteTrace53.current?.row(row.id)")
    before(tasks, "                if swipeEnabled, let onSchedule { Button(\"选择时间\", action: onSchedule) }",
           "                let _ = RouteTrace53.current?.actionGroup()")
    before(tasks, "                guard swipeEnabled else { return [:] }",
           "                if Thread.isMainThread { MainActor.assumeIsolated { RouteTrace53.current?.slideArea() } }")
    before("App/Styles.swift", "        let size: CGFloat = checklist ? TaskCardLayout.checkMark : 18",
           "        let _ = RouteTrace53.current?.tickMark()")
    before(tasks, "        let hasSubtitle = context != nil || due != nil || evening",
           "        let _ = RouteTrace53.current?.label()")
    before(tasks, '        let hint = app.prefs.hideProgress ? "列表与项目"',
           "        let _ = RouteTrace53.current?.directory()")
    before(tasks, "            let frames = areas.mapValues { area in",
           "            let traceStart = RouteTrace53.current?.open()")
    before(tasks, "            TouchReader(\n                onSlide: { dx in",
           "            let _ = RouteTrace53.current?.slides(traceStart, frames: frames)")
    after(page, "    private func listBody(_ reader: ScrollViewProxy, height: CGFloat) -> some View {\n"
          "        let groups = closingGroups ?? completing ?? buckets",
          "        RouteTrace53.current?.page(groups.count)")
    before(page, "        let projectGroup = isProject\n        let showingDone = showsCompleted(for: group)",
           "        let sectionStart53 = RouteTrace53.current?.open()")
    after(page, "        let slots = TaskSlots(group: group, showDone: showingDone)",
          "        RouteTrace53.current?.section(sectionStart53)")
    after(page, "                    ForEach(slots) { slot in",
          "                        let _ = RouteTrace53.current?.slot()")
    before(touch, "                    let frames = anchors.mapValues { anchor in",
           "                    let traceStart = RouteTrace53.current?.open()")
    before(touch, "                    Color.clear.preference(key: RowPositions.self, value: frames)",
           "                    let _ = RouteTrace53.current?.drops(traceStart)")
    after("App/ChaoXiApp.swift", "            .onPreferenceChange(RowPositions.self) { positions in",
          "                RouteTrace53.current?.positions()")
    fragment = root / "Validation/RouteTrace.swift.fragment"
    with (scratch / tasks).open("a", encoding="utf8") as out:
        out.write("\n" + fragment.read_text("utf8") + "\n")
    print("ROUTE probe", hashlib.sha256(fragment.read_bytes()).hexdigest(), flush=True)
    return scratch / "ChaoXi.xcodeproj"


def events(path, kind, fields):
    if not path.is_file() or path.is_symlink() or path.stat().st_size > 90000:
        raise ValueError("missing numeric probe evidence")
    values = []
    prefix = r" [1-9][0-9]{0,15}" if fields == PHASES else ""
    route_prefix = r"(?:inbox|today|logbook|project|someday|back|update)" + prefix
    pattern = re.compile(route_prefix + r"(?: -?[0-9]{1,10}){" + str(len(fields) - bool(prefix)) + "}")
    for line in path.read_text("ascii").splitlines():
        if not pattern.fullmatch(line):
            raise ValueError("unknown route evidence")
        route, *row = line.split()
        values.append((route, dict(zip(fields, map(int, row)))))
    if kind in TAP_MODES:
        expected = [key for k in KEYS[:-1] for i in range(5)
                    for key in [k, *(["update"] * 5 if k == "inbox" and i == 4 else []), "back"]]
    elif kind == "moves":
        expected = ["inbox", "back", "logbook", "back"]
    else:
        routes = ("logbook",) if kind == "dates" else KEYS
        expected = [key for i in range(5) for j in range(len(routes))
                    for key in [routes[(i+j) % len(routes)], "back"]]
    if [k for k, _ in values] != expected:
        print("ROUTE incomplete", kind, len(values), len(expected), flush=True)
        raise ValueError("incomplete route sequence")
    return values


def clock_line(clocks, line):
    """Consume test-process markers privately. Never forward a raw clock or XCTest log."""
    marker = re.fullmatch(r"ROUTE_CLOCK ([1-9][0-9]?) ([01])((?: [1-9][0-9]{0,15}){6})", line)
    if not marker or int(marker[1]) != len(clocks) + 1 or len(clocks) >= 45:
        raise ValueError("unexpected query clock")
    clocks.append((int(marker[2]), *map(int, marker[3].split())))


def tap_phases(tmp, label, mode, trace, clocks):
    phases = events(tmp / "route-phases-53.txt", mode, PHASES)
    if not clocks or len(clocks) != len(phases) or len(trace) != len(phases):
        raise ValueError("missing query clocks")
    previous = 0
    for i, ((target, m), (observed, p), (retry, *marks)) in enumerate(zip(trace, phases, clocks), 1):
        start = p["start"]
        press, returned, helper, find, resolved, done = [mark - start for mark in marks]
        if (observed != target or p["delayed"] != int(mode == "deferred") or
                retry and target != "project" or marks != sorted(marks) or marks[0] <= previous or
                press > 0 or done < 0 or (mode == "deferred" and helper - returned < 2_995_000)):
            raise ValueError("misaligned tap phases")
        previous = marks[-1]
        valid_wake = (m["wait"] <= p["wake"] <= m["first"] and m["waitCPU"] <= p["wakeCPU"] <= m["firstCPU"]
                      if p["wakes"] else p["wake"] == p["wakeCPU"] == 0)
        if (not 0 < m["wait"] <= m["first"] or not 0 < m["waitCPU"] <= m["firstCPU"] or
                not 0 < p["earlyWait"] <= m["wait"] or not 0 < p["earlyCPU"] <= m["waitCPU"] or
                p["earlyRows"] > p["wait_rows"] or p["earlyLayouts"] > p["wait_layouts"] or
                min(p.values()) < 0 or not valid_wake):
            raise ValueError("missing phase boundary")
        for key in WORK:
            if not p["wait_" + key] <= p["first_" + key] <= p["end_" + key]:
                raise ValueError("decreasing work counters")
        for key, original in (("rows", "firstRows"), ("unique", "unique"), ("areas", "firstAreas"),
                              ("layouts", "layouts")):
            if p["first_" + key] != m[original]:
                raise ValueError("inconsistent display counters")
        for key in ("rows", "labels", "areas", "positions", "sections", "passes", "dataCalls", "dataCPU"):
            if p["end_" + key] != m[key]:
                raise ValueError("inconsistent settle counters")
        if p["end_unique"] != m["allUnique"] or p["end_layouts"] != m["slides"] + m["drops"]:
            raise ValueError("inconsistent settled rows")
        # AX calls implicit in XCUIElement.tap() cannot be separated here.
        # For project taps, the helper itself checks for a retry before find.
        query = helper if target == "project" else find

        def overlap(left, right):
            return max(0, min(done, right) - max(query, left))

        print("PHASE", label, mode, target, i, retry, press, returned, helper, find, resolved, done,
              p["earlyWait"], p["earlyCPU"], p["earlyRows"], p["earlyLayouts"],
              p["wake"], p["wakeCPU"], p["wakes"], overlap(0, m["wait"]),
              overlap(m["wait"], m["first"]), overlap(m["first"], m["elapsed"]), flush=True)
        for phase, prior in (("wait", None), ("first", "wait"), ("end", "first")):
            print("WORK", label, mode, target, i, phase,
                  *(p[phase + "_" + k] - (p[prior + "_" + k] if prior else 0) for k in WORK), flush=True)


def collect(tmp, label, mode, *, clocks=None):
    core = events(tmp / "task-timing-52.txt", mode,
                  "first peak slow firstRows rows rowStart firstCPU peakCPU readers".split())
    if mode == "quiet":
        for route, row in core:
            if min(row["first"], row["peak"], row["firstCPU"], row["peakCPU"]) <= 0:
                raise ValueError("missing light probe")
            print("QUIET", label, mode, route, *row.values(), flush=True)
        return
    trace = events(tmp / "route-53.txt", mode, FIELDS)
    invalid = Counter()
    for (target, m), (observed, light) in zip(trace, core):
        print("ROUTE", label, mode, target, *m.values(), flush=True)
        if target != observed or abs(m["first"] - light["first"]) > 1 or abs(m["firstCPU"] - light["firstCPU"]) > 1:
            invalid["alignment"] += 1
        if min(m[k] for k in ("first", "firstCPU", "wait", "peak", "peakCPU", "elapsed")) <= 0:
            invalid["clock"] += 1
        if m["pre"] + m["post"] != m["slow"] or m["post"] < m["late"] or m["peakCPU"] > m["peak"] + 5000:
            invalid["interval"] += 1
        if target in KEYS[:-1] and not (0 < m["row"] <= m["first"] and m["firstRows"] >= m["unique"] > 0):
            invalid["rows"] += 1
        if target in KEYS[:-1] and not (0 < m["visible"] <= m["mounted"] and m["geometry"] > 0):
            invalid["viewport"] += 1
        if mode != "moves" and (m["interrupted"] or m["elapsed"] < m["first"] + 1_290_000):
            invalid["settle-window"] += 1
        if mode == "moves" and target != "back" and not (0 < m["scroll"] < m["scrollStable"]):
            invalid["scroll"] += 1
        if m["fresh"] < m["first"] or m["fresh"] > m["elapsed"]:
            invalid["fresh-tick"] += 1
        if m["stable"] < m["first"] or m["ticks"] < 3:
            invalid["stable"] += 1
    if invalid:
        print("ROUTE rejected", mode, dict(invalid), flush=True)
        raise ValueError("route markers incomplete")
    if mode in TAP_MODES:
        tap_phases(tmp, label, mode, trace, clocks)
    print("ROUTE verified", label, mode, len(trace), flush=True)


def container(device, output):
    base = Path(output(["xcrun", "simctl", "get_app_container", device, BUNDLE, "data"]))
    if not base.is_absolute() or base.is_symlink() or not (base / "tmp").is_dir():
        raise ValueError("expected isolated simulator")
    return base / "tmp"


def summarize_stack(profile):
    """Sum non-overlapping main thread self samples, grouping only fixed symbol classes."""
    nodes, bins = [], []
    total = 0
    for line in profile.splitlines():
        top = re.fullmatch(r"\s*(\d+) Thread[_ ][^ ]+.*", line)
        if top:
            if total:
                break
            if "com.apple.main-thread" in line or "Main Thread" in line:
                total = int(top[1])
            continue
        if not total:
            continue
        if line.startswith(("Total number in stack", "Sort by top", "Binary Images:")):
            break
        found = re.match(r"^([ +!:|]*)\b([1-9]\d*) (.+?)\s+\(in ([^)]+)\)", line)
        if not found:
            continue
        depth = len(found[1])
        while nodes and depth <= nodes[-1][0]:
            nodes.pop()
        symbol, binary = found[3], found[4]
        if any(token in symbol for token in ("mach_msg", "kevent", "semaphore_wait", "ulock_wait", "psynch_")):
            kind = "waiting"
        elif "ChaoXi" in binary:
            kind = "app"
        elif "AttributeGraph" in binary:
            kind = "graph"
        elif any(t in binary for t in ("SwiftUI", "CoreUI")):
            kind = "swiftui"
        elif "QuartzCore" in binary or "CoreAnimation" in binary:
            kind = "render"
        elif "UIKit" in binary:
            kind = "uikit"
        elif "libswift" in binary:
            kind = "runtime"
        elif "CoreText" in binary or "TextInput" in binary:
            kind = "text"
        elif any(t in binary for t in ("Accessibility", "AXRuntime")):
            kind = "accessibility"
        else:
            kind = "other"
        path = nodes[-1][2] if nodes else ()
        if kind == "waiting":
            path = ("waiting",)
        elif any(t in symbol for t in ("sizeThatFits", "placeSubview", "placeChildren", "LayoutComputer",
                                      "LayoutEngine", "LayoutProxy", "LayoutSubview", "updateLayout")):
            path = ("layout",)
        elif "TaskLine" in symbol or "TaskPage" in symbol:
            path = ("row",)
        elif "Preference" in symbol or "Anchor" in symbol:
            path = ("preference",)
        elif "DisplayList" in symbol or "RenderBox" in symbol:
            path = ("paint",)
        elif "TaskDirectory" in symbol or "HomeFeed" in symbol:
            path = ("directory",)
        elif "updateBody" in symbol or "DynamicBody" in symbol:
            path = ("body",)
        if nodes:
            nodes[-1][1][0] -= int(found[2])
        ax = (bool(nodes) and nodes[-1][1][3]) or kind == "accessibility" or any(
            word in symbol.lower() for word in ("accessibility", "xcax", "axelement", "xctelement", "axruntime"))
        node = [int(found[2]), kind, path[0] if path else "other", ax]
        nodes.append((depth, node, path))
        bins.append(node)
    if not total or not nodes or any(row[0] < 0 for row in bins) or sum(n for n, *_ in bins) != total:
        return None
    layers, functions = Counter(), Counter()
    seen_ax = 0
    for count, layer, category, ax in bins:
        layers[layer] += count
        functions[category] += count
        if ax and layer != "waiting":
            seen_ax += count
    return total, layers, functions, seen_ax


def sample_process(pid, folder):
    # Profile only the PID returned by the fresh simulator launch. Raw samples
    # stay inside the runner's temporary directory and are never printed.
    path = folder / "simulation.sample"
    try:
        if not Path("/usr/bin/sample").exists():
            return
        proc = subprocess.run(["/usr/bin/sample", pid, "16", "8", "-file", str(path)],
                              timeout=150, capture_output=True)
        if proc.returncode or not path.is_file():
            print("PROFILE unavailable", proc.returncode, flush=True)
            return
        data = summarize_stack(path.read_text("utf8", errors="replace"))
        if not data:
            print("PROFILE unverified", flush=True)
            return
        print("PROFILE verified", data[0], flush=True)
        print("PROFILE accessibility-path", data[3], "active", data[0] - data[1]["waiting"], flush=True)
        for name, counters in zip(("layer", "path"), data[1:]):
            print("PROFILE", name, *[k + "=" + str(v) for k, v in sorted(counters.items())], flush=True)
    except (OSError, subprocess.SubprocessError) as exc:
        print("PROFILE unavailable", type(exc).__name__, flush=True)
    finally:
        path.unlink(missing_ok=True)


def sample_inspection(device, output, folder):
    """Sample only the binary in this disposable simulator's tested bundle."""
    try:
        tmp = container(device, output)
        marker = tmp / "route-inspect.pid"
        if not marker.is_file() or marker.is_symlink() or marker.stat().st_size > 10:
            raise ValueError("missing fixture process")
        value = marker.read_text("ascii")
        if not re.fullmatch(r"[1-9]\d{1,8}", value):
            raise ValueError("invalid process")
        installed = Path(output(["xcrun", "simctl", "get_app_container", device, BUNDLE, "app"]))
        executable = Path(output(["/bin/ps", "-ww", "-p", value, "-o", "comm="]))
        if not installed.is_absolute() or not executable.is_absolute() or \
                (installed / "ChaoXi").resolve(strict=True) != executable.resolve(strict=True):
            raise ValueError("fixture process mismatch")
        print("PROFILE isolated lookup", flush=True)
        sample_process(value, folder)
    except (ValueError, OSError, subprocess.SubprocessError) as err:
        print("PROFILE lookup unavailable", type(err).__name__, flush=True)


def drag_status(tmp):
    """Forward no app log lines, only recognized synthetic gesture counters."""
    log = tmp / "cx-lift-test.log"
    if not log.is_file() or log.is_symlink() or log.stat().st_size > 50000:
        return
    recent = []
    for line in log.read_text("ascii").splitlines():
        m = re.fullmatch(r"(touch|lift|drop) y=(-?\d{1,5}) (?:hit|active|target)=(true|false)(?: frames=(\d{1,5}))?", line)
        if m:
            recent.append([("touch", "lift", "drop").index(m[1]) + 1, int(m[2]), int(m[3] == "true"), int(m[4] or 0)])
        elif line == "cancel":
            recent.append([4, 0, 0, 0])
    for counts in recent[-5:]:
        print("D52 LIFT", *counts, flush=True)


def auto(device, output, folder, mode, label):
    start = time.monotonic()
    args = ["xcrun", "simctl", "launch", "--terminate-running-process", device, BUNDLE,
            "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-ChaoXiScreens",
            "-TestStorage", str(uuid.uuid4()).upper(), "-TaskRows52", "-TaskTiming52", "-RouteTrace53", mode]
    match = re.fullmatch(re.escape(BUNDLE) + r": ([1-9][0-9]+)", output(args))
    if not match:
        raise ValueError("unexpected fixture launch")
    pid = match[1]
    try:
        tmp = container(device, output)
        end = tmp / "route-53.done"
        if mode == "sample":
            sample_process(pid, folder)
            return
        sizes = []
        while time.monotonic() - start < 300:
            if end.is_file() and not end.is_symlink() and end.stat().st_size <= 40:
                if end.read_bytes() == (mode + (" 10" if mode == "dates" else " 50")).encode("ascii"):
                    collect(tmp, label, mode)
                    print("RESIDENT", label, mode, *sizes, flush=True)
                    return
            value = subprocess.run(["/bin/ps", "-p", pid, "-o", "rss="], capture_output=True, timeout=8, text=True)
            if value.returncode != 0 or not value.stdout.strip().isdigit():
                raise ValueError("synthetic process missing")
            sizes.append(int(value.stdout.strip()))
            time.sleep(1.7)
        raise ValueError("missing automatic samples")
    finally:
        subprocess.run(["xcrun", "simctl", "terminate", device, BUNDLE], capture_output=True, timeout=30)


def controls(device, output, folder, label, sample):
    failed = []
    for mode in ["full", "short", "quiet", "dates"] + (["sample"] if sample else []):
        print("ROUTE begin", label, mode, flush=True)
        try:
            auto(device, output, folder, mode, label)
        except (ValueError, OSError, subprocess.SubprocessError) as exc:
            print("ROUTE missing", label, mode, type(exc).__name__, flush=True)
            if mode != "sample":
                failed.append(mode)
    if failed:
        raise ValueError("missing control evidence")
