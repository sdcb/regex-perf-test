# Regex Performance Test

This repository builds a reproducible regex benchmark for a public synthetic
JSON-string-line dataset.

## Quick Smoke Test

```powershell
.\run.ps1 -SizeMB 10 -Iterations 1 -Warmup 0 -Regenerate
```

## Default Run

```powershell
.\run.ps1
```

The default run generates about 1 GB of data in `data/test.data`, runs all
benchmark cases, and writes:

- `results/raw.jsonl`
- `results/results.csv`
- `results/report.md`

## Cases

- MSVC `std::regex`
- MinGW GCC/libstdc++ `std::regex`
- PCRE2
- PCRE2 JIT
- Python `re`
- Go `regexp`
- .NET 10 `Regex`
- .NET 10 `RegexOptions.Compiled`
- .NET 10 `[GeneratedRegex]`
- .NET 10 `RegexOptions.NonBacktracking`
