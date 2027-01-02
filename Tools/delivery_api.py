"""Strict GitHub reads and explicit dispatches for the public iPhone build."""
from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
import json
import os
import re
import subprocess
import time
from urllib.parse import quote

from device_proof import (HEX, IPA, IPA_MAX, MIB, OWNER, OWNER_ID, PROOF, REPO, REPO_ID, SHA,
                          SYMBOL_MAX, TEST_BRANCH, WORKFLOW, WORKFLOW_ID, digest, inspect_ipa,
                          release_branch, require, strict_json, unpack_single)


def utcnow():
    return datetime.now(timezone.utc)


def timestamp(value):
    require(isinstance(value, str) and re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z", value),
            "expected UTC timestamp with Z")
    return datetime.fromisoformat(value[:-1] + "+00:00")


def number(value, what):
    require(type(value) is int and 0 < value < 2**63, f"invalid numeric {what}")
    return value


def trusted(actor):
    return (actor["id"], actor["login"], actor["type"]) == (OWNER_ID, OWNER, "User")


def public(repo):
    return (repo["id"] == REPO_ID and repo["full_name"] == REPO
            and repo["fork"] is False and repo["private"] is False)


@dataclass(frozen=True)
class Target:
    sha: str
    branch: str
    version: str
    build: str

    def __post_init__(self):
        require(re.fullmatch(SHA, self.sha), "expected full lowercase public head SHA")
        require(self.branch == release_branch(self.version, self.build) or self.test,
                "branch does not match requested version/build")

    @property
    def test(self):
        return bool(re.fullmatch(TEST_BRANCH, self.branch))


class GitHub:
    """Authenticated gh handles the token. Never echo request data, stderr, or redirect URLs."""
    prefix = f"repos/{REPO}/"

    def _call(self, endpoint, *, method="GET", body=None, pages=False):
        command = ["gh", "api", "--hostname", "github.com", "--allow-escape-sequences",
                   "-H", "X-GitHub-Api-Version: 2026-03-10", "-X", method, endpoint]
        if pages:
            command += ["--paginate", "--slurp"]
        if body is not None:
            command += ["--input", "-"]
        env = {k: v for k, v in os.environ.items() if k != "GH_DEBUG"}
        response = subprocess.run(command, input=json.dumps(body).encode() if body is not None else None,
                                  capture_output=True, env=env, timeout=180)
        if response.returncode:
            code = re.search(rb"HTTP [0-9]{3}", response.stderr)
            detail = code[0].decode() if code else f"gh exit {response.returncode}"
            raise ValueError(f"{method} {endpoint}: {detail}, stop and inspect GitHub before retrying")
        return response.stdout

    def get(self, path):
        return strict_json(self._call((self.prefix + path).rstrip("/")))

    def pages(self, path):
        result = strict_json(self._call(self.prefix + path, pages=True))
        require(type(result) is list and result, f"missing pages: {path}")
        return result

    def raw(self, path):
        return self._call(self.prefix + path)

    def operator(self):
        return strict_json(self._call("user"))

    def dispatch(self, branch, inputs):
        require(not os.getenv("GITHUB_ACTIONS"), "dispatch and wait only on the operator's machine")
        result = strict_json(self._call(self.prefix + f"actions/workflows/{WORKFLOW_ID}/dispatches",
                                        method="POST", body={"ref": branch, "inputs": inputs}))
        run_id = number(result["workflow_run_id"], "dispatch run ID")
        require(result["html_url"] == run_url(run_id), "unexpected dispatch URL, do not redispatch")
        print("DISPATCH", run_url(run_id), flush=True)
        return run_id


def run_url(run_id):
    return f"https://github.com/{REPO}/actions/runs/{run_id}"


def check_origin(api, branch, sha):
    require(trusted(api.operator()), "use the trusted GitHub operator account")
    require(public(api.get("")), "expected the original public repository")
    workflow = api.get(f"actions/workflows/{WORKFLOW_ID}")
    require(workflow["id"] == WORKFLOW_ID and workflow["path"] == WORKFLOW and workflow["state"] == "active",
            "untrusted or disabled workflow")
    ref = api.get("git/ref/heads/" + quote(branch, safe="/"))
    require(ref["ref"] == "refs/heads/" + branch and ref["object"]["type"] == "commit"
            and ref["object"]["sha"] == sha, "remote branch no longer points at the expected public commit")


