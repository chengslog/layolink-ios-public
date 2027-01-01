"""Run the public workflow and verify package and symbol receipts on this machine."""
import argparse
from pathlib import Path
import sys

from package_dispatch import GitHub, add_arguments, positive, request, run_cli
from symbol_store import Store


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    if sys.argv[1:2] == ["recover"]:
        parser.add_argument("--run", type=positive, required=True)
        parser.add_argument("--out", type=Path, required=True)
        args = parser.parse_args(sys.argv[2:])
        receipt = Store().export(args.run, args.out.resolve())
        print("Recovered", args.out, receipt["proof"]["symbols"]["sha256"])
        return
    add_arguments(parser)
    request(GitHub(), Path(__file__).resolve().parents[1], parser.parse_args())


if __name__ == "__main__":
    run_cli(main)
