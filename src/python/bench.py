import argparse
import json
import platform
import re
import sys
import time


PATTERN = r"\"TSLA.*?\""


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--case", required=True)
    parser.add_argument("--data", required=True)
    parser.add_argument("--expected", type=int, required=True)
    parser.add_argument("--iterations", type=int, required=True)
    parser.add_argument("--warmup", type=int, required=True)
    return parser.parse_args()


def match_lines(lines: list[str], regex: re.Pattern[str]) -> int:
    matches = 0
    for line in lines:
        if regex.search(line):
            matches += 1
    return matches


def main() -> int:
    args = parse_args()
    if args.case != "python-re":
        print(f"unsupported case: {args.case}", file=sys.stderr)
        return 2

    read_start = time.perf_counter()
    with open(args.data, "r", encoding="utf-8") as f:
        lines = f.read().splitlines()
    read_ms = (time.perf_counter() - read_start) * 1000

    regex = re.compile(PATTERN)
    for _ in range(args.warmup):
        matches = match_lines(lines, regex)
        if matches != args.expected:
            print(f"warmup match mismatch: {matches} != {args.expected}", file=sys.stderr)
            return 1

    iteration_ms = []
    last_matches = 0
    for _ in range(args.iterations):
        start = time.perf_counter()
        last_matches = match_lines(lines, regex)
        iteration_ms.append((time.perf_counter() - start) * 1000)
        if last_matches != args.expected:
            print(f"match mismatch: {last_matches} != {args.expected}", file=sys.stderr)
            return 1

    result = {
        "case": args.case,
        "engine": "Python re",
        "version": platform.python_version(),
        "lines": len(lines),
        "read_ms": read_ms,
        "iteration_ms": iteration_ms,
        "avg_ms": sum(iteration_ms) / len(iteration_ms),
        "matches": last_matches,
    }
    print(json.dumps(result, separators=(",", ":")))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