def check_run(run, run_id, target, mode, now, since=None):
    number(run_id, "expected run ID")
    require(number(run["id"], "actual run ID") == run_id and run["workflow_id"] == WORKFLOW_ID and run["path"] == WORKFLOW,
            "run ID or trusted workflow ID/path mismatch")
    require(run["status"] == "completed" and run["conclusion"] == "success",
            f"run {run_id} has not completed successfully")
    require(run["event"] == "workflow_dispatch" and type(run["run_attempt"]) is int and run["run_attempt"] == 1,
            "expected the first manual dispatch attempt")
    require(public(run["repository"]) and public(run["head_repository"]) and run["pull_requests"] == [],
            "unexpected repository, fork or pull request")
    require(trusted(run["actor"]) and trusted(run["triggering_actor"]), "untrusted dispatch or triggering actor")
    require(run["head_sha"] == run["head_commit"]["id"] == target.sha and run["head_branch"] == target.branch,
            "public head commit or branch mismatch")
    require(mode in ("package", "full", "symbols") and run["display_title"] == f"iOS {mode} · {target.branch}",
            "unexpected run mode or title")
    created, updated = timestamp(run["created_at"]), timestamp(run["updated_at"])
    require(now - timedelta(hours=24) < created <= updated <= now, "run outside 24h window or timestamps out of order")
    if since is not None:
        require(datetime(1970, 1, 1, tzinfo=timezone.utc) < timestamp(since) < created,
                "run must be created after the source was enabled")


def check_inventory(page, run, name, limit, now):
    count, items = page.get("total_count"), page.get("artifacts")
    length = len(items) if isinstance(items, list) else "missing"
    require(type(count) is int and count == 1 and length == 1,
            f"run {run['id']}: expected exactly one artifact across the whole run, "
            f"total_count={count!r}, array length={length} (include symbols, reports and attachments)")
    item = items[0]
    number(item["id"], "artifact ID")
    require(item["name"] == name, f"unexpected artifact name, expected {name}")
    source = item["workflow_run"]
    require(number(source["id"], "artifact run ID") == run["id"] and source["head_sha"] == run["head_sha"]
            and source["head_branch"] == run["head_branch"]
            and source["repository_id"] == source["head_repository_id"] == REPO_ID,
            "artifact belongs to another run, head, branch or repository")
    require(item["expired"] is False and timestamp(item["expires_at"]) > now,
            "artifact expired or expiry missing")
    require(timestamp(run["created_at"]) <= timestamp(item["created_at"]) <= timestamp(run["updated_at"]),
            "artifact creation outside the source run")
    require(number(item["size_in_bytes"], "artifact size") <= limit + MIB, "artifact ZIP exceeds size limit")
    require(re.fullmatch("sha256:" + HEX, item["digest"]), "invalid GitHub artifact ZIP digest")
    return item


def inventory(api, run, name="LayoLink-unsigned", limit=IPA_MAX, now=None):
    # Never add a name filter. A symbol bundle with a different name also prevents publication.
    pages = api.pages(f"actions/runs/{run['id']}/artifacts?per_page=100")
    require(len(pages) == 1, "multiple artifact pages in a single-artifact run")
    return check_inventory(pages[0], run, name, limit, now or utcnow())


def download(api, item, member, limit):
    data = api.raw(f"actions/artifacts/{item['id']}/zip")
    require(len(data) == item["size_in_bytes"], "truncated or wrong GitHub artifact ZIP size")
    require("sha256:" + digest(data) == item["digest"], "downloaded artifact ZIP digest mismatch")
    return unpack_single(data, member, limit)


