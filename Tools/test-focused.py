"""Offline tests. No Apple tools, live simulators, network or signing materials."""
import ast
from contextlib import redirect_stdout
from copy import deepcopy
import io
import json
import os
from pathlib import Path
import plistlib
import runpy
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import threading
import time
import unittest
from unittest.mock import patch
import uuid

import focused as f
import focused_xcode as x

SCOPE = f.read(x.ROOT / "Validation/focused-51.json")
TRAY, VOICE = SCOPE["groups"]["attachment-tray"]
UI = [t for t in f.check_scope(SCOPE) if t.startswith("test")]
ENV = dict(xcode="Xcode 26.6 Build version 17F113", deviceSDK="26.5", simulatorSDK="26.5",
           arch="arm64", scheme="ChaoXi", configuration="Release", optimization="-O",
           simulatorFixture="DEBUG", predecessorConfiguration="Release")
PHONE = "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro"
RUNTIME = "com.apple.CoreSimulator.SimRuntime.iOS-26-5"
HEAD = "a" * 40


def receipt(plan, overrides=None):
    outcomes = dict.fromkeys(plan["checks"], x.PASSED)
    outcomes.update(overrides or {})
    times = dict.fromkeys(("wall", "preflight", "compile.device", "prepare.ui", "compile.ui", "tests.1",
                           "prepare.upgrade", "compile.seed", "migration.seed", "compile.upgrade",
                           "migration.upgrade", "migration.reopen"), 1)
    if x.route_profile.CONTROL in plan["checks"]:
        times["tests.controls"] = 1
    if x.route_profile.DEFERRED in plan["checks"]:
        times["tests.deferred"] = 1
    result = dict(key=plan["key"], inputs=plan["inputs"], phase=plan["phase"], release=plan["release"],
                  head=HEAD, run="123.1", finished=int(time.time()),
                  environment=dict(ENV, device=PHONE, runtime=RUNTIME), outcomes=outcomes, seconds=times)
    result["checksum"] = f.checksum(result)
    return result


def line(name, status):
    return f"Test Case '-[ChaoXiUITests.ChaoXiUITests {name}]' {status} (1.0 seconds)."


def summary(rows):
    return dict(totalTestCount=len(rows), expectedFailures=0, **{
        s + "Tests": rows.count(s) for s in ("passed", "failed", "skipped")
    })


class PlanTests(unittest.TestCase):
    def setUp(self):
        fingerprint = patch.object(f, "inputs", return_value="c" * 64)
        fingerprint.start()
        self.addCleanup(fingerprint.stop)
        self.plan = f.prepare("first", SCOPE)
        self.failure = ("failed", "attachment.overlap")
        self.result = receipt(self.plan, {TRAY: self.failure})

    def test_direct_not_transitive_and_final_restores_scope(self):
        self.assertEqual(len(self.plan["checks"]), 10)
        repair = f.prepare("repair", SCOPE, [self.plan, self.result], ["attachment-tray"] * 2)
        self.assertEqual(set(repair["checks"]), {TRAY, VOICE})
        self.assertEqual(f.verdict(repair, receipt(repair)), "REPAIR_ONLY")
        final = f.prepare("final", SCOPE, [repair, receipt(repair)])
        self.assertEqual(final["checks"].keys(), self.plan["checks"].keys())
        self.assertEqual(f.verdict(final, receipt(final)), "ACCEPTED")
        broader = f.prepare("repair", SCOPE, [self.plan, self.result], ["chat-lifecycle"])
        self.assertEqual(set(broader["checks"]), set(SCOPE["groups"]["chat-lifecycle"]))
        blocked = receipt(self.plan, dict.fromkeys(self.plan["checks"], ("blocked", "environment")))
        all_retried = f.prepare("repair", SCOPE, [self.plan, blocked])
        self.assertEqual(all_retried["checks"].keys(), final["checks"].keys())
        self.assertEqual(f.verdict(all_retried, receipt(all_retried)), "REPAIR_ONLY")

    def test_new_items_and_blocked_results_survive(self):
        scope = deepcopy(SCOPE)
        scope["groups"]["extra"] = ["testEntryInteractions"] * 2
        scope["groups"]["today-tabs"].append("testStableNavigation49")
        before = receipt(self.plan, {VOICE: ("skipped", "fixture"), "reopen": ("blocked", "migration"),
                                     TRAY: ("missing", "ui.missing")})
        plan = f.prepare("repair", scope, [self.plan, before])
        self.assertEqual(set(plan["checks"]), {TRAY, VOICE, "testEntryInteractions", *x.STAGES,
                                               *scope["groups"]["today-tabs"]})
        self.assertEqual(len(f.prepare("first", dict(SCOPE, groups={"only": [VOICE]}))["checks"]), 5)
        with self.assertRaisesRegex(ValueError, "drop"):
            f.prepare("final", SCOPE, [plan, receipt(plan)])

    def test_stop_after_two_rounds_not_two_cases(self):
        fail = dict.fromkeys([TRAY, VOICE], self.failure)
        retry = f.prepare("repair", SCOPE, [self.plan, receipt(self.plan, fail)], hypothesis="change-anchor")
        after = [retry, receipt(retry, fail)]
        self.assertEqual(f.inspect(*after), {"attachment.overlap": ["", "change-anchor"]})
        for hypothesis in ("", "change-anchor"):
            with self.assertRaisesRegex(ValueError, "attachment.overlap repeated 2"):
                f.prepare("repair", SCOPE, after, hypothesis=hypothesis)
        f.prepare("repair", SCOPE, after, hypothesis="check-popover-avoidance")

    def test_bad_scope_and_selector_never_run(self):
        for bad in ("", "test", "testMissing", "-only-testing:Bad", "test*",
                    TRAY + "\n", "$(id)", TRAY + "; uname", "../" + TRAY):
            with self.assertRaises(ValueError):
                f.prepare("first", dict(SCOPE, groups={"tray": [bad]}))
        for bad in ({}, {"tray": []}, {"tray": VOICE}, {"device": [TRAY]}):
            with self.assertRaises(ValueError):
                f.prepare("first", dict(SCOPE, groups=bad))
        for group in ([], ["unknown"], ["--skip-testing:all"]):
            with self.assertRaises(ValueError):
                f.prepare("repair", SCOPE, [self.plan, receipt(self.plan)], group)
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / "bad.json"
            path.write_text('{"a":1,"a":2}')
            with self.assertRaisesRegex(ValueError, "duplicate"):
                f.read(path)
        with patch.object(x, "stream") as spy:
            for tests in ([], [TRAY, TRAY], ["testA;id"]):
                with self.assertRaises(ValueError):
                    x.test_batch([], tests, None)
            spy.assert_not_called()

    def test_stale_missing_untrusted_or_wrong_input(self):
        for field, bad in [("key", "old"), ("inputs", "changed"), ("finished", 0), ("head", "abc"),
                           ("outcomes", {TRAY: x.PASSED}), ("seconds", {"wall": 0}),
                           ("environment", dict(ENV, configuration="Debug")),
                           ("environment", dict(ENV, optimization="-Onone"))]:
            data = dict(receipt(self.plan), **{field: bad})
            data["checksum"] = f.checksum(data)
            with self.assertRaises(ValueError):
                f.inspect(self.plan, data)
        with self.assertRaisesRegex(ValueError, "truncated"):
            f.inspect(self.plan, dict(self.result, outcomes=receipt(self.plan)["outcomes"]))
        with patch.object(f, "inputs", return_value="changed"):
            with self.assertRaisesRegex(ValueError, "candidate"):
                f.validate(self.plan)
        with patch.object(f.time, "time", return_value=self.plan["created"] + f.AGE + 1):
            with self.assertRaisesRegex(ValueError, "expired"):
                f.validate(self.plan)
        for stage in x.STAGES:
            self.assertEqual(f.verdict(self.plan, receipt(self.plan, {stage: ("blocked", stage)})), "INCOMPLETE")

    def test_cli_verifies_exact_run_scope_head_and_round(self):
        with TemporaryDirectory() as tmp, patch.object(subprocess, "check_output", return_value=HEAD) as git:
            plan, result, scope = [Path(tmp) / name for name in ("plan", "result", "scope")]
            scope.write_text(json.dumps(SCOPE))

            def verify(data, attempt="123.1"):
                plan.write_text(json.dumps(data))
                result.write_text("FOCUSED_RESULT " + json.dumps(receipt(data)))
                args = ["focused.py", "verify", str(plan), str(result), "--scope", str(scope), "--run", attempt]
                with patch.object(sys, "argv", args):
                    return f.main()

            self.assertEqual(verify(self.plan), 0)
            repair = f.prepare("repair", SCOPE, [self.plan, self.result], ["attachment-tray"])
            self.assertEqual(verify(repair), 1)
            final = f.prepare("final", SCOPE, [repair, receipt(repair)])
            self.assertEqual(verify(final), 0)
            with self.assertRaisesRegex(ValueError, "stale"):
                verify(final, "123.2")
            git.return_value = "b" * 40
            with self.assertRaisesRegex(ValueError, "checkout"):
                verify(final)
            scope.write_text(json.dumps(dict(SCOPE, id="new")))
            with self.assertRaisesRegex(ValueError, "scope changed"):
                verify(final)


