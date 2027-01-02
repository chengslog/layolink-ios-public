"""Disposable runner for the focused plan. Never package, publish or export attachments."""
from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import runpy
import shutil
import subprocess
import sys
import tempfile
import time
import uuid

from release_versions import RELEASES
from simulator import choose
import task_timing
import route_profile

ROOT = Path(__file__).resolve().parents[1]
STAGES = ("seed", "upgrade", "reopen")
PASSED = ("passed", "")
PYTHON = [sys.executable, "-B", "-u"]
SIM = ["xcrun", "simctl"]
BUILD = ["xcodebuild", "-project", "ChaoXi.xcodeproj", "-scheme", "ChaoXi", "-configuration", "Release"]
SIM_FIXTURE = "SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) DEBUG"
UNSIGNED = ["CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_REQUIRED=NO"]
ERRORS = (OSError, ValueError, TypeError, KeyError, subprocess.SubprocessError)


def inputs():
    """Hash actual inputs, including the tools and probe. No Git history or runner outputs."""
    files = {"Info.plist", "Main.xcconfig", "SIWC.entitlements", "Validation/Upgrade.swift.fragment",
             "ChaoXi.xcodeproj/project.pbxproj", "Tools/upgrade-simulator.py", "Tools/release_versions.py",
             "Tools/focused.py", "Tools/focused_xcode.py", "Tools/simulator.py",
             "Tools/package-device.py", "Tools/check-results.py", "Tools/verify-project.py",
             "Tools/test-helpers.py", "Tools/icon.cjs", "Tools/task_timing.py",
             "Tools/route_profile.py", "Validation/RouteTrace.swift.fragment",
             "Tools/check-mac.sh", "Tools/check-device-symbols.py", "Tools/check-appearance.py"}
    for folder in ("Core", "App", "Brand", "Resources", "Share", "UITests", "ChaoXi.xcodeproj/xcshareddata"):
        for path in (ROOT / folder).rglob("*"):
            if path.is_symlink():
                raise ValueError("symlink in build inputs")
            if path.is_file() and path.name != ".DS_Store":
                files.add(path.relative_to(ROOT).as_posix())
    if (ROOT / "Build/SIWC/Native.xcconfig").exists():
        raise ValueError("unexpected local signing override")
    for optional in ("Tools/check-public.py", ".github/workflows/focused-ios.yml", ".github/workflows/ios-check.yml"):
        if (ROOT / optional).exists():
            files.add(optional)
    digest = hashlib.sha256()
    for name in sorted(files):
        path = ROOT / name
        if path.is_symlink() or ROOT not in path.resolve().parents:
            raise ValueError("invalid input path")
        digest.update(name.encode() + b"\0" + hashlib.sha256(path.read_bytes()).digest())
    return digest.hexdigest()


def output(argv, cwd=ROOT):
    # First boot can include runtime initialization on a small hosted Mac.
    # Keep other command limits and XCTest assertions unchanged.
    timeout = 600 if argv[:3] == [*SIM, "bootstatus"] else 240
    return subprocess.check_output(argv, cwd=cwd, encoding="utf8", errors="replace",
                                   stderr=subprocess.PIPE, timeout=timeout).strip()


def preflight(public=False, base="HEAD"):
    guard = ROOT / "Tools/check-public.py"
    if public and not guard.is_file():
        raise ValueError("missing public-tree guard")
    if base != "HEAD" and not re.fullmatch("[0-9a-f]{40}", base):
        raise ValueError("use the full baseline commit SHA")
    commands = [["git", "diff", "--check", base, "--"], [*PYTHON, "Tools/test-helpers.py"]]
    if guard.is_file():
        commands[0:0] = [[*PYTHON, "Tools/check-public.py"], [*PYTHON, "Tools/check-appearance.py"]]
    with tempfile.TemporaryDirectory() as tmp:
        project = str(Path(tmp) / "project.json")
        for tool, checks in (
            ("node", [["node", "Tools/icon.cjs", "--check"]]),
            ("plutil", [["plutil", "-convert", "json", "-o", project, "ChaoXi.xcodeproj/project.pbxproj"],
                        [*PYTHON, "Tools/verify-project.py", project]]),
        ):
            if public or shutil.which(tool):
                commands.extend(checks)
            else:
                print("PENDING   missing", tool, "required on runner")
        for command in commands:
            try:
                output(command)
            except ERRORS as error:
                raise ValueError("preflight failed: " + (command[3] if command[0] == sys.executable else command[0])) from error
    print("PASS   preflight", "public tree" if guard.is_file() else "local tree only", flush=True)


def stream(argv, observe):
    # Never tee unrestricted app output, xcresult attachments or simulator contents into Actions logs.
    with subprocess.Popen(argv, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          text=True, encoding="utf8", errors="replace") as process:
        for line in process.stdout:
            observe(line.rstrip("\r\n"))
        return process.wait()