def wait(api, run_id, target, mode):
    require(not os.getenv("GITHUB_ACTIONS"), "do not wait on an Actions runner")
    deadline = time.monotonic() + {"full": 180, "package": 50, "symbols": 20}[mode] * 60
    while time.monotonic() < deadline:
        run = api.get(f"actions/runs/{run_id}")
        require(run["id"] == run_id and run["head_sha"] == target.sha and run["head_branch"] == target.branch
                and run["run_attempt"] == 1, "wrong dispatch, branch moved or run was restarted")
        if run["status"] == "completed":
            check_run(run, run_id, target, mode, utcnow())
            return
        time.sleep(12)
    raise TimeoutError(f"{run_url(run_id)} still pending, inspect this run before any new dispatch")


def proof_from_log(api, run, target):
    page = api.get(f"actions/runs/{run['id']}/jobs?filter=latest&per_page=100")
    jobs = page["jobs"]
    require(len(jobs) == page["total_count"], "incomplete job list")
    active = [j for j in jobs if j["conclusion"] != "skipped"]
    require(len(active) == 1 and active[0]["name"] == "verify" and active[0]["conclusion"] == "success",
            "unexpected active job on package run")
    job = active[0]
    require(job["run_id"] == run["id"] and job["head_sha"] == target.sha and job["run_attempt"] == 1,
            "build job not bound to this attempt")
    done = [s["name"] for s in job["steps"] if s["conclusion"] == "success"]
    for step in ("Check the reviewed delivery files before building", "Seal symbols from this Release build",
                 "Reject partial cache matches", "Save only the validated unsigned device package"):
        require(done.count(step) == 1, f"missing successful delivery step: {step}")
    log = api.raw(f"actions/jobs/{number(job['id'], 'job ID')}/logs")
    proofs = re.findall(rb"(?m)^[0-9T:.-]+Z " + PROOF.encode() + rb"(\{[^\r\n]+\})\r?$", log)
    require(len(proofs) == 1, "build proof must appear once in the completed verify job")
    proof = strict_json(proofs[0])
    require((proof["run"], proof["attempt"], proof["sha"], proof["branch"], proof["version"], proof["build"])
            == (run["id"], 1, target.sha, target.branch, target.version, target.build),
            "build proof is for a different release or run")
    require(re.fullmatch(HEX, proof["ciphertext"]) and re.fullmatch(HEX, proof["recipient"]),
            "missing encrypted archive or recipient digest")
    return proof


def verify_package(api, run_id, target, mode="package", since=None):
    require(mode in ("package", "full"), "expected an IPA-producing run")
    run = api.get(f"actions/runs/{number(run_id, 'run ID')}")
    check_run(run, run_id, target, mode, utcnow(), since)
    item = inventory(api, run)
    data = download(api, item, IPA, IPA_MAX)
    ipa = inspect_ipa(data, target.version, target.build)
    proof = proof_from_log(api, run, target)
    require(proof["ipa"] == ipa and proof["images"]["ChaoXi"] == ipa["image"],
            "actual IPA does not match the Release binary, UUID and digest from this run")
    return run, item, proof


def recheck(api, run, item, target, mode="package", since=None):
    fresh = api.get(f"actions/runs/{run['id']}")
    check_run(fresh, run["id"], target, mode, utcnow(), since)
    current = inventory(api, fresh)
    require(fresh["updated_at"] == run["updated_at"] and fresh["created_at"] == run["created_at"]
            and all(current[k] == item[k] for k in ("id", "size_in_bytes", "digest", "created_at", "expires_at")),
            "run or artifact changed during verification, stop")


def read_transfer(api, export_id, source_run, target):
    require(export_id != source_run["id"], "symbols must use a separate transfer run")
    run = api.get(f"actions/runs/{number(export_id, 'symbol transfer run ID')}")
    check_run(run, export_id, target, "symbols", utcnow())
    require(timestamp(run["created_at"]) >= timestamp(source_run["updated_at"]),
            "symbol transfer predates the original package")
    item = inventory(api, run, f"sealed-symbols-{source_run['id']}", SYMBOL_MAX)
    return download(api, item, "symbols.cms", SYMBOL_MAX), item