class EvidenceTests(unittest.TestCase):
    def test_root_left_only_exports_known_page_numbers_and_numeric_edges(self):
        evidence = x.Cases([TRAY])
        with redirect_stdout(io.StringIO()) as logs:
            for page in ("今天", "待办", "投资手记", "PRIVATE", "0", "待办 PRIVATE"):
                evidence.observe(f"ROOT LEFT {page} card=16.0 layout=15.666666666666666 ink=-0.25")
            for value in ("NaN", "inf", "1e2", "1 2", "1000", "１２", "0.0 PRIVATE", "1\nPRIVATE"):
                evidence.observe(f"ROOT LEFT 今天 card=16 layout=16 ink={value}")
        self.assertEqual(logs.getvalue().splitlines(), [f"ROOT LEFT {i} 16000 15667 -250" for i in range(3)])
        self.assertFalse(evidence.context)

    def test_only_bootstatus_gets_extended_timeout(self):
        with patch.object(subprocess, "check_output", return_value="ok") as capture:
            for phase, limit in (("create", 240), ("boot", 240), ("bootstatus", 600), ("delete", 240)):
                x.output([*x.SIM, phase, "fixture"])
                self.assertEqual(capture.call_args.kwargs["timeout"], limit)

    def test_wrong_zero_extra_duplicate_skipped_and_conflicting_results(self):
        good = line(TRAY, "passed")
        mark = "** TEST EXECUTE SUCCEEDED **"
        expected = summary(["passed"])
        for logs, code, data in [
            ([], 0, summary([])), ([good], 0, expected), ([good, mark], 65, expected),
            ([good, good, mark], 0, expected), ([good, line(VOICE, "passed"), mark], 0, expected),
            ([good.replace("ChaoXiUITests.", "Other."), mark], 0, expected),
            ([line(TRAY, "skipped"), mark], 0, summary(["skipped"])),
            ([line(TRAY, "failed"), mark], 0, expected), ([good, mark], 0, None),
            ([good, mark], 0, dict(expected, expectedFailures=1)), ([good, mark], 0, {}),
            ([good, mark], 0, dict(expected, totalTestCount=True)),
            (["Suite.swift:44: error: XCTAssertTrue failed", good, mark], 0, expected),
            ([good, mark, "** TEST FAILED **"], 0, expected),
        ]:
            evidence = x.Cases([TRAY])
            for row in logs:
                evidence.observe(row)
            self.assertNotEqual(evidence.finish(code, data)[TRAY], x.PASSED, logs)

    def test_document_sample_isolated_and_exclusive(self):
        with TemporaryDirectory() as location:
            device = str(uuid.uuid4()).upper()
            root = Path(location) / device / "Data" / "provider"
            root.mkdir(parents=True)
            text = "group.com.apple.FileProvider.LocalStorage\t" + str(root)
            with patch.object(x,"output",return_value=text) as output:
                x.document_sample(device)
                output.assert_called_once_with([*x.SIM, "get_app_container", device, "com.apple.DocumentsApp", "groups"])
                file = root / "File Provider Storage" / "DailySample.txt"
                self.assertEqual(file.read_bytes(), b"Synthetic document")
                with self.assertRaises(FileExistsError):
                    x.document_sample(device)
                with self.assertRaises(ValueError):
                    x.document_sample(str(uuid.uuid4()))
            with patch.object(x,"output",return_value="unknown group"):
                with self.assertRaises(ValueError):
                    x.document_sample(device)

    def test_geometry_keyboard_and_redaction(self):
        evidence = x.Cases([TRAY, VOICE])
        with redirect_stdout(io.StringIO()) as logs:
            for row in [
                "D51 MENU assistant.link (60.0, 736.0, 250.0, 60.0) anchor (38.0, 780.0, 44.0, 44.0)",
                "D51 CHAT app state 4 controls [" + '"assistant.input", "PRIVATE"]',
                "ChaoXiUITests.swift:2010: error: XCTAssertLessThanOrEqual failed PRIVATE", line(TRAY, "failed"),
                "D50 FIRST_FOCUS input=(20, 21, 22, 23) keyboard=(1, 2, 3, 4)",
                "test.swift:66: error: keyboard missing PRIVATE", line(VOICE, "failed")
            ]:
                evidence.observe(row)
        self.assertNotIn("PRIVATE", logs.getvalue())
        for tag in ("gap=-16", "FIRST_FOCUS", "assistant.input", "XCTAssertLessThanOrEqual"):
            self.assertIn(tag, logs.getvalue())
        self.assertEqual(evidence.seen, {TRAY: ("failed", "attachment.overlap"), VOICE: ("failed", "keyboard.focus")})


    def test_temporary_folder_is_not_keyboard_evidence(self):
        probe = x.Cases([TRAY, VOICE])
        logs = io.StringIO()
        with redirect_stdout(logs):
            for t, msg in [(TRAY, "Failed to tap control"), (VOICE, "XCTAssertTrue failed")]:
                probe.observe("/tmp/focused-synthetic/Case.swift:101: error: " + msg + " PRIVATE")
                probe.observe(line(t, "failed"))
        self.assertEqual(probe.seen[TRAY], ("failed", "gesture.tap"))
        self.assertNotEqual(probe.seen[VOICE][1], "keyboard.focus")
        self.assertNotIn("PRIVATE", logs.getvalue())


