"""Pick an available iPhone and iOS runtime for an isolated simctl test device."""
import json
import re
import sys


def choose(inventory):
    def version(runtime):
        return tuple(int(c) for c in re.findall(r"\d+", runtime.get("version", "0")))

    def iPhone(info):
        kind = info.get("identifier", "")
        return kind.startswith("com.apple.CoreSimulator.SimDeviceType.iPhone-")

    def rank(identifier):
        name = identifier.rsplit(".", 1)[-1]
        numbers = re.findall(r"iPhone-(\d+)", name)
        return (int(numbers[0]) if numbers else 0, name.endswith("-Pro"), not name.endswith("-Max"), name)

    runtime_list = sorted(inventory.get("runtimes", []), key=version, reverse=True)
    known = {d["identifier"] for d in inventory.get("devicetypes", []) if iPhone(d)}
    for runtime in runtime_list:
        rid = runtime.get("identifier", "")
        if not (runtime.get("isAvailable", False) and version(runtime) >= (17,)
                and rid.startswith("com.apple.CoreSimulator.SimRuntime.iOS-")):
            continue
        candidates = {item.get("deviceTypeIdentifier", "") for item in inventory.get("devices", {}).get(rid, [])
                      if item.get("isAvailable", False)}
        candidates.update(d["identifier"] for d in runtime.get("supportedDeviceTypes", []) if iPhone(d))
        candidates = {d for d in candidates if iPhone({"identifier": d}) and (not known or d in known)}
        if candidates:
            return max(candidates, key=rank), rid
    raise ValueError("Install an iOS 17 or later iPhone Simulator runtime in Xcode Settings > Components.")


if __name__ == "__main__":
    try:
        print(*choose(json.load(sys.stdin)))
    except ValueError as error:
        raise SystemExit(str(error)) from error
