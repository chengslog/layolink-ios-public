"""Operator-only storage. GitHub receives the public certificate, never the private key."""
from __future__ import annotations

import base64
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

from device_proof import (HEX, IMAGES, digest, inspect_symbols, openssl, read_recipient,
                          recipient_digest, require, strict_json)


def private_folder(root):
    require(not os.getenv("GITHUB_ACTIONS"), "symbol keys must stay on the operator machine")
    require(root.resolve() == root.absolute() and not root.is_symlink(), "unsafe symbol storage path")
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    if os.name == "nt":
        # Avoid MSYS whoami and localized account names. Only the current SID inherits access.
        system = Path(os.environ["SystemRoot"]) / "System32"
        who = subprocess.check_output([system / "whoami.exe", "/user", "/fo", "csv", "/nh"])
        sid, = re.findall(rb"S-1-[0-9-]+", who)
        subprocess.run([system / "icacls.exe", root, "/inheritance:r", "/grant:r",
                        "*" + sid.decode() + ":(OI)(CI)F"], check=True, stdout=subprocess.DEVNULL)
    else:
        require(root.stat().st_uid == os.getuid() and not root.stat().st_mode & 0o077,
                "expected private symbol storage (mode 0700)")


def verify_ciphertext(ciphertext, proof, directory):
    require(digest(ciphertext) == proof["ciphertext"], "encrypted archive differs from original package job")
    cert = directory / "recipient.crt"
    key = directory / "recipient.key"
    require(recipient_digest(cert.read_bytes()) == proof["recipient"], "wrong operator certificate for this run")
    plain = openssl("cms", "-decrypt", "-binary", "-inform", "DER", "-recip", cert, "-inkey", key, data=ciphertext)
    require(inspect_symbols(plain, proof["images"]) == proof["symbols"],
            "original symbol ZIP, UUID or individual DWARF digest mismatch")
    return plain


def location():
    parent = Path(os.environ["LOCALAPPDATA"]) if os.name == "nt" else Path.home() / ".local/share"
    return parent / "LayoLink/iOSDelivery"


class Store:
    def __init__(self, root=None):
        self.root = root or location()
        private_folder(self.root)
        self.keys = self.root / "keys"

    def recipient(self):
        key = self.keys / "recipient.key"
        cert = self.keys / "recipient.crt"
        if not self.keys.exists():
            self.keys.mkdir(mode=0o700)
            openssl("req", "-newkey", "rsa:3072", "-x509", "-noenc", "-sha256", "-days", "3650",
                    "-subj", "/CN=iOS Symbol Archive", "-keyout", key, "-out", cert)
        require(key.is_file() and cert.is_file() and not key.is_symlink() and not cert.is_symlink(),
                "incomplete local symbol keys, restore the original key pair instead of overwriting it")
        require(openssl("pkey", "-in", key, "-pubout") == openssl("x509", "-in", cert, "-pubkey", "-noout"),
                "local recipient key/certificate mismatch")
        der = openssl("x509", "-in", cert, "-outform", "DER")
        value = base64.b64encode(der).decode("ascii")
        require(recipient_digest(read_recipient(value)) == recipient_digest(cert.read_bytes()),
                "invalid public certificate round trip")
        return value

    def path(self, run_id):
        require(type(run_id) is int and run_id > 0, "invalid local symbol archive ID")
        return self.root / str(run_id)

    def archive(self, item, proof, export_id, exported, ciphertext):
        # The transient cache and one-day transport artifact are never the durable copy.
        verify_ciphertext(ciphertext, proof, self.keys)
        receipt = dict(artifact_id=item["id"], zip_digest=item["digest"], expires_at=item["expires_at"],
                       transfer_run=export_id, transfer_artifact=exported["id"],
                       transfer_zip_digest=exported["digest"], proof=proof)
        dest = self.path(proof["run"])
        require(not dest.exists(), "local receipt already exists, verify it instead of replacing it")
        with tempfile.TemporaryDirectory(dir=self.root) as tmp:
            source = Path(tmp) / "verified"
            source.mkdir(mode=0o700)
            (source / "symbols.cms").write_bytes(ciphertext)
            (source / "receipt.json").write_text(json.dumps(receipt, sort_keys=True, indent=2) + "\n", "utf8")
            source.rename(dest)
        self.verify(proof["run"], item, proof)
        return dest

    def verify(self, run_id, item=None, proof=None):
        dest = self.path(run_id)
        receipt = strict_json((dest / "receipt.json").read_bytes())
        record = receipt["proof"]
        require(record["run"] == run_id and record["attempt"] == 1 and receipt["transfer_run"] != run_id,
                "incorrect symbol receipt binding")
        require(record["ipa"]["image"] == record["images"]["ChaoXi"]
                and all(re.fullmatch(HEX, record["images"][k]["sha256"]) for k in IMAGES),
                "invalid image evidence")
        if item is not None:
            require(record == proof and receipt["artifact_id"] == item["id"] and receipt["zip_digest"] == item["digest"],
                    "local archive belongs to another build, artifact or ZIP")
        raw = verify_ciphertext((dest / "symbols.cms").read_bytes(), record, self.keys)
        return receipt, raw

    def export(self, run_id, target):
        receipt, data = self.verify(run_id)
        require(not target.exists(), "choose a new directory for symbol recovery")
        private_folder(target)
        with (target / "device-symbols.zip").open("xb") as out:
            out.write(data)
        with (target / "receipt.json").open("x", encoding="utf8") as out:
            json.dump(receipt, out, indent=2, sort_keys=True)
        require(digest((target / "device-symbols.zip").read_bytes()) == receipt["proof"]["symbols"]["sha256"],
                "recovered symbol archive readback failed")
        return receipt
