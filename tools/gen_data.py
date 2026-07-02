import argparse
import json
import random
from pathlib import Path


PATTERN = r"\"TSLA.*?\""
SYMBOLS = ["AAPL", "MSFT", "NVDA", "AMZN", "META", "GOOG", "AMD", "INTC"]
PAYLOAD_ALPHABET = "abcdefghijklmnopqrsuvwxyz0123456789"


def make_payload(rng: random.Random, length: int) -> str:
    return "".join(rng.choice(PAYLOAD_ALPHABET) for _ in range(length))


def make_line(rng: random.Random, index: int, hit: bool, payload_length: int) -> str:
    symbol = "TSLA" if hit else SYMBOLS[index % len(SYMBOLS)]
    event = {
        "symbol": symbol,
        "side": "buy" if index % 2 == 0 else "sell",
        "price": round(100 + (index % 10000) * 0.03125, 4),
        "volume": 100 + (index * 17) % 5000,
        "exchange": ["NASDAQ", "NYSE", "ARCA"][index % 3],
        "sequence": index,
        "payload": make_payload(rng, payload_length),
    }
    inner = json.dumps(event, separators=(",", ":"), ensure_ascii=True)
    return json.dumps(inner, separators=(",", ":"), ensure_ascii=True)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", default="data/test.data")
    parser.add_argument("--manifest", default="data/manifest.json")
    parser.add_argument("--size-mb", type=int, default=1024)
    parser.add_argument("--seed", type=int, default=20260702)
    parser.add_argument("--hit-ratio", type=float, default=0.05)
    parser.add_argument("--payload-length", type=int, default=96)
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    if args.size_mb <= 0:
        raise ValueError("--size-mb must be positive")
    if not 0 < args.hit_ratio < 1:
        raise ValueError("--hit-ratio must be between 0 and 1")

    output = Path(args.output)
    manifest_path = Path(args.manifest)
    output.parent.mkdir(parents=True, exist_ok=True)
    manifest_path.parent.mkdir(parents=True, exist_ok=True)

    rng = random.Random(args.seed)
    target_bytes = args.size_mb * 1024 * 1024
    hit_period = max(1, round(1.0 / args.hit_ratio))

    total_bytes = 0
    lines = 0
    expected_matches = 0

    with output.open("w", encoding="utf-8", newline="\n") as f:
        while total_bytes < target_bytes:
            hit = lines % hit_period == 0
            line = make_line(rng, lines, hit, args.payload_length)
            f.write(line)
            f.write("\n")
            total_bytes += len(line.encode("utf-8")) + 1
            lines += 1
            if hit:
                expected_matches += 1

    manifest = {
        "dataset": str(output),
        "bytes": total_bytes,
        "lines": lines,
        "expected_matches": expected_matches,
        "seed": args.seed,
        "size_mb_requested": args.size_mb,
        "hit_ratio_requested": args.hit_ratio,
        "hit_period": hit_period,
        "payload_length": args.payload_length,
        "pattern": PATTERN,
        "format": "one JSON string literal per line; inner value is compact JSON object text",
    }
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(manifest, separators=(",", ":")))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
