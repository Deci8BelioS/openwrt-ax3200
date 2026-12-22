#!/usr/bin/env python3
"""Compare kernel configurations using the allowlist in UPGRADING.md 2.7."""
import argparse
from pathlib import Path
import re

ALLOWED_EXACT = {
    "CONFIG_GCC_VERSION", "CONFIG_CC_VERSION_TEXT", "CONFIG_LD_ORPHAN_WARN_LEVEL",
    "CONFIG_WERROR", "CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL",
    "CONFIG_CPU_FREQ_DEFAULT_GOV_ONDEMAND",
}
ALLOWED_PREFIXES = ("CONFIG_CC_HAS_", "CONFIG_ZRAM_BACKEND_", "CONFIG_ZRAM_DEF_COMP")
RUST_PROBES = {
    "CONFIG_RUSTC_VERSION", "CONFIG_RUSTC_LLVM_VERSION",
    "CONFIG_RUSTC_HAS_SUSPICIOUS_RUNTIME_SYMBOL_DEFINITIONS",
    "CONFIG_RUSTC_HAS_UNNECESSARY_TRANSMUTES",
}

def load(path):
    result = {}
    for line in path.read_text().splitlines():
        m = re.fullmatch(r"# (CONFIG_\w+) is not set", line)
        if m:
            result[m[1]] = "n"
        elif line.startswith("CONFIG_"):
            key, _, value = line.partition("=")
            result[key] = value
    if len(result) < 1000:
        raise ValueError(f"Invalid or incomplete kernel config: {path}")
    return result

def compare(official, ours):
    rust_disabled = all(config.get("CONFIG_RUST", "n") == "n"
                        for config in (official, ours))
    rows = []
    for key in sorted(official.keys() | ours.keys()):
        old, new = official.get(key, "n"), ours.get(key, "n")
        if old != new:
            allowed = (key in ALLOWED_EXACT or key.startswith(ALLOWED_PREFIXES)
                       or (rust_disabled and key in RUST_PROBES))
            rows.append((key, old, new, allowed))
    return rows

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("official", type=Path)
    parser.add_argument("vanilla", type=Path)
    parser.add_argument("report", type=Path)
    args = parser.parse_args()
    official, ours = load(args.official), load(args.vanilla)
    rows = compare(official, ours)
    unexpected = [r for r in rows if not r[3]]
    report = [f"Kernel config differences: {len(rows)}; unexpected: {len(unexpected)}"]
    for key, old, new, allowed in rows:
        report.append(f"{'allowed' if allowed else 'UNEXPECTED'} {key}: official={old} vanilla={new}")
    if ours.get("CONFIG_KALLSYMS", "n") != "n":
        report.append("UNEXPECTED: KALLSYMS must remain disabled")
        unexpected.append(("CONFIG_KALLSYMS",))
    report.append("Configuration parity alone does not establish binary ABI compatibility.")
    text = "\n".join(report) + "\n"
    args.report.write_text(text)
    print(text, end="")
    return int(bool(unexpected))

if __name__ == "__main__":
    raise SystemExit(main())