class EditorEvidenceTests(unittest.TestCase):
    def test_numeric_timing_fields_and_cpu_evidence(self):
        with TemporaryDirectory() as folder:
            path = Path(folder, "tmp", "task-timing-52.txt")
            path.parent.mkdir()
            def sample():
                return x.task_timing.samples("test", lambda _: folder)
            rows = [name + " 312000 260000 1 12 18 24000 153000 92000 1"
                    for name in x.task_timing.ROUTES for _ in range(20 if name == "back" else 5)]
            path.write_text("\n".join(rows), "ascii")
            events = sample()
            self.assertEqual(len(events), 45)
            log = io.StringIO()
            with redirect_stdout(log):
                x.task_timing.summarize(events, "candidate-O")
                for bad in (" 12 18", " 12 18 24000 0 92000 1", " 12 18 400000 10 20 1",
                            " 12 18 24000 153000 92000 PRIVATE"):
                    path.write_text("\n".join([rows[0].split(" 12")[0] + bad, *rows[1:]]), "ascii")
                    with self.assertRaises(ValueError):
                        x.task_timing.summarize(sample(), "candidate-O")
            self.assertIn("TIMING candidate-O inbox", log.getvalue())
            self.assertIn("TIMING detail candidate-O inbox", log.getvalue())
            self.assertNotIn("PRIVATE", log.getvalue())

    def test_only_complete_outside_save_and_known_events(self):
        with TemporaryDirectory() as folder:
            path = Path(folder, "tmp", "task-editor-52.txt")
            path.parent.mkdir()
            def read():
                return x.task_timing.editor_events("test", lambda _: folder)
            stream = io.StringIO()
            with redirect_stdout(stream):
                with self.assertRaises(ValueError):
                    read()
                for text in ("focus change inside blur", "outside saved finish", "change outside rejected",
                             "change outside saved finish PRIVATE", "change outside saved",
                             "change outside saved recovery", "change outside saved finish recovery finish",
                             "change outside saved recovery recovery finish"):
                    path.write_text(text, "ascii")
                    with self.assertRaises(ValueError):
                        read()
                path.write_text("focus change outside saved fade blur finish", "ascii")
                self.assertEqual(read()[-1], "finish")
                path.write_text("focus change outside saved fade blur recovery finish", "ascii")
                self.assertEqual(read()[-2:], ["recovery", "finish"])
            self.assertNotIn("PRIVATE", stream.getvalue())