def error_site(line):
    if "error:" in line:
        # Distinguish infrastructure failures from app assertions without
        # forwarding destination IDs, launch arguments, paths or user data.
        message = line.partition("error:")[2].lower()
        for label, terms in (
            ("destination", ("destination", "ineligible device")),
            ("accessibility", ("accessibility", "axserver", "ax snapshot")),
            ("launch", ("failed to launch", "launching", "launch services", "springboard")),
            ("runner", ("test runner", "testmanagerd", "lost connection", "test session")),
            ("simulator", ("coresimulator", "simulator device")),
            ("timeout", ("timed out", "timeout", "exceeded the time")),
        ):
            if any(term in message for term in terms):
                print("ERROR stage", label, flush=True)
                break
        where = re.search(r"(\w+\.swift:\d+)(?::\d+)?: error:", line)
        kind = re.search(r"\b(XCTAssert\w*|XCTFail|type-check|ambiguous|unavailable|timeout)\b", line)
        numbers = re.findall(r'"\s*(-?\d{1,5}(?:\.\d+)?)\s*"', line)[:2] if kind and kind[1].startswith("XCT") else []
        print("ERROR", where[1] if where else "Xcode", kind[1] if kind else "error", *numbers, flush=True)
        # Only print compiler diagnostics with a known shape and source identifiers.
        detail = re.search(r"\berror: ((?:cannot find|cannot convert value of type|value of type|type|"
                           r"ambiguous use of|incorrect argument label|missing argument for parameter|"
                           r"extra argument|actor-isolated|main actor-isolated|initializer for conditional binding)"
                           r"[A-Za-z0-9_ '(),.:<>?!@=\[\]-]{1,160})$", line)
        if detail and where and where[1].isascii():
            print("SWIFT", detail[1], flush=True)
        if where and where[1].isascii():
            return where[1].split(":")[0] + "." + (kind[1] if kind else "error")
    return ""


