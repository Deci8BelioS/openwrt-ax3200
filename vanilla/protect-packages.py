#!/usr/bin/env python3
"""Pin selected installed Vanilla packages without changing their versions."""
import argparse
import os
from pathlib import Path
import re
import sys
import tempfile

EXACT = {
    "base-files", "kernel", "libc", "libpthread", "librt", "libgcc1",
    "libatomic1", "ca-bundle", "ca-certificates", "dnsmasq", "dnsmasq-full",
    "netifd", "ppp", "hostapd-common", "wifi-scripts", "https-dns-proxy",
    "jshn", "uclient-fetch", "uhttpd",
}
PREFIXES = ("kmod-", "ppp-mod-", "wpad-", "uhttpd-mod-")
ABI_PREFIXES = ("libubox", "libblobmsg-json", "libjson-script", "libuclient")

def protected(name):
    return (name in EXACT or name.startswith(PREFIXES)
            or any(re.fullmatch(re.escape(p) + r"[0-9]+", name)
                   for p in ABI_PREFIXES))

def parse_manifest(text):
    packages = {}
    for line in text.splitlines():
        if not line.strip():
            continue
        parts = line.split()
        if len(parts) == 3 and parts[1] == "-":
            name, _, version = parts
        elif len(parts) == 2:
            name, version = parts
        else:
            raise ValueError(f"Unexpected manifest entry: {line!r}")
        if (not re.fullmatch(r"[a-zA-Z0-9_.+-]+", name)
                or not re.fullmatch(r"[0-9a-zA-Z.+_~-]+", version)
                or name in packages):
            raise ValueError(f"Invalid or duplicate package: {line!r}")
        packages[name] = version
    if not packages:
        raise ValueError("Empty package manifest")
    return packages

def pins_for(packages):
    return {name: version for name, version in sorted(packages.items())
            if protected(name)}

def update_world(text, pins):
    result = []
    for line in text.splitlines():
        line = line.strip()
        if not line:
            continue
        name = re.split(r"[@<>=~]", line.lstrip("!"), maxsplit=1)[0]
        if name in pins:
            if line.startswith("!"):
                raise ValueError(f"Conflicting world constraint: {line}")
            continue
        result.append(line)
    result.extend(f"{name}={version}" for name, version in pins.items())
    return "\n".join(sorted(set(result))) + "\n"

def atomic_write(path, data, reference):
    stat = reference.stat()
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temp = tempfile.mkstemp(dir=path.parent, prefix=".vanilla-")
    try:
        with os.fdopen(fd, "w") as f:
            f.write(data)
        os.chmod(temp, 0o644)
        os.utime(temp, ns=(stat.st_atime_ns, stat.st_mtime_ns))
        os.replace(temp, path)
    finally:
        if os.path.exists(temp):
            os.unlink(temp)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path)
    parser.add_argument("--manifest", type=Path)
    parser.add_argument("--report", type=Path)
    args = parser.parse_args()
    packages = parse_manifest(args.manifest.read_text() if args.manifest else sys.stdin.read())
    pins = pins_for(packages)
    if not pins:
        raise ValueError("No protected packages found")
    lines = "".join(f"{n}={v}\n" for n, v in pins.items())
    if args.root:
        world = args.root / "etc/apk/world"
        if not world.is_file():
            raise ValueError(f"Missing APK world: {world}")
        atomic_write(world, update_world(world.read_text(), pins), world)
        atomic_write(args.root / "usr/share/ax3200/protected-packages", lines, world)
    if args.report:
        args.report.write_text(lines)
    print(f"Vanilla: {len(pins)} installed packages protected by exact version constraints.")

if __name__ == "__main__":
    main()