class RouteTests(unittest.TestCase):
    def test_route_handoff_preserves_original_cases_and_adds_a_separate_control(self):
        scope = f.read(x.ROOT / "Validation/focused-53.json")
        self.assertEqual(len(f.check_scope(scope)), 69 + 4)
        self.assertEqual(len(scope["groups"]), 28)
        self.assertEqual(scope["groups"]["timing"], [f.TIMING_TEST])
        self.assertEqual(scope["groups"]["route-queries"], [f.TIMING_TEST, x.route_profile.DEFERRED])

    def test_real_tap_evidence_aligns_queries_and_rejects_mixed_or_incomplete_phases(self):
        p = x.route_profile
        with TemporaryDirectory() as folder, redirect_stdout(io.StringIO()) as stream:
            base = Path(folder)
            routes = [key for name in ("inbox", "today", "logbook", "project") for i in range(5)
                      for key in [name, *(["update"] * 5 if name == "inbox" and i == 4 else []), "back"]]
            def fixture(mode):
                simple, rich, phases, clocks = [], [], [], []
                delay = 3_000_000 if mode == "deferred" else 0
                for index, route in enumerate(routes, 1):
                    start = 987654321123 + 10_000_000 * index
                    simple.append(route + " 900000 450000 1 10 10 1000 540000 440000 1")
                    m = dict.fromkeys(p.FIELDS, 0)
                    m.update(first=900000, firstCPU=540000, wait=300000, waitCPU=290000,
                             peak=450000, peakCPU=440000, slow=1, row=1000, pre=1, firstRows=10,
                             rows=10, unique=10, allUnique=10, mounted=10, visible=9, geometry=150000,
                             elapsed=2300000, ticks=30, stable=970000, fresh=910000)
                    rich.append(route + " " + " ".join(map(str, m.values())))
                    w = dict.fromkeys(p.PHASES, 0)
                    w.update(start=start, delayed=int(bool(delay)), wake=400000, wakeCPU=291000, wakes=1,
                             earlyWait=200000, earlyCPU=199000, earlyRows=7,
                             wait_rows=8, wait_unique=8, first_rows=10, first_unique=10, end_rows=10, end_unique=10)
                    phases.append(route + " " + " ".join(map(str, w.values())))
                    times = [-100000, 280000, 280000 + delay, 280000 + delay, 800000 + delay, 950000 + delay]
                    p.clock_line(clocks, f"ROUTE_CLOCK {index} 0 " + " ".join(str(start + n) for n in times))
                for filename, contents in (("task-timing-52.txt", simple), ("route-53.txt", rich),
                                           ("route-phases-53.txt", phases)):
                    (base / filename).write_text("\n".join(contents), "ascii")
                return clocks, phases
            now, _ = fixture("taps")
            p.collect(base, "candidate-O", "taps", clocks=now)
            late, phases = fixture("deferred")
            p.collect(base, "candidate-O", "deferred", clocks=late)
            for bad in (None, now, late[:-1], late[::-1], late + late[:1], [(1, *late[0][1:])] + late[1:]):
                with self.assertRaises(ValueError):
                    p.collect(base, "candidate-O", "deferred", clocks=bad)
            with self.assertRaises(ValueError):
                p.collect(base, "candidate-O", "taps", clocks=now)
            for marker in ("ROUTE_CLOCK 1 0 1 2 3 4 5 6 PRIVATE", "ROUTE_CLOCK 2 0 1 2 3 4 5 6",
                           "ROUTE_CLOCK 1 0 1 2 3 4 5", "ROUTE_CLOCK 1 0 1 -2 3 4 5 6"):
                with self.assertRaises(ValueError):
                    p.clock_line([], marker)
            for bad in (phases[:-1], [phases[0].replace(" 8 8 ", " 18 8 ")] + phases[1:],
                        [phases[0].replace(" 200000 ", " 0 ")] + phases[1:],
                        [phases[0].replace(" 400000 ", " 210000 ")] + phases[1:], phases + ["PRIVATE"]):
                (base / "route-phases-53.txt").write_text("\n".join(bad), "ascii")
                with self.assertRaises(ValueError):
                    p.collect(base, "candidate-O", "deferred", clocks=late)
            log = stream.getvalue()
            self.assertIn("400000 291000 1 20000 600000 50000", log)
            self.assertIn("400000 291000 1 0 0 0", log)
            self.assertIn("WORK candidate-O taps inbox 1 first 2 2", log)
            self.assertEqual(log.count("ROUTE verified candidate-O"), 2)
            self.assertNotIn("987654", log)
            self.assertNotIn("PRIVATE", log)

    def test_controls_account_for_each_navigation_and_clock(self):
        profile = x.route_profile
        with TemporaryDirectory() as folder:
            base = Path(folder)
            simple, rich = [], []
            for route in ["inbox", "back", "logbook", "back"]:
                simple.append(route + " 250000 250000 1 10 10 1000 210000 200000 1")
                m = dict.fromkeys(profile.FIELDS, 0)
                m.update(first=250000, firstCPU=210000, wait=245000, peak=250000, peakCPU=200000, slow=1,
                         row=1000, pre=1, firstRows=10, unique=10, mounted=10, visible=9, geometry=150000,
                         elapsed=2000000, ticks=30, stable=570000, fresh=270000, scroll=800000, scrollStable=1300000)
                rich.append(route + " " + " ".join(map(str, m.values())))
            (base / "task-timing-52.txt").write_text("\n".join(simple), "ascii")
            path = base / "route-53.txt"
            stream = io.StringIO()
            with redirect_stdout(stream):
                path.write_text("\n".join(rich), "ascii")
                profile.collect(base, "candidate-O", "moves")
                for lines in (rich[:-1], rich + ["internal"], rich + rich,
                              [rich[0].replace(" 570000 ", " 0 ")] + rich[1:],
                              [rich[0].replace(" 270000 ", " 0 ")] + rich[1:],
                              [rich[0].replace(" 210000 ", " 208000 ")] + rich[1:]):
                    path.write_text("\n".join(lines), "ascii")
                    with self.assertRaises(ValueError):
                        profile.collect(base, "candidate-O", "moves")
            self.assertNotIn("internal", stream.getvalue())
            self.assertIn("ROUTE verified candidate-O moves 4", stream.getvalue())

    def test_exclusive_main_thread_aggregation(self):
        summarize = x.route_profile.summarize_stack
        data = summarize("""    12 Thread_9 DispatchQueue_1: com.apple.main-thread (serial)
    + 12 call (in ChaoXi)
    +   7 sizeThatFits (in SwiftUICore)
    +   ! 5 opaque (in AttributeGraph)
    +   5 mach_msg (in libsystem_kernel.dylib)
    9000 Thread_10
    + 9000 private (in ChaoXi)""")
        self.assertEqual(data[0], 12)
        self.assertEqual(sum(data[1].values()), 12)
        self.assertEqual(data[1]["graph"], 5)
        self.assertEqual(data[2]["layout"], 7)
        self.assertEqual(data[2]["waiting"], 5)
        self.assertIsNone(summarize("    12 Thread_10\n    + 12 opaque (in ChaoXi)"))

    def test_snapshot_process_and_gestures_stay_in_the_fixture(self):
        profile = x.route_profile
        with TemporaryDirectory() as folder, redirect_stdout(io.StringIO()) as stream:
            base = Path(folder).resolve()
            data = base / "data"
            tmp = data / "tmp"
            tmp.mkdir(parents=True)
            app = base / "App.app"
            app.mkdir()
            binpath = app / "ChaoXi"
            binpath.touch()
            (tmp / "route-inspect.pid").write_text("12345")
            (tmp / "cx-lift-test.log").write_text(
                "PRIVATE\nlift y=122 active=true\ndrop y=240 target=true\n", "ascii")

            def output(args):
                if args[0] == "/bin/ps":
                    return str(binpath)
                return str(app if args[-1] == "app" else data)

            with patch.object(profile, "sample_process") as sample:
                profile.sample_inspection("fixture", output, base)
                sample.assert_called_once_with("12345", base)
                (tmp / "route-inspect.pid").write_text("PRIVATE")
                profile.sample_inspection("fixture", output, base)
                profile.sample_inspection("fixture", lambda a: str(app if a[-1] == "app" else data), base)
                sample.assert_called_once()
            profile.drag_status(tmp)
        self.assertIn("D52 LIFT 3 240 1 0", stream.getvalue())
        self.assertNotIn("PRIVATE", stream.getvalue())
        data = profile.summarize_stack("""  17 Thread_1 DispatchQueue_1: com.apple.main-thread (serial)
    + 17 accessibilityElements (in UIKitCore)
    +   5 work (in Graph)
    +   7 mach_msg (in kernel)
    +   5 call (in SwiftUI)""")
        self.assertEqual(data[3], 10)

    def test_temporary_probe_only_and_no_baseline_mutation(self):
        root = x.ROOT
        before = x.inputs()
        with TemporaryDirectory() as folder, redirect_stdout(io.StringIO()):
            project = x.route_profile.instrument(root, root, Path(folder) / "profile")
            swift = (project.parent / "App/Tasks.swift").read_text("utf8")
            self.assertIn("final class RouteTrace53", swift)
            self.assertIn("RouteTrace53.current?.primary", swift)
            tests = (project.parent / "UITests/ChaoXiUITests.swift").read_text("utf8")
            self.assertEqual(tests.count("Thread.sleep(forTimeInterval: 2.65)"), 3)
            self.assertEqual(tests.count("emitClock53()"), 4)
            self.assertLess(tests.index("if deferQueries53 &&"), tests.index("if isNavRow &&"))
            self.assertIn("defer { deferQueries53 = false }\n        testTaskPageTiming52()", tests)
            self.assertIn("#if DEBUG && targetEnvironment(simulator)", swift.split("// TASK_TIMING_FIXTURE_END")[1])
            self.assertNotIn("ROUTE_CLOCK", (root / "UITests/ChaoXiUITests.swift").read_text("utf8"))
            self.assertNotIn("RouteTrace53", (root / "Validation/Upgrade.swift.fragment").read_text("utf8"))
            self.assertEqual(x.inputs(), before)
            self.assertNotIn("RouteTrace53", (root / "App/Tasks.swift").read_text("utf8"))
        self.assertFalse(project.exists())


