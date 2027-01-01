"""Append each stable release here before regenerating the project."""
import re

# First entry from the delivered LayoLink38.ipa (see Updates.md).
RELEASES = (
    ("0.9.1", "38"),
    ("0.9.2", "39"),
    ("0.9.3", "40"),
    ("0.9.4", "41"),
    ("0.9.5", "42"),
    ("0.9.6", "43"),
    ("0.9.7", "44"),
    ("0.9.8", "45"),
    ("0.9.9", "46"),
    ("0.9.10", "47"),
    ("0.9.11", "48"),
    ("0.9.12", "49"),
    ("0.9.13", "50"),
    ("0.9.14", "51"),
    ("0.9.15", "52"),
    ("0.9.16", "53"),
)


def stable_key(version):
    if not isinstance(version, str) or not re.fullmatch(r"(?:0|[1-9][0-9]{0,7})(?:\.(?:0|[1-9][0-9]{0,7})){2}", version):
        raise ValueError("Use a numeric major.minor.patch without leading zeros")
    return tuple(map(int, version.split(".")))


def validate(history):
    if len(history) < 2 or history[0] != ("0.9.1", "38"):
        raise ValueError("Keep the delivered build 38 baseline and append releases")
    last_version, last_build = (-1, -1, -1), 0
    for version, build in history:
        numeric = stable_key(version)
        if numeric <= last_version:
            raise ValueError("SideStore stable updates require a higher marketing version")
        if (not isinstance(build, str) or not re.fullmatch(r"[1-9][0-9]{0,9}", build)
                or not last_build < int(build) <= 4294967295):
            raise ValueError("NAS releases require an increasing positive uint32 build")
        last_version, last_build = numeric, int(build)
    return history[-1]


VERSION, BUILD = validate(RELEASES)
