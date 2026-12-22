#!/usr/bin/env python3
"""Check the installed package set of the AX3200 Vanilla image."""
import sys
from pathlib import Path

required = set("""
luci luci-base luci-mod-network luci-mod-system luci-app-firewall
luci-app-package-manager luci-ssl luci-theme-bootstrap luci-theme-footstrap
luci-i18n-base-es luci-i18n-firewall-es luci-i18n-package-manager-es
luci-i18n-footstrap-es luci-i18n-https-dns-proxy-es
https-dns-proxy luci-app-https-dns-proxy nano htop iperf3 curl bind-dig
ethtool mtr-nojson ip-full kmod-tcp-bbr wpad-mbedtls
xqled luci-app-xqled luci-i18n-xqled-es luci-i18n-xqled-ru
""".split())
forbidden = set("""
bridger tcpdump-mini tcpdump zram-swap collectd ddns-scripts etherwake
miniupnpd-nftables nlbwmon sqm-scripts ttyd watchcat wifischedule xl2tpd
luci-app-ddns luci-app-fwupdate luci-app-nlbwmon luci-app-sqm
luci-app-statistics luci-app-ttyd luci-app-tuning luci-app-uhttpd
luci-app-upnp luci-app-watchcat luci-app-wifischedule luci-app-wol
""".split())

def main():
    manifest = Path(sys.argv[1])
    if not manifest.is_file():
        sys.exit(f"Missing manifest: {manifest}")
    packages = set()
    for line in manifest.read_text().splitlines():
        if not line.strip():
            continue
        name, separator, version = line.partition(" - ")
        if not separator or not name or not version:
            sys.exit(f"Unexpected manifest entry: {line!r}")
        packages.add(name)
    missing = required - packages
    extra = (forbidden & packages) | {
        name for name in packages
        if name.startswith("collectd-mod-")
        or (name.startswith("luci-i18n-") and name.endswith("-ru") and name not in required)
    }
    if missing or extra:
        print("Missing required packages:", ", ".join(sorted(missing)) or "none")
        print("Forbidden packages present:", ", ".join(sorted(extra)) or "none")
        sys.exit(1)
    print(f"Vanilla manifest validated: {len(packages)} installed packages.")

if __name__ == "__main__":
    main()
