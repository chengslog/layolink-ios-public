"""Operator entry for a clean, reviewed public checkout. No publication or status writes."""
from __future__ import annotations

import argparse
import ast
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
from zipfile import BadZipFile

from delivery_api import (GitHub, Target, check_origin, read_transfer, recheck, run_url,
                          verify_package, wait)
from device_proof import REPO, WORKFLOW_ID, read_recipient, recipient_digest, release_branch, require
from symbol_store import Store

URL = f"https://github.com/{REPO}.git"
MODES = ("package", "full", "test-package", "quick", "regression", "targeted",
         "entries", "scenes", "controls", "receipt", "upgrade", "core")


def git(root, *args):
    return subprocess.check_output(["git", *args], cwd=root, encoding="utf8").strip()


def releases(root):
    tree = ast.parse((root / "Tools/release_versions.py").read_text("utf8"))
    assignments = [n for n in tree.body if isinstance(n, ast.Assign) and len(n.targets) == 1
                   and isinstance(n.targets[0], ast.Name) and n.targets[0].id == "RELEASES"]
    require(len(assignments) == 1, "expected one public RELEASES table")
    rows = ast.literal_eval(assignments[0].value)
    previous, current = rows[-2:]
    for version, build in (previous, current):
        release_branch(version, build)
    require(tuple(map(int, current[0].split("."))) > tuple(map(int, previous[0].split(".")))
            and int(current[1]) > int(previous[1]), "release version/build must increase")
    return previous, current


def safety_checks(root):
    for name in ("check-modes.py", "check-public.py"):
        subprocess.run([sys.executable, "-B", f"Tools/{name}"], cwd=root, check=True)


def checkout(api, root, mode):
    require(not os.getenv("GITHUB_ACTIONS"), "use a separate operator process after the run")
    require(Path(git(root, "rev-parse", "--show-toplevel")).resolve() == root.resolve()
            and git(root, "remote", "get-url", "origin") == URL
            and git(root, "remote", "get-url", "--push", "--all", "origin") == URL,
            "expected a separate public clone, never a private source checkout")
    require(not git(root, "status", "--porcelain"), "commit and review all changes before dispatch")
    branch = git(root, "branch", "--show-current")
    sha = git(root, "rev-parse", "HEAD")
    require(re.fullmatch("[A-Za-z0-9._/-]+", branch), "expected a named public branch")
    check_origin(api, branch, sha)
    safety_checks(root)
    if mode not in ("package", "full", "test-package"):
        return branch, sha, None
    _, (version, build) = releases(root)
    target = Target(sha, branch, version, build)
    require(target.test == (mode == "test-package"), "isolated branches require test-package and cannot publish")
    return branch, sha, target


def no_duplicate(api, sha, for_ipa):
    pages = api.pages(f"actions/workflows/{WORKFLOW_ID}/runs?head_sha={sha}&per_page=100")
    runs = [run for page in pages for run in page["workflow_runs"]]
    require(len(runs) == pages[0]["total_count"] == len({r["id"] for r in runs}), "incomplete run list")
    for run in runs:
        require(run["status"] == "completed", f"another check is still active: {run_url(run['id'])}")
        if for_ipa:
            artifacts = api.pages(f"actions/runs/{run['id']}/artifacts?per_page=100")
            items = [a for page in artifacts for a in page["artifacts"]]
            require(len(items) == artifacts[0]["total_count"], "incomplete prior artifact list")
            require(not any(a["expired"] is False and a["name"] == "LayoLink-unsigned" for a in items),
                    f"reuse the existing package with --finish {run['id']}, do not rebuild")


def finish(api, store, target, mode, run_id, transfer=None, verify_only=False):
    run, item, proof = verify_package(api, run_id, target, mode)
    if not store.path(run_id).exists() and not verify_only:
        require(recipient_digest(read_recipient(store.recipient())) == proof["recipient"],
                "recover on the machine holding the original recipient key")
        if not transfer:
            check_origin(api, target.branch, target.sha)
            transfer = api.dispatch(target.branch, {"mode": "symbols", "source_run": str(run_id)})
            wait(api, transfer, target, "symbols")
        ciphertext, exported = read_transfer(api, transfer, run, target)
        store.archive(item, proof, transfer, exported, ciphertext)
    receipt, _ = store.verify(run_id, item, proof)
    recheck(api, run, item, target, mode)
    print(f"VERIFIED {target.version} ({target.build})  {run_url(run_id)}  {target.sha}")
    print(f"ZIP {item['digest']} expires {item['expires_at']}  {run_url(run_id)}/artifacts/{item['id']}")
    print("IPA sha256", proof["ipa"]["sha256"], proof["ipa"]["bytes"], "bytes")
    print("SYMBOLS", store.path(run_id), "from", run_url(receipt["transfer_run"]))
    for name, image in proof["images"].items():
        print(name, image["uuid"], "DWARF sha256", proof["symbols"]["dwarf"][name]["sha256"])
    print("Packaging only. No publication authorization was written.")
    return receipt


def request(api, root, args):
    branch, sha, target = checkout(api, root, args.mode)
    mode = "package" if args.mode == "test-package" else args.mode
    if args.finish or args.verify:
        require(target is not None and not args.intel, "resume only a specific IPA-producing run")
        return finish(api, Store(), target, mode, args.finish or args.verify,
                      args.transfer, verify_only=bool(args.verify))
    require(args.transfer is None, "--transfer is only valid with --finish")
    no_duplicate(api, sha, target is not None)
    inputs = {"mode": mode, "intel": str(args.intel).lower()}
    if target is not None:
        store = Store()
        inputs["recipient"] = store.recipient()
    run_id = api.dispatch(branch, inputs)
    if target is not None:
        wait(api, run_id, target, mode)
        return finish(api, store, target, mode, run_id)


def add_arguments(parser):
    parser.add_argument("mode", choices=MODES)
    parser.add_argument("--intel", action="store_true")
    action = parser.add_mutually_exclusive_group()
    action.add_argument("--finish", type=positive, metavar="RUN", help="resume verification and symbol retrieval only")
    action.add_argument("--verify", type=positive, metavar="RUN", help="read-only recheck with local symbol archive")
    parser.add_argument("--transfer", type=positive, metavar="EXPORT_RUN", help="use an existing separate transfer")


def positive(text):
    if not re.fullmatch("[1-9][0-9]{0,18}", text):
        raise argparse.ArgumentTypeError("expected a positive run ID")
    return int(text)


def run_cli(main):
    try:
        main()
    except (OSError, ValueError, TypeError, KeyError, IndexError, BadZipFile, struct.error,
            subprocess.SubprocessError) as error:
        raise SystemExit(f"STOP: {error}. Check the indicated run/files before retrying.") from None
