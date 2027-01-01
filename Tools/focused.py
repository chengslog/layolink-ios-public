"""Prepare one explicit focused iOS round, execute it, or check its receipt."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import time
import uuid

from focused_xcode import ROOT, STAGES, COMPACT_MODELS, COMPACT_TEST, inputs, preflight, execute
from task_timing import TEST as TIMING_TEST
from route_profile import CONTROL, DEFERRED
from release_versions import VERSION, BUILD

PHASES = ("first", "repair", "final")
AGE = 24 * 3600
LABEL = r"[a-z][a-z0-9-]{0,63}"
METHOD = r"test[A-Za-z0-9_]+"
STATUS = {"passed", "failed", "skipped", "missing", "blocked", "unverified"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read(path):
    def unique(items):
        obj = dict(items)
        require(len(items) == len(obj), "duplicate JSON key")
        return obj

    return json.loads(path.read_text("utf-8-sig").strip().removeprefix("FOCUSED_RESULT "), object_pairs_hook=unique)


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, allow_nan=False).encode()).hexdigest()


def checksum(data):
    return digest({k: v for k, v in data.items() if k != "checksum"})


def check_scope(scope):
    require(isinstance(scope, dict) and set(scope) == {"id", "previous", "groups"}
            and re.fullmatch(LABEL, scope["id"]) and re.fullmatch("[a-f0-9]{40}", scope["previous"]),
            "expected a scope id, a pinned public predecessor SHA and groups")
    groups = scope["groups"]
    require(isinstance(groups, dict) and groups, "no affected groups")
    tests = set()
    for name, methods in groups.items():
        require(re.fullmatch(LABEL, name) and name not in ("device", *STAGES)
                and isinstance(methods, list) and methods, "invalid or empty group")
        for method in methods:
            require(isinstance(method, str) and re.fullmatch(METHOD, method), "invalid XCTest name")
            tests.add(method)
    source = (ROOT / "UITests/ChaoXiUITests.swift").read_text("utf8")
    found = re.findall(r"(?m)^\s*(?:@MainActor\s+)?func\s+(" + METHOD + r")\s*\(\s*\)", source)
    unknown = sorted(t for t in tests if found.count(t) != 1)
    require(not unknown, "unknown or ambiguous XCTest: " + ", ".join(unknown))
    return ["device", *STAGES, *sorted(tests)]


def validate(plan, current=True):
    require(plan["key"] == digest({k: v for k, v in plan.items() if k != "key"}), "changed round plan")
    full = set(check_scope(plan["scope"]))
    checks = set(plan["checks"])
    require(isinstance(plan["checks"], dict) and plan["phase"] in PHASES and checks and checks <= full and
            (not checks.intersection(STAGES) or checks.issuperset(STAGES)) and
            (plan["phase"] == "repair" or checks == full), "invalid or incomplete selection")
    require(plan["release"] == [VERSION, BUILD], "release changed")
    compare = plan.get("compareRelease", False)
    require(type(compare) is bool and (not compare or plan["phase"] in ("repair", "final") and TIMING_TEST in checks),
            "Release comparison needs the timing test in a repair round or final")
    if current:
        require(plan["inputs"] == inputs(), "candidate or tools changed, prepare a fresh plan")
        require(-300 <= time.time() - plan["created"] <= AGE, "expired or future plan")


def inspect(plan, result):
    """Validate previous evidence even when using it only to queue unfinished checks."""
    validate(plan, current=False)
    require(result["checksum"] == checksum(result), "changed or truncated receipt")
    require(result["key"] == plan["key"] and result["inputs"] == plan["inputs"]
            and result["phase"] == plan["phase"] and result["release"] == plan["release"]
            and re.fullmatch("[0-9a-f]{40}", result["head"])
            and re.fullmatch(r"[1-9]\d*\.[1-9]\d*", result["run"]), "wrong result or build inputs")
    require(plan["created"] - 300 <= result["finished"] <= time.time() + 300
            and time.time() - result["finished"] <= AGE, "expired or out-of-order result")
    environment = result["environment"]
    require(environment["configuration"] == "Release" and environment["scheme"] == "ChaoXi"
            and environment.get("optimization") == "-O" and environment.get("simulatorFixture") == "DEBUG"
            and environment.get("predecessorConfiguration") == "Release"
            and environment["xcode"].startswith("Xcode 26.") and environment["arch"]
            and all(environment[k].startswith("26.") for k in ("deviceSDK", "simulatorSDK")),
            "unexpected build environment")
    outcomes = result["outcomes"]
    require(set(outcomes) == set(plan["checks"]), "missing or unexpected result keys")
    reasons = set()
    for status, reason in outcomes.values():
        require(status in STATUS and (reason == "" if status == "passed" else
                re.fullmatch(r"[A-Za-z0-9_.-]+", reason)), "invalid outcome")
        if reason:
            reasons.add(reason)
    if not reasons:
        times = result["seconds"]
        expected = {"wall", "preflight"}
        if "device" in outcomes:
            expected.add("compile.device")
        if plan.get("compareRelease"):
            expected.update(["prepare.comparison", "compile.comparison", "tests.comparison"])
        if CONTROL in outcomes:
            expected.add("tests.controls")
        if DEFERRED in outcomes:
            expected.add("tests.deferred")
            if plan.get("compareRelease"):
                expected.add("tests.comparison.deferred")
        if "upgrade" in outcomes:
            expected.update(["prepare.upgrade", "compile.seed", "compile.upgrade", *("migration." + s for s in STAGES)])
        if any(t.startswith("test") for t in outcomes):
            expected.update(["prepare.ui", "compile.ui"])
            if any(t.startswith("test") and t != COMPACT_TEST for t in outcomes):
                expected.add("tests.1")
            if COMPACT_TEST in outcomes:
                require(environment.get("compactDevice") in COMPACT_MODELS
                        and environment["compactDevice"] != environment.get("device"), "missing compact destination")
                expected.update(["prepare.compact", "tests.compact"])
        if outcomes.keys() - {"device"}:
            require(environment.get("device") and environment.get("runtime"), "missing destination")
        require(expected <= times.keys() and all(type(t) in (float, int) and t >= 0 for t in times.values()),
                "missing stage evidence")
    # Count a common symptom once per round, regardless of how many paths hit it.
    return {reason: [*plan["history"].get(reason, []), plan["hypothesis"]] for reason in sorted(reasons)}


def prepare(phase, scope, after=None, touched=(), hypothesis="", compare_release=False):
    full = check_scope(scope)
    require(phase in PHASES and (phase == "first") == (after is None),
            "supply --after PLAN RESULT only for repair and final")
    require(not hypothesis or re.fullmatch(LABEL, hypothesis), "use a short public hypothesis slug")
    groups = scope["groups"]
    require(not touched or phase == "repair" and set(touched) <= {*groups, "device", "upgrade"},
            "use --touch only with a declared repair group, device or upgrade")
    checks, history = {}, {}

    def include(names, why):
        for name in names:
            reasons = checks.setdefault(name, [])
            if why not in reasons:
                reasons.append(why)

    if after:
        last, result = after
        history = inspect(last, result)
        old = last["scope"]
        require(scope["id"] == old["id"] and scope["previous"] == old["previous"],
                "previous result is for another scope or predecessor")
        for group, names in old["groups"].items():
            require(set(names) <= set(groups.get(group, [])), "do not drop previous coverage: " + group)
        for reason, attempts in history.items():
            if len(attempts) >= 2:
                require(hypothesis and hypothesis not in attempts,
                        f"{reason} repeated {len(attempts)} rounds, compare evidence and supply a new --hypothesis")
        if phase == "repair":
            for name, (status, reason) in result["outcomes"].items():
                if status != "passed":
                    include(STAGES if name in STAGES else [name], status + "/" + reason)
            for group, names in groups.items():
                if set(names) - set(old["groups"].get(group, [])):
                    include(names, "expanded/" + group)
            for group in touched:
                include({"device": ["device"], "upgrade": STAGES}.get(group, groups.get(group)), "touch/" + group)
    if phase != "repair":
        include(full, phase)
    require(checks, "empty repair, use final or declare a directly affected group")
    require(not compare_release or phase in ("repair", "final") and TIMING_TEST in checks,
            "Release comparison needs the timing test in a repair round or final")
    plan = dict(phase=phase, scope=scope, release=[VERSION, BUILD], inputs=inputs(),
                created=int(time.time()), nonce=uuid.uuid4().hex, checks=checks,
                history=history, hypothesis=hypothesis, compareRelease=compare_release)
    return dict(plan, key=digest(plan))


def verdict(plan, result):
    history = inspect(plan, result)
    for name, (status, reason) in result["outcomes"].items():
        print(f"{name} {status} {reason}".rstrip())
    for reason, attempts in history.items():
        if len(attempts) >= 2:
            print("STOP", reason, "repeated", len(attempts), "rounds. New hypothesis or method required.")
    if history:
        return "INCOMPLETE"
    return "REPAIR_ONLY" if plan["phase"] == "repair" else "ACCEPTED"


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    commands = parser.add_subparsers(dest="command", required=True)
    plan_cmd = commands.add_parser("plan", allow_abbrev=False)
    plan_cmd.add_argument("phase", choices=PHASES)
    plan_cmd.add_argument("scope", type=Path)
    plan_cmd.add_argument("--base", default="HEAD", help="full local baseline SHA for git diff --check")
    plan_cmd.add_argument("--after", type=Path, nargs=2, metavar=("PLAN", "RESULT"))
    plan_cmd.add_argument("--touch", action="append", default=[])
    plan_cmd.add_argument("--hypothesis", default="")
    plan_cmd.add_argument("--compare-release", action="store_true",
                          help="run the same selected timing probe on an isolated Release copy of the predecessor")
    plan_cmd.add_argument("--out", type=Path, required=True)
    for command in ("run", "verify", "previous"):
        cmd = commands.add_parser(command, allow_abbrev=False)
        cmd.add_argument("plan", type=Path)
        if command == "run":
            cmd.add_argument("--parallel", action="store_true", help="allow a second isolated simulator")
            cmd.add_argument("--batch-size", type=int, help="split UI tests without rebuilding")
        if command == "verify":
            cmd.add_argument("result", type=Path)
            cmd.add_argument("--scope", type=Path, required=True, help="current acceptance declaration")
            cmd.add_argument("--run", required=True, help="expected Actions run-id.attempt")
    args = parser.parse_args()
    if args.command == "plan":
        after = [read(p) for p in args.after] if args.after else None
        plan = prepare(args.phase, read(args.scope), after, args.touch, args.hypothesis, args.compare_release)
        preflight(base=args.base)
        validate(plan)
        args.out.parent.mkdir(parents=True, exist_ok=True)
        with args.out.open("x", encoding="utf8") as stream:
            json.dump(plan, stream, indent=2)
        print("PLAN", args.phase, plan["key"], "inputs", plan["inputs"])
        for name, why in plan["checks"].items():
            print(" ", name, ", ".join(why))
        print("PENDING   Xcode execution and acceptance")
        return 0
    plan = read(args.plan)
    validate(plan)
    if args.command == "previous":
        print(plan["scope"]["previous"] if "upgrade" in plan["checks"] or plan.get("compareRelease") else "")
        return 0
    if args.command == "verify":
        result = read(args.result)
        require(read(args.scope) == plan["scope"], "acceptance scope changed, prepare a full round")
        head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
        require(result["run"] == args.run and result["head"] == head, "stale run, attempt or checkout")
        status = verdict(plan, result)
        print(status)
        return int(status != "ACCEPTED")
    require(args.batch_size is None or args.batch_size > 0, "invalid batch size")
    result = execute(plan, args.parallel, args.batch_size)
    result["checksum"] = checksum(result)
    validate(plan)
    status = verdict(plan, result)
    print("FOCUSED_RESULT", json.dumps(result, separators=(",", ":"), allow_nan=False))
    print(status)
    return int(status == "INCOMPLETE")


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, TypeError, KeyError, AttributeError, OSError, subprocess.SubprocessError) as error:
        sys.exit("BLOCKED   " + (str(error) if isinstance(error, ValueError) else type(error).__name__))