class Cases:
    """Individual XCTest outcomes and narrowly allowlisted synthetic diagnostics."""
    case = re.compile(r"^Test Case '-\[(?:ChaoXiUITests\.)?ChaoXiUITests (test\w+)\]' "
                      r"(started|passed|failed|skipped)(?: \(([\d.]+) seconds?\))?\.?$")
    frame = r"\(" + ", ".join([r"(-?\d+(?:\.\d+)?)"] * 4) + r"\)"
    pages = ("今天", "待办", "投资手记")
    edge = r"(-?[0-9]{1,3}(?:\.[0-9]{1,17})?)"
    left = re.compile(r"ROOT LEFT (" + "|".join(pages) + r") card=" + edge + " layout=" + edge + " ink=" + edge)
    menu = re.compile(r"D\d+ MENU assistant\.(photo|camera|document|link) " + frame + " anchor " + frame)
    ui = re.compile(r"D\d+ (?:(?:ACTIVE )?FILTER " + frame + "(?: back " + frame + ")?"
                    r"|FIRST_FOCUS input=" + frame + " keyboard=" + frame + ")")

    def __init__(self, tests):
        self.tests = tests
        self.seen = {}
        self.started = set()
        self.invalid = False
        self.success = 0
        self.failed = False
        self.assertion = False
        self.issue = ""
        self.context = []

    def observe(self, line):
        if line.startswith("Test Case "):
            case = self.case.fullmatch(line)
            if not case or case[1] not in self.tests or case[1] in self.seen:
                self.invalid = True
                return
            name, status, seconds = case.groups()
            if status == "started":
                if name in self.started:
                    self.invalid = True
                self.started.add(name)
                self.issue, self.context = "", []
                return
            if self.assertion and status == "passed":
                self.invalid = True
            self.assertion = False
            self.seen[name] = (status, "" if status == "passed" else self.issue or name + "." + status)
            print("CASE", name, status, seconds or "?", "s", flush=True)
            if status != "passed":
                for detail in self.context[-6:]:
                    print("  ", detail, flush=True)
            self.issue, self.context = "", []
        elif re.fullmatch(r"\*\* TEST (?:EXECUTE )?SUCCEEDED \*\*", line):
            self.success += 1
        elif re.fullmatch(r"\*\* TEST (?:EXECUTE )?FAILED \*\*", line):
            self.failed = True
        elif re.fullmatch(r"ROOT HEADER progress=[\d.]+ title=" + self.frame + " button=" + self.frame +
                          r" ink=[\d.]+ sync=" + self.frame, line):
            print(line, flush=True)
            self.context.append(line)
        elif re.fullmatch(r"ROOT SAFE bar=" + self.frame + " button=" + self.frame, line):
            print(line, flush=True)
        elif line.startswith("ROOT LEFT "):
            # Emit a fixed page index and thousandths of a point only.
            match = self.left.fullmatch(line)
            if match:
                values = [round(float(value) * 1000) for value in match.groups()[1:]]
                print("ROOT LEFT", self.pages.index(match[1]), *values, flush=True)
        elif re.fullmatch(r"D52 (?:TITLE|DIR|ROOT|MOTION|UNDO|INK|CENTER|CARD|PICKER|ENTRY|EXIT|PRESENT|POSITION|SETTLE|PROJECT|BACKDROP|CLOSE|DRAFT|DRAG|PRESS|MOVE|PLACED|UNDOTAP|INSPECT|LOOKUP)(?: -?\d{1,6}){1,20}", line):
            print(line, flush=True)
            self.context.append(line)
        elif re.fullmatch(r"CONTROL [a-zA-Z0-9_.:-]{1,65} " + self.frame, line):
            self.context.append(line)
        elif line.startswith("D"):
            menu = self.menu.fullmatch(line)
            if menu:
                gap = float(menu[7]) - float(menu[3]) - float(menu[5])
                self.context.append(f"{line} gap={gap:g}")
                if gap < -1:
                    self.issue = "attachment.overlap"
                elif float(menu[5]) < 43.5:
                    self.issue = "attachment.height"
            elif self.ui.fullmatch(line):
                self.context.append(line)
            elif re.fullmatch(r"D\d+ CHAT app state \d+ controls \[[^\]]*\]", line):
                ids = re.findall(r'"(assistant\.(?:open|input|attach|history|thread|live)|tab\.today)"', line)
                self.context.append("visible " + " ".join(ids))
        elif "error:" in line:
            error_site(line)
            detail = re.search(r"(Control missing|Covered|Not hittable): ([a-zA-Z0-9_.:-]{1,60})", line)
            if detail:
                self.context.append(detail[0])
            if re.search(r"\b(?:XCTAssert\w*|XCTFail)\b", line):
                self.assertion = True
            # The temporary checkout itself is named "focused-…". Classify
            # only the diagnostic text and never print free-form messages.
            message = line.partition("error:")[2].lower()
            if re.search(r"\b(keyboards?|focus|first responder)\b", message):
                self.issue = "keyboard.focus"
            elif "failed to tap" in message:
                self.issue = "gesture.tap"
            elif "failed to press" in message or "failed to synthesize" in message:
                self.issue = "gesture.press"

    def finish(self, code, summary):
        counts = dict(totalTestCount=len(self.seen), expectedFailures=0)
        for status in ("passed", "failed", "skipped"):
            counts[status + "Tests"] = sum(row[0] == status for row in self.seen.values())
        missing = set(self.tests) - self.seen.keys()
        bad_summary = not isinstance(summary, dict) or any(
            type(summary.get(k)) is not int or summary[k] != n for k, n in counts.items())
        anomaly = self.invalid or self.assertion or bad_summary or (not counts["failedTests"] and not missing and
            (code != 0 or self.failed or self.success != 1 or summary.get("testFailures")
             or summary.get("result", "Passed") != "Passed"))
        if anomaly or missing:
            print("CHECK   unexpected/duplicate:", self.invalid, "summary mismatch:", bad_summary,
                  "exit:", code, "success markers:", self.success, "missing:", sorted(missing), flush=True)
        records = {name: ("missing", "ui.missing") for name in missing}
        for name, outcome in self.seen.items():
            records[name] = ("unverified", "ui.inconsistent") if anomaly and outcome == PASSED else outcome
        return records