class RunnerTests(unittest.TestCase):
    """Run the real scheduling, selectors, log checker, timing and cleanup against fake commands."""
    def setUp(self):
        self.commands, self.devices, self.deleted, self.rows = [], [], [], {}
        self.fail = set()
        self.barrier = None
        self.real_output = x.output

    def output(self, cmd, cwd=None):
        self.commands.append(cmd)
        if cmd[0] == "git":
            return (SCOPE["previous"] if cwd else HEAD) if cmd[1] == "rev-parse" else ""
        if cmd[:3] == x.SIM + ["list"]:
            return json.dumps({"runtimes": [{"version": "26.5", "isAvailable": True, "identifier": RUNTIME,
                                             "supportedDeviceTypes": [{"identifier": PHONE}, {"identifier": x.COMPACT_MODELS[0]}]}]})
        if cmd[:3] == x.SIM + ["create"]:
            device = str(uuid.uuid4()).upper()
            self.devices.append(device)
            if self.barrier:
                self.barrier.wait(timeout=5)
            return device
        if cmd[:3] == x.SIM + ["listapps"]:
            self.assertIn(cmd[3], self.devices)
            return "synthetic registration"
        if cmd[:3] == x.SIM + ["delete"]:
            self.deleted.append(cmd[3])
        if cmd[:2] == ["xcrun", "xcresulttool"]:
            return json.dumps(summary(self.rows[cmd[-1]]))
        if "Tools/check-results.py" in cmd:
            return self.real_output(cmd)
        if "Tools/upgrade-simulator.py" in cmd and "previous" in self.fail:
            raise ValueError("no previous source")
        return ""

    def stream(self, cmd, observe):
        self.commands.append(cmd)
        if cmd[-1] == "build":
            self.assertIn("generic/platform=iOS", cmd)
            self.assertIn("CODE_SIGN_ENTITLEMENTS=", cmd)
            if "device" in self.fail:
                return 65
            self.assertEqual(cmd[cmd.index("-configuration")+1], "Release")
            self.assertNotIn(x.SIM_FIXTURE, cmd)
            app = Path(cmd[cmd.index("-derivedDataPath")+1]) / "Build/Products/Release-iphoneos/ChaoXi.app"
            for folder, name, suffix in [(app, "ChaoXi", ""), (app / "PlugIns/StudioShare.appex", "StudioShare", ".studio-share")]:
                folder.mkdir(parents=True)
                (folder / name).write_bytes(b"fixture")
                info = dict(CFBundleIdentifier="com.chengslog.chaoxi"+suffix, CFBundleDisplayName="叠应",
                            CFBundleName="ChaoXi", CFBundleExecutable=name, CFBundleSupportedPlatforms=["iPhoneOS"],
                            CFBundleVersion=f.BUILD, CFBundleShortVersionString=f.VERSION, CFBundlePackageType="XPC!",
                            NSExtension=dict(NSExtensionPointIdentifier="com.apple.share-services",
                                             NSExtensionPrincipalClass="StudioShare.ShareController"))
                (folder / "Info.plist").write_bytes(plistlib.dumps(info))
            return 0
        if "Tools/upgrade-simulator.py" in cmd:
            for (version, build), stage in zip(x.RELEASES[-2:], x.STAGES):
                observe("BEGIN   compile." + stage)
                observe("PASS   Temporary simulator-only ad hoc identity " + build)
                observe("BEGIN   migration." + stage)
                observe(f"Install com.chengslog.chaoxi {version} {build}")
                if "keychain" in self.fail:
                    observe("Keychain OSStatus seed -34018")
                    return 1
                observe("PASS   Upgrade simulator " + stage)
            observe("BEGIN   migration.reopen")
            if "reopen" not in self.fail:
                observe("PASS   Upgrade simulator reopen")
            observe(f"PASS   Upgrade {x.RELEASES[-2][1]} to {f.BUILD} without uninstall: synthetic")
            observe(f"PASS   Reopen {f.BUILD} with private conversation, text, card and image retained, empty foreground chat and explicit history restore")
            return 0
        if cmd[-1] == "build-for-testing":
            self.assertIn(x.SIM_FIXTURE, cmd)
            self.assertEqual(cmd[cmd.index("-configuration")+1], "Release")
            return 65 if "ui" in self.fail else 0
        self.assertEqual(cmd[-1], "test-without-building")
        names = [s.split("/")[-1] for s in cmd if s.startswith("-only-testing:ChaoXiUITests/ChaoXiUITests/")]
        self.assertTrue(names)
        outcomes = self.rows[cmd[cmd.index("-resultBundlePath")+1]] = []
        for name in names:
            observe(f"Test Case '-[ChaoXiUITests.ChaoXiUITests {name}]' started.")
            if name in (f.TIMING_TEST, x.route_profile.DEFERRED):
                observe("ROUTE_CLOCK 1 0 112233445566 112233445567 112233445568 112233445569 112233445570 112233445571")
                if "bad-clock" in self.fail:
                    observe("ROUTE_CLOCK 2 PRIVATE")
            if name in self.fail:
                observe("D51 MENU assistant.link (20, 755, 200, 60) anchor (38, 780, 44, 44)")
            outcomes.append("failed" if name in self.fail else "passed")
            observe(line(name, outcomes[-1]))
        ok = "failed" not in outcomes
        observe("** TEST EXECUTE SUCCEEDED **" if ok else "** TEST EXECUTE FAILED **")
        return 0 if ok else 65

    def execute(self, plan, parallel=False):
        self.barrier = threading.Barrier(2) if parallel else None
        real_run = subprocess.run

        def local_run(cmd, *args, **kwargs):
            if cmd[:3] != x.SIM + ["shutdown"]:
                return real_run(cmd, *args, **kwargs)
            self.commands.append(cmd)

        with TemporaryDirectory() as tmp, patch.dict(os.environ, GITHUB_ACTIONS="true", GITHUB_SHA=HEAD,
                GITHUB_RUN_ID="123", GITHUB_RUN_ATTEMPT="1", RUNNER_TEMP=tmp), patch.object(sys, "platform", "darwin"), \
                patch.object(x, "preflight"), patch.object(x, "toolchain", side_effect=lambda: ENV.copy()), \
                patch.object(x, "output", side_effect=self.output), patch.object(x, "stream", side_effect=self.stream), \
                patch.object(subprocess, "run", side_effect=local_run), patch.object(shutil, "which", return_value="codesign"):
            result = x.execute(plan, parallel, 2)
            self.assertFalse(list(Path(tmp).iterdir()))
        result["checksum"] = f.checksum(result)
        self.assertCountEqual(self.devices, self.deleted)
        self.assertEqual(len(self.devices), len(set(self.devices)))
        return result

    def test_registration_gate_and_sanitized_launch_diagnostics(self):
        log = io.StringIO()
        with redirect_stdout(log):
            with patch.object(x, "output", return_value="") as check:
                with self.assertRaisesRegex(ValueError, "empty simulator"):
                    x.check_registration("selected")
                check.assert_called_once_with([*x.SIM, "listapps", "selected"])
            with patch.object(x, "output", return_value="hidden-marker"):
                x.check_registration("selected")
            x.error_site("xcodebuild: error: Unable to find a destination hidden-marker")
            x.error_site("X.swift:15: error: Failed to launch hidden-marker")
        self.assertIn("ERROR stage destination", log.getvalue())
        self.assertIn("ERROR stage launch", log.getvalue())
        self.assertNotIn("hidden-marker", log.getvalue())

    def test_real_command_construction_parallel_and_serial(self):
        first = f.prepare("first", SCOPE)
        self.fail = {TRAY, VOICE}
        result = self.execute(first, parallel=True)
        self.assertEqual(f.inspect(first, result), {"attachment.overlap": [""]})
        builds = [cmd for cmd in self.commands if cmd[-1] == "build-for-testing"]
        batches = [cmd for cmd in self.commands if cmd[-1] == "test-without-building"]
        target = builds[0][builds[0].index("-destination")+1].split("id=")[1]
        boot = [*x.SIM,"bootstatus",target,"-b"]
        self.assertLess(self.commands.index(builds[0]),self.commands.index(boot))
        registry = [*x.SIM, "listapps", target]
        self.assertLess(self.commands.index(boot),self.commands.index(registry))
        self.assertLess(self.commands.index(registry),self.commands.index(batches[0]))
        self.assertLess(self.commands.index(boot),self.commands.index(batches[0]))
        self.assertEqual((len(builds), len(batches), len(self.rows), len(self.devices)), (1, 3, 3, 2))
        self.assertEqual(len({cmd[cmd.index("-derivedDataPath")+1] for cmd in builds+batches}), 1)
        self.assertEqual(len({cmd[cmd.index("-destination")+1] for cmd in builds+batches}), 1)
        self.assertTrue(all(set(x.UNSIGNED) <= set(cmd) for cmd in self.commands if cmd[0] == "xcodebuild"))
        self.assertFalse(any("CODE_SIGN_IDENTITY=-" in cmd for cmd in self.commands))
        self.assertEqual(len({cmd[cmd.index("-derivedDataPath")+1] for cmd in self.commands if "-derivedDataPath" in cmd}), 2)
        self.commands.clear()
        repair = f.prepare("repair", SCOPE, [first, result], ["attachment-tray"])
        self.fail.clear()
        fixed = self.execute(repair)
        self.assertEqual(f.verdict(repair, fixed), "REPAIR_ONLY")
        self.assertEqual(set(fixed["outcomes"]), {TRAY, VOICE})
        self.assertFalse(any("Tools/upgrade-simulator.py" in cmd or cmd[-1] == "build" for cmd in self.commands))
        final = f.prepare("final", SCOPE, [repair, fixed])
        done = self.execute(final)
        self.assertEqual(f.verdict(final, done), "ACCEPTED")
        self.assertEqual(len(done["outcomes"]), 10)

    def test_compact_reuses_compilation_and_requires_its_own_destination(self):
        small = dict(SCOPE, groups={"standard": [VOICE], "compact": [x.COMPACT_TEST]})
        first = f.prepare("first", small)
        result = self.execute(first)
        self.assertEqual(f.verdict(first, result), "ACCEPTED")
        self.assertEqual(result["environment"]["compactDevice"], x.COMPACT_MODELS[0])
        builds = [cmd for cmd in self.commands if cmd[-1] == "build-for-testing"]
        batches = [cmd for cmd in self.commands if cmd[-1] == "test-without-building"]
        self.assertEqual((len(builds), len(batches), len(self.devices)), (1, 2, 3))
        self.assertEqual(len({cmd[cmd.index("-derivedDataPath")+1] for cmd in builds+batches}), 1)
        self.assertEqual(len({cmd[cmd.index("-destination")+1] for cmd in batches}), 2)
        bad = deepcopy(result)
        bad["environment"]["compactDevice"] = PHONE
        bad["checksum"] = f.checksum(bad)
        with self.assertRaisesRegex(ValueError, "compact destination"):
            f.inspect(first, bad)
        repair = f.prepare("repair", small, [first, result], ["compact"])
        self.assertEqual(f.verdict(repair, self.execute(repair)), "REPAIR_ONLY")
        with patch.object(x, "compact_model", return_value=""):
            self.assertEqual(self.execute(repair)["outcomes"][x.COMPACT_TEST], ("blocked", "simulator.no-compact-model"))

    def test_release_comparison_isolated_and_pinned(self):
        scope = dict(SCOPE, groups={"timing": [f.TIMING_TEST]})
        with self.assertRaisesRegex(ValueError, "repair round"):
            f.prepare("first", scope, compare_release=True)
        first = f.prepare("first", scope)
        repair = f.prepare("repair", scope, [first, receipt(first)], ["timing"], compare_release=True)
        with patch.object(x.route_profile, "instrument"), patch.object(x.route_profile, "collect") as trace, \
                patch.object(x.route_profile, "controls"), patch.object(x.route_profile, "container"), \
                patch.object(x.task_timing, "measured", return_value=Path("isolated/ChaoXi.xcodeproj")), \
                patch.object(x.task_timing, "samples", return_value=[]), patch.object(x.task_timing, "summarize") as summary:
            result = self.execute(repair)
        self.assertEqual(f.verdict(repair, result), "REPAIR_ONLY")
        self.assertEqual(set(result["outcomes"]), {f.TIMING_TEST})
        self.assertEqual([c.args[1] for c in summary.call_args_list], ["candidate-O", "previous-O"])
        self.assertEqual([c.args[1:] for c in trace.call_args_list], [("candidate-O", "taps"), ("previous-O", "taps")])
        final = f.prepare("final", scope, [repair, result], compare_release=True)
        self.assertTrue(final["compareRelease"])
        builds = [c for c in self.commands if c[-1] == "build-for-testing"]
        self.assertEqual(len(builds), 2)
        self.assertIn("isolated/ChaoXi.xcodeproj", [Path(p).as_posix() for p in builds[-1]])
        self.assertTrue(all(x.SIM_FIXTURE in c and "Release" in c for c in builds))
        self.assertEqual(len(set(self.devices)), 2)
        self.assertNotIn("compile.upgrade", result["seconds"])
        del result["seconds"]["tests.comparison"]
        result["checksum"] = f.checksum(result)
        with self.assertRaisesRegex(ValueError, "missing stage evidence"):
            f.inspect(repair, result)

    def test_original_and_candidate_use_the_same_real_swipes_before_taps(self):
        scope = dict(SCOPE, groups={"timing": [f.TIMING_TEST, x.route_profile.CONTROL]})
        first = f.prepare("first", scope)
        repair = f.prepare("repair", scope, [first, receipt(first)], ["timing"], compare_release=True)
        with patch.object(x.route_profile, "instrument"), patch.object(x.route_profile, "collect") as trace, \
                patch.object(x.route_profile, "controls") as controls, patch.object(x.route_profile, "container"), \
                patch.object(x.task_timing, "measured", return_value=Path("isolated/ChaoXi.xcodeproj")), \
                patch.object(x.task_timing, "samples", return_value=[]), patch.object(x.task_timing, "summarize"):
            result = self.execute(repair)
        self.assertEqual(f.verdict(repair, result), "REPAIR_ONLY")
        self.assertEqual([c.args[1:] for c in trace.call_args_list],
                         [(v, t) for v in ("candidate-O", "previous-O") for t in ("moves", "taps")])
        self.assertEqual([c.args[3] for c in controls.call_args_list], ["candidate-O", "previous-O"])
        self.assertEqual(len([cmd for cmd in self.commands if cmd[-1] == "build-for-testing"]), 2)

    def test_deferred_is_matched_after_real_taps_and_never_substitutes_for_them(self):
        p = x.route_profile
        selected = [f.TIMING_TEST, p.DEFERRED]
        scope = dict(SCOPE, groups={"timing": selected})
        first = f.prepare("first", scope)
        repair = f.prepare("repair", scope, [first, receipt(first)], ["timing"], compare_release=True)
        with patch.object(p, "instrument"), patch.object(p, "collect") as trace, patch.object(p, "container"), \
                patch.object(x.task_timing, "measured", return_value=Path("isolated/ChaoXi.xcodeproj")), \
                patch.object(x.task_timing, "samples", return_value=[]), patch.object(x.task_timing, "summarize") as summary:
            result = self.execute(repair)
            self.assertEqual(f.verdict(repair, result), "REPAIR_ONLY")
            self.assertEqual([c.args[1:] for c in trace.call_args_list],
                             [(v, t) for v in ("candidate-O", "previous-O") for t in ("taps", "deferred")])
            for call in trace.call_args_list:
                self.assertEqual(call.kwargs["clocks"], [(0, *range(112233445566, 112233445572))])
            self.assertEqual([c.args[1] for c in summary.call_args_list], ["candidate-O", "previous-O"])
            self.assertEqual(len([cmd for cmd in self.commands if cmd[-1] == "build-for-testing"]), 2)
            self.assertEqual([arg.split("/")[-1] for cmd in self.commands if cmd[-1] == "test-without-building"
                              for arg in cmd if arg.startswith("-only-testing:")], selected * 2)
            for stage in ("tests.deferred", "tests.comparison.deferred"):
                bad = deepcopy(result)
                del bad["seconds"][stage]
                bad["checksum"] = f.checksum(bad)
                with self.assertRaisesRegex(ValueError, "missing stage evidence"):
                    f.inspect(repair, bad)
            trace.side_effect = [ValueError(), None, None, ValueError()]
            outcomes = self.execute(repair)["outcomes"]
            self.assertEqual(outcomes[f.TIMING_TEST], ("unverified", "timing.candidate"))
            self.assertEqual(outcomes[p.DEFERRED], ("unverified", "comparison.deferred"))
            self.fail = {"bad-clock"}
            with redirect_stdout(io.StringIO()) as stream:
                outcomes = self.execute(repair)["outcomes"]
            self.assertNotIn("PRIVATE", stream.getvalue())
            self.assertNotIn("112233445566", stream.getvalue())
            self.assertEqual(set(outcomes.values()), {("unverified", "ui.inconsistent")})

    def test_independent_failures_and_early_predecessor_check(self):
        first = f.prepare("first", SCOPE)
        self.fail = {"previous", "device", TRAY}
        failed = self.execute(first)["outcomes"]
        self.assertEqual(failed["device"][0], "failed")
        self.assertEqual(failed[TRAY][0], "failed")
        self.assertEqual(failed[VOICE], x.PASSED)
        self.assertEqual(failed["seed"], ("blocked", "migration.fixture"))
        self.assertLess(next(i for i, c in enumerate(self.commands) if "--preflight" in c),
                        next(i for i, c in enumerate(self.commands) if c[-1] == "build"))
        self.fail = {"ui", "keychain"}
        failed = self.execute(first)["outcomes"]
        self.assertEqual(failed[TRAY], ("blocked", "ui.compile"))
        self.assertEqual(failed["seed"], ("failed", "keychain.-34018"))
        self.assertEqual(failed["upgrade"][0], "blocked")
        self.fail = {"reopen"}
        self.assertEqual(self.execute(first)["outcomes"]["reopen"][0], "failed")


