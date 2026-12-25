"""Prepare native SIWC signing settings and AASA locally. No registration or publishing."""
import argparse
import json
from pathlib import Path
import re
from urllib.parse import urlsplit


def prepare(client, team, callback):
    url = urlsplit(callback)
    host = url.hostname or ""
    if (not re.fullmatch(r"[a-zA-Z0-9_-]+", client) or client == "dynamic_agent_client"
            or client.startswith(("sk-", "eyJ")) or not re.fullmatch(r"[A-Z0-9]{10}", team)):
        raise ValueError("Use an approved public client ID and an Apple Team ID, never a secret or desktop client")
    if (not re.fullmatch(r"(?:[a-z0-9-]+\.)+[a-z]{2,}",host)
            or not re.fullmatch(r"/[A-Za-z0-9/_-]+",url.path)
            or "//" in url.path or callback != "https://" + host + url.path):
        raise ValueError("Provide the exact registered HTTPS host and path")
    app = team + ".com.chengslog.chaoxi"
    config = (f"SIWC_HOST = {host}\nSIWC_PUBLIC_CLIENT_ID = {client}\n"
              f"SIWC_CALLBACK_URL = https:/$()/$(SIWC_HOST){url.path}\n"
              "CODE_SIGN_ENTITLEMENTS = SIWC.entitlements\n")
    aasa = {"applinks":{"details":[{"appIDs":[app],"components":[{"/":url.path}]}]},
            "webcredentials":{"apps":[app]}}
    return config,aasa


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("public_client")
    parser.add_argument("team")
    parser.add_argument("callback")
    args = parser.parse_args()
    settings,association = prepare(args.public_client,args.team,args.callback)
    out = Path(__file__).resolve().parents[1] / "Build" / "SIWC"
    out.mkdir(parents=True,exist_ok=True)
    (out/"Native.xcconfig").write_text(settings,encoding="utf8")
    (out/"apple-app-site-association").write_text(json.dumps(association,indent=2),encoding="utf8")
    print("Local files only:",out)