def test_batch(command, tests, folder, inspection=None, clocks=None):
    if not tests or len(set(tests)) != len(tests) or any(not re.fullmatch(r"test[A-Za-z0-9_]+", t) for t in tests):
        raise ValueError("refusing non-exact XCTest selection")
    folder.mkdir()
    bundle = str(folder / "Focus.xcresult")
    selectors = ["-only-testing:ChaoXiUITests/ChaoXiUITests/" + name for name in tests]
    print("test-without-building", *selectors, flush=True)
    evidence = Cases(tests)
    with (folder / "simulator.log").open("x", encoding="utf8") as log:
        def observe(line):
            if clocks is not None and line.startswith("ROUTE_CLOCK"):
                try:
                    route_profile.clock_line(clocks, line)
                except ValueError:
                    evidence.invalid = True
                return
            if inspection and line == "D52 INSPECT 100":
                inspection()
            if Cases.case.fullmatch(line) or re.fullmatch(r"\*\* TEST (?:EXECUTE )?SUCCEEDED \*\*", line):
                log.write(line + "\n")
            evidence.observe(line)

        code = stream([*command, "-parallel-testing-enabled", "NO", *selectors,
                       "-resultBundlePath", bundle, "test-without-building"], observe)
    try:
        summary = json.loads(output(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", bundle]))
    except ERRORS:
        summary = None
    records = evidence.finish(code, summary)
    if all(row == PASSED for row in records.values()):
        output([*PYTHON, "Tools/check-results.py", str(folder), *selectors])
    return records


def toolchain():
    version = output(["xcodebuild", "-version"])
    sdks = [output(["xcrun", "--sdk", sdk, "--show-sdk-version"]) for sdk in ("iphoneos", "iphonesimulator")]
    if not re.fullmatch(r"Xcode 26\.[\d.]+\nBuild version \w+", version) or not all(
            re.fullmatch(r"26\.[\d.]+", sdk) for sdk in sdks):
        raise ValueError("expected Xcode and SDKs 26.x")
    return dict(xcode=version.replace("\n", " "), deviceSDK=sdks[0], simulatorSDK=sdks[1],
                arch=platform.machine(), scheme="ChaoXi", configuration="Release",
                optimization="-O", simulatorFixture="DEBUG", predecessorConfiguration="Release")


def predecessor(sha):
    previous = ROOT / "Build/Previous"
    if not shutil.which("codesign"):
        return "migration.codesign"
    if previous.is_symlink() or output(["git", "rev-parse", "HEAD"], previous) != sha:
        return "migration.predecessor"
    if output(["git", "status", "--porcelain", "--ignored"], previous):
        return "migration.dirty"
    try:
        output([*PYTHON, "Tools/upgrade-simulator.py", "--preflight"])
    except ERRORS:
        return "migration.fixture"
    return ""


def compile_target(command, target):
    sites = []

    def diagnose(line):
        site = error_site(line)
        if site:
            sites.append(site)

    if stream(command, diagnose):
        return target + ".compile" + ("." + sites[0] if sites else "")
    return ""


def device_build(folder):
    error = compile_target([*BUILD, "-quiet", "-destination", "generic/platform=iOS", "-derivedDataPath", str(folder),
                            "ONLY_ACTIVE_ARCH=NO", "CODE_SIGN_ENTITLEMENTS=", *UNSIGNED, "build"], "device")
    if error:
        return "failed", error
    app = folder / "Build/Products/Release-iphoneos/ChaoXi.app"
    checks = runpy.run_path(str(ROOT / "Tools/package-device.py"))
    for path, name, check in ((app, "ChaoXi", "check_identity"),
                              (app / "PlugIns/StudioShare.appex", "StudioShare", "check_extension")):
        if (not (path / name).is_file() or (path / "_CodeSignature").exists()
                or (path / "embedded.mobileprovision").exists()):
            raise ValueError("expected unsigned app and extension")
        checks[check](plistlib.loads((path / "Info.plist").read_bytes()))
    print(output([*PYTHON, "Tools/check-device-symbols.py", str(app)]), flush=True)
    return PASSED


@contextmanager
def simulator(pair, lane, times):
    name = "ChaoXi-Test-" + lane + "-" + uuid.uuid4().hex
    device = None
    try:
        phase = "create"
        try:
            with timed(times, "prepare." + lane):
                device = str(uuid.UUID(output([*SIM, phase, name, *pair]))).upper()
                if lane != "ui":
                    phase = "boot"
                    output([*SIM, phase, device])
                    phase = "bootstatus"
                    output([*SIM, phase, device, "-b"])
        except ERRORS as error:
            print("BLOCKED", lane, phase, type(error).__name__, flush=True)
            raise
        yield device
    finally:
        if device:
            subprocess.run([*SIM, "shutdown", device], capture_output=True)
            output([*SIM, "delete", device])


@contextmanager
def timed(times, label):
    print("BEGIN", label, flush=True)
    start = time.monotonic()
    try:
        yield
    finally:
        times[label] = round(time.monotonic() - start, 3)
        print("SECONDS", label, times[label], flush=True)


COMPACT_TEST = "testCompactPhoneHeaderAndTasks52"
COMPACT_MODELS = ["com.apple.CoreSimulator.SimDeviceType.iPhone-" + name
                  for name in ("SE-3rd-generation", "13-mini", "12-mini", "16e", "14", "13", "12")]


def compact_model(inventory, runtime):
    # Keep architecture, OS and build-for-testing output identical. Do not
    # silently substitute an Island model or constrain a large screen in code.
    config = next((r for r in inventory.get("runtimes", []) if r.get("identifier") == runtime), {})
    supported = {d.get("identifier") for d in config.get("supportedDeviceTypes", [])}
    installed = {d.get("identifier") for d in inventory.get("devicetypes", [])}
    for model in COMPACT_MODELS:
        if model in (supported or installed) and (not installed or model in installed):
            return model
    return ""


def document_sample(device):
    """Seed only this run's disposable simulator. Never use the default booted device."""
    device = str(uuid.UUID(device)).upper()
    groups = output([*SIM, "get_app_container", device, "com.apple.DocumentsApp", "groups"])
    # The local provider owns "On My iPhone", independent of our app's private Documents.
    locations = [line.split(None, 1)[1] for line in groups.splitlines() if
                 re.match(r"^group\.com\.apple\.FileProvider\.LocalStorage\s+", line)]
    if len(locations) != 1:
        raise ValueError("local provider unavailable")
    root = Path(locations[0].strip()).resolve(strict=True)
    if device not in (part.upper() for part in root.parts) or not root.is_dir():
        raise ValueError("wrong simulator provider")
    directory = root / "File Provider Storage"
    if directory.is_symlink():
        raise ValueError("invalid provider")
    directory.mkdir(exist_ok=True)
    with (directory / "DailySample.txt").open("xb") as file:
        file.write(b"Synthetic document")


def ui_command(folder, device):
    cmd = list(BUILD)
    project = folder / "instrumented/ChaoXi.xcodeproj"
    if project.exists():
        cmd[2] = str(project)
    return [*cmd, SIM_FIXTURE, "-destination", "platform=iOS Simulator,id=" + device,
            "-derivedDataPath", str(folder / "ui"), *UNSIGNED]


def check_registration(device):
    # bootstatus can finish while LaunchServices is still initializing.
    # Exercise the registry on this disposable simulator before XCTest.
    # Never log its contents or prelaunch the app under test.
    if not output([*SIM, "listapps", device]):
        raise ValueError("empty simulator application registry")
    print("PASS   Simulator application registry responded", flush=True)


def ui_run(folder, device, tests, batch_size, outcomes, times):
    probes = (task_timing.TEST, route_profile.DEFERRED, route_profile.CONTROL, route_profile.INSPECT)
    if any(t in tests for t in probes):
        route_profile.instrument(ROOT, ROOT, folder / "instrumented")
    cmd = ui_command(folder, device)
    with timed(times, "compile.ui"):
        error = compile_target([*cmd, "-quiet", "build-for-testing"], "ui")
        if error:
            outcomes.update(dict.fromkeys(tests, ("blocked", error)))
            return
    # On a small hosted Mac, building the optimized target for many minutes
    # beside SpringBoard can leave both Photos and app launches unresponsive.
    # Use the same destination, but boot it only when the UI binary is ready.
    with timed(times, "boot.ui"):
        output([*SIM, "bootstatus", device, "-b"])
        check_registration(device)
    if "testDailyDocument" in tests:
        try:
            document_sample(device)
            print("D52 PICKER 1", flush=True)
        except ERRORS:
            print("D52 PICKER 0", flush=True)
            outcomes["testDailyDocument"] = ("blocked","simulator.document")
            tests = [test for test in tests if test != "testDailyDocument"]
    if "testDailyPhoto" in tests:
        # A local, text-free PNG. Do not depend on the simulator's stock photo format.
        import base64
        picture = folder / "blank.png"
        picture.write_bytes(base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        try:
            output([*SIM,"addmedia",device,str(picture)])
        except ERRORS as error:
            print("BLOCKED simulator.photo", type(error).__name__, flush=True)
            outcomes["testDailyPhoto"] = ("blocked","simulator.photo")
            tests = [test for test in tests if test != "testDailyPhoto"]
    size = batch_size or max(len(tests), 1)
    ordinary = [name for name in tests if name not in (*probes, task_timing.EDITOR_TEST, COMPACT_TEST)]
    batches = [ordinary[i:i + size] for i in range(0, len(ordinary), size)]
    if task_timing.EDITOR_TEST in tests:
        batches.append([task_timing.EDITOR_TEST])
    if route_profile.INSPECT in tests:
        batches.append([route_profile.INSPECT])
    if route_profile.CONTROL in tests:
        batches.append([route_profile.CONTROL])
    if task_timing.TEST in tests:
        # Measure after the other work, with the same already-built UI test binary.
        batches.append([task_timing.TEST])
    if route_profile.DEFERRED in tests:
        batches.append([route_profile.DEFERRED])
    for index, batch in enumerate(batches):
        clocks = []
        with timed(times, "tests." + str(index + 1)):
            try:
                directory = folder / ("batch-" + str(index))
                if batch == [route_profile.INSPECT]:
                    # A separate inspection, never concurrent with timings.
                    with ThreadPoolExecutor(max_workers=1) as worker:
                        samples = []

                        def inspect():
                            if not samples:
                                samples.append(worker.submit(route_profile.sample_inspection, device, output, directory))

                        outcomes.update(test_batch(cmd, batch, directory, inspection=inspect))
                        if samples:
                            samples[0].result()
                        else:
                            print("PROFILE lookup missing signal", flush=True)
                elif batch == [route_profile.DEFERRED]:
                    with timed(times, "tests.deferred"):
                        outcomes.update(test_batch(cmd, batch, directory, clocks=clocks))
                elif batch == [task_timing.TEST]:
                    outcomes.update(test_batch(cmd, batch, directory, clocks=clocks))
                else:
                    outcomes.update(test_batch(cmd, batch, directory))
            except ERRORS:
                outcomes.update(dict.fromkeys(batch, ("unverified", "ui.runner")))
        if batch == [task_timing.EDITOR_TEST]:
            try:
                task_timing.editor_events(device, output)
                route_profile.drag_status(route_profile.container(device, output))
            except ERRORS as error:
                print("TIMING incomplete editor evidence", type(error).__name__, flush=True)
                if outcomes[task_timing.EDITOR_TEST] == PASSED:
                    outcomes[task_timing.EDITOR_TEST] = ("unverified", "editor.sequence")
        if batch == [route_profile.CONTROL]:
            with timed(times, "tests.controls"):
                try:
                    if outcomes[route_profile.CONTROL] == PASSED:
                        route_profile.collect(route_profile.container(device, output), "candidate-O", "moves")
                except ERRORS as error:
                    print("ROUTE missing moves", type(error).__name__, flush=True)
                    outcomes[route_profile.CONTROL] = ("unverified", "route.moves")
                try:
                    route_profile.controls(device, output, folder, "candidate-O", sample=True)
                except ERRORS as error:
                    print("ROUTE missing controls", type(error).__name__, flush=True)
                    if outcomes[route_profile.CONTROL] == PASSED:
                        outcomes[route_profile.CONTROL] = ("unverified", "route.controls")
        if batch in ([task_timing.TEST], [route_profile.DEFERRED]) and outcomes[batch[0]] == PASSED:
            mode = "taps" if batch == [task_timing.TEST] else "deferred"
            try:
                if mode == "taps":
                    task_timing.summarize(task_timing.samples(device, output), "candidate-O")
                route_profile.collect(route_profile.container(device, output), "candidate-O", mode, clocks=clocks)
            except ERRORS as error:
                print("TIMING missing candidate evidence", mode, type(error).__name__, flush=True)
                outcomes[batch[0]] = ("unverified", "timing.candidate" if mode == "taps" else "route.deferred")


def profile_previous(folder, pair, times, optimized=False, with_controls=False, with_deferred=False):
    # Separate simulator, copied sources and selection. Never overwrite the
    # pinned predecessor or install a profiling build as the upgrade seed.
    with simulator(pair, "comparison", times) as device:
        project = task_timing.measured(ROOT, folder / "reference")
        settings = ["Release", SIM_FIXTURE] if optimized else ["Debug"]
        cmd = ["xcodebuild", "-project", str(project), "-scheme", "ChaoXi", "-configuration", *settings,
               "-destination", "platform=iOS Simulator,id=" + device,
               "-derivedDataPath", str(folder / "comparison"), *UNSIGNED]
        with timed(times, "compile.comparison"):
            error = compile_target([*cmd, "-quiet", "build-for-testing"], "comparison")
            if error:
                return error, error
        with timed(times, "tests.comparison"):
            check_registration(device)
            label = "previous-O" if optimized else "previous-Onone"
            issue = ""
            if with_controls:
                # Same operation order and waits as the candidate. Keep
                # collecting independent timings even if one route fails.
                try:
                    moves = test_batch(cmd, [route_profile.CONTROL], folder / "comparison-scroll")
                    if moves[route_profile.CONTROL] != PASSED:
                        issue = "comparison.scroll"
                    else:
                        route_profile.collect(route_profile.container(device, output), label, "moves")
                except ERRORS as error:
                    print("ROUTE missing previous moves", type(error).__name__, flush=True)
                    issue = "comparison.scroll"
                try:
                    route_profile.controls(device, output, folder, label, sample=True)
                except ERRORS as error:
                    print("ROUTE missing previous controls", type(error).__name__, flush=True)
                    issue = issue or "comparison.controls"
            try:
                clocks = []
                result = test_batch(cmd, [task_timing.TEST], folder / "comparison-test", clocks=clocks)
                if result[task_timing.TEST] != PASSED:
                    issue = "comparison.test"
                else:
                    task_timing.summarize(task_timing.samples(device, output), label)
                    route_profile.collect(route_profile.container(device, output), label, "taps", clocks=clocks)
            except ERRORS as error:
                print("TIMING missing reference taps", type(error).__name__, flush=True)
                issue = issue or "comparison.evidence"
            deferred_issue = ""
            if with_deferred:
                with timed(times, "tests.comparison.deferred"):
                    try:
                        clocks = []
                        result = test_batch(cmd, [route_profile.DEFERRED], folder / "comparison-deferred", clocks=clocks)
                        if result[route_profile.DEFERRED] != PASSED:
                            deferred_issue = "comparison.deferred"
                        else:
                            route_profile.collect(route_profile.container(device, output), label, "deferred", clocks=clocks)
                    except ERRORS as error:
                        print("TIMING missing reference control", type(error).__name__, flush=True)
                        deferred_issue = "comparison.deferred"
    return issue, deferred_issue


def migration(folder, device, outcomes, times):
    previous, current = RELEASES[-2:]
    events = []
    phase = "migration.preflight"
    start = time.monotonic()
    reason = ""

    def observe(line):
        nonlocal phase, start, reason
        if re.fullmatch(r"BEGIN   (?:compile|migration)\.(?:seed|upgrade|reopen)", line):
            now = time.monotonic()
            times[phase] = round(now - start, 3)
            print("SECONDS", phase, times[phase], line, flush=True)
            phase, start = line.split()[-1], now
        elif re.fullmatch(r"Keychain OSStatus (?:seed|upgrade|reopen) (?:-?\d+|unknown)", line):
            reason = "keychain." + line.split()[-1]
            print(line, flush=True)
        elif re.fullmatch(r"(?:Expected simulator-local ad hoc identity|Unexpected simulator build|"
                          r"Missing previous checkpoint): (?:seed|upgrade|reopen)", line):
            print(line, flush=True)
            reason = "migration.identity" if "identity" in line else "migration.checkpoint"
        elif re.fullmatch(r"Fixture milestones: (?:seed|upgrade|reopen)(?: (?:cache-saved|keychain-saved|"
                          r"sample-decoded|archive-opened|records-checked|archives-checked))*", line):
            print(line, flush=True)
        elif line.startswith(("PASS   Temporary simulator-only ad hoc identity ", "Install com.chengslog.chaoxi ",
                              "PASS   Upgrade simulator ", "PASS   Upgrade ", "PASS   Reopen ")):
            events.append(line.split(": ", 1)[0])
            if line.startswith("PASS   Upgrade simulator ") and line.split()[-1] in STAGES:
                print("PASS   Upgrade simulator", line.split()[-1], flush=True)
            elif re.fullmatch(r"(?:PASS   Temporary simulator-only ad hoc identity [0-9]+|"
                              r"Install com\.chengslog\.chaoxi [0-9.]+ [0-9]+)", line):
                print(line, flush=True)
        else:
            error_site(line)

    code = stream([*PYTHON, "Tools/upgrade-simulator.py", device, str(folder)], observe)
    times[phase] = round(time.monotonic() - start, 3)
    print("SECONDS", phase, times[phase], flush=True)
    expected = []
    for (version, build), stage in zip((previous, current), STAGES):
        expected.extend(["PASS   Temporary simulator-only ad hoc identity " + build,
                         f"Install com.chengslog.chaoxi {version} {build}", "PASS   Upgrade simulator " + stage])
    expected += ["PASS   Upgrade simulator reopen", f"PASS   Upgrade {previous[1]} to {current[1]} without uninstall",
                 f"PASS   Reopen {current[1]} with private conversation, text, card and image retained, empty foreground chat and explicit history restore"]
    if code == 0 and not reason and events == expected:
        outcomes.update(dict.fromkeys(STAGES, PASSED))
        return
    failed = False
    for i, stage in enumerate(STAGES):
        if failed:
            outcomes[stage] = ("blocked", reason or phase)
        elif i < 2 and events[:3*(i+1)] == expected[:3*(i+1)]:
            outcomes[stage] = PASSED
        else:
            outcomes[stage] = ("failed", reason or phase)
            failed = True


def execute(plan, parallel, batch_size):
    start = time.monotonic()
    if sys.platform != "darwin" or os.environ.get("GITHUB_ACTIONS") != "true":
        raise ValueError("run requires the disposable public macOS runner")
    head = output(["git", "rev-parse", "HEAD"])
    if head != os.environ["GITHUB_SHA"] or output(["git", "status", "--porcelain", "--untracked-files=no"]):
        raise ValueError("dirty or unexpected runner checkout")
    times = {}
    with timed(times, "preflight"):
        preflight(public=True)
        environment = toolchain()
    outcomes = dict.fromkeys(plan["checks"], ("blocked", "not-run"))
    tests = [t for t in outcomes if t.startswith("test")]
    lanes = {}
    if "upgrade" in outcomes:
        try:
            with timed(times, "check.upgrade"):
                issue = predecessor(plan["scope"]["previous"])
        except ERRORS:
            issue = "migration.predecessor"
        if issue:
            print("BLOCKED", issue, flush=True)
            outcomes.update(dict.fromkeys(STAGES, ("blocked", issue)))
        else:
            lanes["upgrade"] = STAGES
    if tests:
        lanes["ui"] = tests
    if lanes:
        try:
            inventory = json.loads(output([*SIM, "list", "-j"]))
            pair = choose(inventory)
            if COMPACT_TEST in tests:
                environment["compactDevice"] = compact_model(inventory, pair[1])
            environment.update(device=pair[0], runtime=pair[1])
        except ERRORS:
            for names in lanes.values():
                outcomes.update(dict.fromkeys(names, ("blocked", "simulator.inventory")))
            lanes.clear()
    print("ROUND", plan["phase"], plan["key"], "parallel" if parallel and len(lanes) == 2 else "serial",
          "batch", batch_size or len(tests), flush=True)
    print("ENV", environment, flush=True)
    if Path("/usr/sbin/sysctl").is_file():
        for key in ("hw.memsize", "hw.logicalcpu"):
            value = subprocess.run(["/usr/sbin/sysctl", "-n", key], capture_output=True, text=True)
            if value.returncode == 0 and value.stdout.strip().isdigit():
                print("RESOURCE", key, value.stdout.strip(), flush=True)
    with tempfile.TemporaryDirectory(dir=os.environ["RUNNER_TEMP"], prefix="focused-") as tmp:
        folder = Path(tmp)
        if "device" in outcomes:
            with timed(times, "compile.device"):
                try:
                    outcomes["device"] = device_build(folder / "device")
                except (*ERRORS, SystemExit):
                    outcomes["device"] = ("failed", "device.product")

        def run_lane(lane):
            try:
                with simulator(pair, lane, times) as device:
                    if lane == "ui":
                        ui_run(folder, device, tests, batch_size, outcomes, times)
                    else:
                        migration(folder, device, outcomes, times)
            except ERRORS as error:
                print("BLOCKED", "simulator." + lane, type(error).__name__, flush=True)
                outcomes.update(dict.fromkeys(lanes[lane], ("blocked", "simulator." + lane)))

        if parallel and len(lanes) == 2:
            with ThreadPoolExecutor(max_workers=2) as pool:
                list(pool.map(run_lane, lanes))
        else:
            for lane in lanes:
                run_lane(lane)
        if outcomes.get(COMPACT_TEST) == ("blocked", "not-run"):
            # Both primary simulators have been removed. Reuse the same UI
            # bundle on another model with exactly one test-without-building.
            model = environment.get("compactDevice")
            if not model:
                outcomes[COMPACT_TEST] = ("blocked", "simulator.no-compact-model")
            else:
                try:
                    with simulator((model, pair[1]), "compact", times) as device:
                        with timed(times, "tests.compact"):
                            outcomes.update(test_batch(ui_command(folder, device), [COMPACT_TEST], folder / "compact"))
                except ERRORS:
                    outcomes[COMPACT_TEST] = ("blocked", "simulator.compact")
        comparison = plan.get("compareRelease", False)
        if (task_timing.TEST in tests and "ui" in lanes and
                (comparison or (plan["phase"] == "first" and "upgrade" in lanes))):
            with_deferred = comparison and route_profile.DEFERRED in tests
            try:
                issue = predecessor(plan["scope"]["previous"]) if comparison else ""
                deferred_issue = issue
                if not issue:
                    issue, deferred_issue = profile_previous(
                        folder, pair, times, optimized=comparison,
                        with_controls=comparison and route_profile.CONTROL in tests, with_deferred=with_deferred)
            except ERRORS as error:
                print("TIMING missing reference evidence", type(error).__name__, flush=True)
                issue = deferred_issue = "comparison.evidence"
            if with_deferred and deferred_issue and outcomes[route_profile.DEFERRED] == PASSED:
                outcomes[route_profile.DEFERRED] = ("unverified", deferred_issue)
            if issue:
                print("COMPARISON", issue, flush=True)
                if outcomes[task_timing.TEST] == PASSED:
                    outcomes[task_timing.TEST] = ("unverified", issue)
    if toolchain() != {k: v for k, v in environment.items() if k not in ("device", "runtime", "compactDevice")}:
        raise ValueError("toolchain changed during execution")
    times["wall"] = round(time.monotonic() - start, 3)
    print("SECONDS wall", times["wall"])
    return dict(key=plan["key"], phase=plan["phase"], release=plan["release"],
                inputs=inputs(), head=head, finished=int(time.time()),
                run=os.environ["GITHUB_RUN_ID"] + "." + os.environ["GITHUB_RUN_ATTEMPT"],
                environment=environment, outcomes=outcomes, seconds=times)