class UpgradeTests(unittest.TestCase):
    """Exercise the actual two-copy upgrade probe, substituting only the Apple commands."""
    def probe(self, fault=""):
        with TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            runner = root / "scratch"
            runner.mkdir()
            folder = runner / "data/Library/Application Support/ChaoXi"
            folder.mkdir(parents=True)
            script = root / "Tools/upgrade-simulator.py"
            for path in ("Tools/upgrade-simulator.py", "Validation/Upgrade.swift.fragment"):
                (root / path).parent.mkdir()
                shutil.copyfile(x.ROOT / path, root / path)
            anchor = "            let archive = try LocalArchive.appData()"
            sources = (root / "Build/Previous", root)
            for source, (version, build) in zip(sources, x.RELEASES[-2:]):
                for path in ("Core", "Resources", "ChaoXi.xcodeproj"):
                    (source / path).mkdir(parents=True)
                (source / "Core/AppStore.swift").write_text(anchor)
                (source / "Resources/Preview.json").write_text('{"source":"preview-only","complete":true}')
                (source / "ChaoXi.xcodeproj/project.pbxproj").write_text(
                    f"CURRENT_PROJECT_VERSION = {build}; MARKETING_VERSION = {version};")
            device = str(uuid.uuid4()).upper()
            derived, storage, calls = set(), set(), []

            def build_app(cmd, cwd, check):
                self.assertEqual(cmd[0], "xcodebuild")
                for arg in ("iphonesimulator", "CODE_SIGN_IDENTITY=-", "DEVELOPMENT_TEAM=",
                            "PROVISIONING_PROFILE_SPECIFIER=", "platform=iOS Simulator,id=" + device):
                    self.assertIn(arg, cmd)
                self.assertTrue(cwd.is_relative_to(runner))
                output = Path(cmd[cmd.index("-derivedDataPath")+1])
                version, number = x.RELEASES[-2:][len(derived)]
                derived.add(output)
                injected = (cwd / "Core/AppStore.swift").read_text("utf8")
                self.assertIn(f'precondition(build == "{number}"', injected)
                self.assertIn('try Secret.linkToken.read() == "synthetic-local"', injected)
                config = "Release"
                self.assertEqual(cmd[cmd.index("-configuration")+1], config)
                flags = x.SIM_FIXTURE
                if number == x.RELEASES[-1][1]:
                    flags += " UPGRADE_CURRENT"
                else:
                    self.assertNotIn("UPGRADE_CURRENT", " ".join(cmd))
                self.assertIn(flags, cmd)
                app = output / f"Build/Products/{config}-iphonesimulator/ChaoXi.app"
                app.mkdir(parents=True)
                info = dict(CFBundleIdentifier="com.chengslog.chaoxi", CFBundleVersion=number,
                            CFBundleShortVersionString=version, CFBundleSupportedPlatforms=["iPhoneSimulator"])
                (app / "Info.plist").write_bytes(plistlib.dumps(info))

            def sim(cmd, **kw):
                if cmd[0] == "codesign":
                    return "Signature=adhoc\n" + ("Authority=Unexpected" if fault == "identity" else "")
                self.assertEqual(cmd[:2], x.SIM)
                if cmd[2] == "list":
                    return f"ChaoXi-Test-example ({device}) (Booted)"
                self.assertEqual(cmd[3], device)
                calls.append(cmd[2])
                if cmd[2] == "get_app_container":
                    return str(runner / "data")
                if cmd[2] == "launch":
                    storage.add(uuid.UUID(cmd[cmd.index("-TestStorage")+1]))
                    stage = kw["env"]["SIMCTL_CHILD_UPGRADE_STAGE"]
                    if fault == "keychain":
                        (folder / "fixture.seed-keychain-status--34018").touch()
                    else:
                        (folder / ("fixture." + stage)).write_bytes(b"ok")
                return ""

            with patch.object(subprocess, "run", side_effect=build_app), patch.object(subprocess, "check_output", side_effect=sim), \
                    patch.dict(os.environ, GITHUB_ACTIONS="true", RUNNER_TEMP=tmp), \
                    patch.object(sys, "argv", [str(script), device, str(runner)]):
                runpy.run_path(str(script), run_name="__main__")
            self.assertEqual((len(derived), len(storage)), (2, 1))
            self.assertEqual(calls, ["install", "launch", "get_app_container", "terminate"] * 2 +
                             ["launch", "get_app_container", "terminate"])
            for source in sources:
                self.assertEqual((source / "Core/AppStore.swift").read_text(), anchor)

    def test_private_scratch_only_and_in_place_reopen(self):
        self.probe()

    def test_wrong_identity_and_keychain_status(self):
        with self.assertRaisesRegex(SystemExit, "ad hoc"):
            self.probe("identity")
        with redirect_stdout(io.StringIO()) as log, self.assertRaisesRegex(SystemExit, "keychain"):
            self.probe("keychain")
        self.assertIn("Keychain OSStatus seed -34018", log.getvalue())


def replay(directory):
    """Read only the saved, redacted build-51 rows. Never issue a current receipt."""
    paths = sorted(directory.glob("checks-*.json"))
    if not paths:
        raise SystemExit("No redacted checks-*.json records")
    for path in paths:
        old = f.read(path)
        evidence = x.Cases(UI)
        with redirect_stdout(io.StringIO()):
            for row in old["ui_results"]:
                evidence.observe(line(row["name"], row["outcome"]))
            for event in old["milestones"]:
                evidence.observe(event)
            counts = old.get("counts")
            for event in old["milestones"]:
                if event.startswith("Test report ") and not counts:
                    counts = ast.literal_eval(event.removeprefix("Test report "))
            outcomes = evidence.finish(0 if evidence.success else 65, counts)
            stages = {}

            def replay_probe(cmd, observe):
                for event in old["milestones"]:
                    observe(event)
                return int(old["conclusion"] != "success")

            with patch.object(x, "stream", side_effect=replay_probe):
                x.migration(None, None, stages, {})
        failed = [name for name in UI if outcomes[name][0] == "failed"]
        gaps = [g["clearance"] for g in old.get("geometry", []) if "clearance" in g]
        print("REPLAY ONLY", old["id"], "observed", len(evidence.seen), "summary-matched",
              sum(row == x.PASSED for row in outcomes.values()), "failed", failed,
              "min gap", min(gaps, default=None), "upgrade", [k for k, v in stages.items() if v == x.PASSED])


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--replay":
        replay(Path(sys.argv[2]))
    else:
        print("OFFLINE   Synthetic tests only. No Xcode, signing, packaging or network.", flush=True)
        unittest.main(verbosity=2, buffer=True)
