# Migration validation status

The 25.12.7 / Linux 6.12.122 branch has passed build validation and initial owner-run hardware checks on r15, R20 and R21. R20 (2026-12-28) adds a successful boot and basic network-connectivity smoke test with the latest MediaTek Ethernet and MT76 backports. The branch remains a release candidate, not a certified stable release: VLAN functional tests, PPE accounting, sustained load, upgrade preservation and long-term stability remain pending. R21 (2026-12-30) builds and boots with the changes of that day. See the R20 and R21 validation sections below. Historical 25.12.6 results are retained separately. Matching vermagic does not prove ABI compatibility.

# Vanilla branch

The `vanilla-25.12.7` branch retains Dreyk007's kernel, drivers, WED, PPE, packet steering, BBR and build toolchain. The selected LuCI packages are built from the pinned official feed with a backport of LuCI #8804 to correct package dependency estimates. Footstrap is part of that feed and depends on luci-base. Spanish and Footstrap are defaults for fresh configurations. CLI utilities remain selected in ax3200.config; bridger, tcpdump-mini, zram-swap and the inherited custom LuCI apps are excluded. The standalone cpufreq configuration and init script are copied from luci-app-tuning so its schedutil rate-limit adjustment is retained without that UI. The https-dns-proxy patches apply in order; provider selection uses package defaults, not added backup providers. The custom settings migration for DNS backups remains. The pinned LuCI feed exposes Exclude DFS channels for 5 GHz with automatic channel selection, and the Wi-Fi scripts retain the 160 MHz fallback. ZRAM-specific runtime settings are removed.

Use a fresh checkout for the first build after deleting feed patches: build.sh restores only files touched by patches still present, so an old patched feed checkout may otherwise retain stale changes. The stock package repository URLs target 25.12.7; the packages, routing and telephony feeds follow the new Dreyk007 base. This does not establish ABI compatibility with every official package; matching vermagic alone is not proof. Verify the manifest, APK repositories, LuCI package upgrade transactions and device behavior before flashing or publishing a stable release. Do not perform blanket APK upgrades.

The upstream README, UPGRADING and research documents describe the original build and may differ from this branch; this file records the branch-specific changes.

## Build and verification

The migration branch `vanilla-25.12.7` is based on Dreyk007's OpenWrt 25.12.7 tree with Linux 6.12.122 and retains the official LuCI revision `5387366`. The packages feed is pinned to `68f46d5`, which already includes htop 3.5.3, iperf3 3.22, nano 9.4, curl 8.23.0, BIND 9.20.31 and c-ares 1.34.9; their old update patches are not carried forward. The ucode Makefile specifies `2026.07.09~b885dd0f-r5`; the installed r15 interpreter and core modules were confirmed at this version. The official Footstrap feed includes Spanish translations; the seed selects them explicitly. The rootfs preparation copies the overlay before enabling rc.common services, so cpufreq and luci-themes should be enabled automatically; the CPU governor and its rate limit were confirmed on the second build after reboot.

The manual Build AX3200 Vanilla firmware workflow uses the vanilla-25.12.7 branch, separate release tags, and uploads artifacts by default. Publication is opt-in and pre-release only. The local build script rejects unrecognized changes to the LuCI feed and checks the installed manifest for required and excluded packages. The workflow compares package names and versions with the official manifest when available. It does not prove runtime or binary compatibility. Do not update the patched https-dns-proxy backend, kernel or core networking libraries blindly; use a coherent firmware rebuild. On a test router, run apk update, inspect apk list --upgradeable, and simulate targeted LuCI upgrades before applying them. Use official signed repositories only.

The uHTTPd backports fix self-signed certificate IDs and use P-384 for newly generated ECC certificates. The Wi-Fi script backports honor a configured 0 dBm transmit power and restore noscan for fixed-frequency station, ad-hoc and mesh links.

Dropbear tracks the official 25.12 update to 2026.95, including the root authentication fixes. The https-dns-proxy reload backport removes stale proxy entries from the selected dnsmasq instances and preserves entries recorded in the user backup.

Mbed TLS is updated to 3.6.8. The sysupgrade backport keeps edited APK configuration files in backups made with the overlay option. Hostapd retains the fork's Wi-Fi changes and backports the upstream ucode and ubus fixes from 25.12. The migrated r15 image uses hostapd/wpad release r12.

## Build performance

The workflow caches host tools, the cross-toolchain and the prepared MT7622
kernel tree separately. All three keys include the runner fingerprint.
Toolchain inputs also include the host tools key, and kernel inputs include
the toolchain key. The kernel key also includes the target sources, tracked
package definitions and non-LuCI feed inputs.

Moving the LuCI feed pin or changing a patch under `feeds-patches/luci/`
keeps those three keys unchanged. OpenWrt still runs its dependency checks
and assembles and validates the firmware. Package builds continue to use
`ccache` without a separate package build tree cache. The build summary
reports an exact hit for each cache and the phase timings.

The first run with the split keys populates `vanilla-tools-v1-`,
`vanilla-toolchain-v1-` and `vanilla-kernel-v2-`. Entries under
`vanilla-build-v2-` and `vanilla-kernel-v1-` are obsolete for this workflow.
The downloads, compiler cache and official SDK cache use their existing keys.

## Wi-Fi and retained configuration

The AX3200/AX6S image uses the December 2024 MT7915 ROM patch, WM and WA
blobs from the [SmartRG Wi-Fi feed](https://github.com/cmonroe/feed-wifi-master/commit/22d14d33cd1539c2e263b7313b1fd4a8b689d142).
The build verifies a separate SHA-256 for each blob and installs them through
`kmod-mt7915-firmware`. The update applies to the 5 GHz MT7915 radio.
The original factory calibration remains in use.

Fresh installs and factory resets only: the original 2.4 GHz HT20/channel 1 and 5 GHz HE80/channel 36 presets, Spain (ES), WPA2 and mixed WPA2/WPA3 are retained. The first boot generates a shared 24-character hexadecimal password (96 random bits from the initialized kernel RNG). No password is embedded in the image. Connect via Ethernet and retrieve it from LuCI or `uci get wireless.default_radio0.key`. Change it as desired. If generation fails, the AP is not enabled. Radios not detected at first boot may need manual setup.

Preinit checks for the sysupgrade configuration archive and existing wireless/ax3200 configuration before restore and wifi generation. Only a fresh-config marker permits 77_wireless and the custom UCI defaults to run. A sysupgrade preserving settings, including from official OpenWrt, skips these defaults; even intentionally open/disabled APs are retained. Existing configurations retain their firewall, DNS, channels and other UCI settings. The existing theme registration service may register available themes and fall back only when the selected theme is missing. New standalone services may use their shipped defaults if no prior config exists. The retained, customized Wi-Fi configuration was observed on the second build; clean-install password generation and deliberately open/disabled AP migration still need separate device tests. Do not flash without a backup and explicit approval.

The Wi-Fi flowtable hotplug script ignores the temporary `tmp.*` interfaces
that a Wi-Fi scan creates, and interfaces that are gone before the check.
Each scan used to cause a needless firewall reload about 33 seconds later.
The change was tested on the AX3200 on 2026-12-30: a scan in LuCI no longer
reloads the firewall, and after `wifi down` and `wifi up` both `wl0-ap0` and
`wl1-ap0` are back in the flowtable.

## Internet LED

The firmware includes the xqled APK signing key at `/etc/apk/keys/xqled.pem`. LuCI can install signed APKs from xqled releases starting with `v0.1.6`. Install the backend before the LuCI app and its translations. On an existing firmware build, copy the public key from the xqled repository to that path before installing the signed APKs.

Each build fetches the source of the latest stable release from [Deci8BelioS/xqled](https://github.com/Deci8BelioS/xqled) and compiles both packages against this OpenWrt tree. Until the first stable release is published, the build uses a pinned standalone commit. Actions includes the selected release and exact Git commit in `xqled-source.txt`. Updates in the standalone repository do not change the kernel cache key.

The image includes xqled, its LuCI page under System → Internet LED, and Spanish and Russian translations. The English catalog is kept alongside the translations. LuCI displays the English source strings when English is selected. Russian can be selected in LuCI. The Russian catalog in this image covers xqled. The monitor is enabled on new configurations. It uses the blue and amber Internet LEDs to indicate connectivity, and leaves the power LED alone. ICMP probes measure reachability to their configured targets.

The board no longer creates the stock WAN activity trigger. On upgrade, the first-boot migration removes the unmodified OpenWrt `system.led_wan` rule and preserves customized rules, other LEDs and any existing `/etc/config/xqled_monitor` settings. If a custom rule already uses either Internet LED or a legacy xqled controller is present, xqled stays inactive to avoid competing writers. Resolve that conflict before starting the monitor. On PPPoE, select the actual IPv6 interface in LuCI if netifd exposes it as `wan_6` instead of `wan6`.

The r15 image includes xqled 0.1.7-r1 and its monitor process is running. LED colors, conflict handling and behavior after reloading the native LED service remain to be tested.

## Initial build (Vanilla)

In GitHub Actions, open Build AX3200 firmware, select vanilla-25.12.7, leave release_tag empty, disable publish_release and enable use_build_cache. GitHub may display the workflow name from the default branch. The workflow produces artifacts, not a stable release. Do not use the inherited updater or Dreyk007's automatic upgrade guide for this branch. The initial build is a test, not authorization to install the firmware.

Build AX3200 Vanilla firmware and the independent MT76 validation workflow are the active workflow definitions on `vanilla-25.12.7`. The inherited workflow definitions are archived under `.github/disabled-workflows`. The AX3200 workflow runs a mocked Wi-Fi initialization test before building, including retained settings and entropy failure. Device verification is still required.

The https-dns-proxy reboot fix keeps dnsmasq pointed at the local DoH proxies when the service is enabled. DNS may be temporarily unavailable while the proxies start after a reboot. A disabled service still restores the original DNS settings.

## APK protection and official reference checks

The image's rootfs hook fixes exact installed versions of selected modified packages (including ABI-suffixed libraries, base-files, musl/GCC runtime, DNS, PPP, Wi-Fi, web stack, kernel and shipped kmods) in /etc/apk/world; it preserves other world entries. No fake versions or LuCI modifications. The host APK solver checks the constraints offline, before image creation. The installed list is /usr/share/ax3200/protected-packages, and the workflow exports protected-packages.txt from the actual manifest. LuCI, ucode, rpcd, ubus and uci are not explicitly pinned. A LuCI upgrade that requires changing a pinned dependency must be reviewed, not forced. An explicit reinstall of the same version is not prevented by a version constraint. Depending on the UI, newer versions may still be listed: constraints prevent normal replacement, not necessarily display. To intentionally update a protected package, first review the upstream changes and the full transaction, then relax the exact restriction in /etc/apk/world on the test router. Do not blanket-upgrade. Review security fixes regularly; pins can prevent security updates. Default sysupgrade does not preserve /etc/apk/world, so the new image supplies its own constraints; a custom backup restoring world needs review.

The official reference is the generic target manifest, not an AX6S-specific package set. The workflow downloads it and the SDK, checks SHA-256 against the official HTTPS sha256sums, compares the kernel .config with the allowlist of UPGRADING.md 2.7 and exports the report and both configs. Unexpected differences or unavailable reference data fail the validation step; diagnostic artifacts remain downloadable but are not approved for flashing. Configuration parity alone does not prove ABI compatibility. The second build retrieved and verified the official SDK. The revised comparator allows exactly four Rust compiler-probe differences only when CONFIG_RUST is disabled in both configurations; rechecking its archived configs locally gives 18 allowed differences and zero unexpected. The SDK archive is now cached by its official SHA-256 and reverified on every use.

The r1 cold build (2026-12-07, run 47857027837, commit e6ae2f8) took 2h33m10s including cache upload. The package manifest passed (183 installed); the official comparison failed with a 404 because it used the device-specific filename. No device tests were performed on that first image. Three caches saved successfully; the second run measured partial cache reuse (see RESEARCH.md). The second build missed the exact tools cache despite identical tracked build inputs; generated Python bytecode under scripts/ was a likely source of instability. The v2 key hashes tracked Git tree entries and the same exact host fingerprint. The r1 cache may be migrated only when both the original tracked-source hash and host fingerprint match. The new key has not yet been measured.

## Second build: offline validation

Run 47890301782 (commit 8e6a188, workflow run number 2) generated all images successfully but was labelled r1 because no release tags existed. Its actual /etc/ax3200_release records the commit. This label is not changed retroactively. Future automatic tags use the greater of the workflow run number and next published release number. The second build had 183 packages; 75 exact restrictions (51 kmods and 24 other packages) were confirmed by extracting the actual sysupgrade SquashFS and comparing /etc/apk/world, /usr/share/ax3200/protected-packages and the exported manifest. All official feeds and vermagic match the intended target. LuCI/ucode constraints remain absent. The fresh-config guards are present in both wireless and custom-settings scripts. This was the offline validation stage; subsequent owner-run hardware tests are recorded below. No repeat build is required merely to correct the comparator.

## Real hardware validation (2026-12-07)

**Historical status (25.12.6 only): suitable for personal use on the tested Redmi AX6S**, subject to the limitations below. Image from the [second workflow run](https://github.com/Deci8BelioS/openwrt-ax3200/actions/runs/47890301782), firmware commit `8e6a18892f4086d76b0a7608f51304b34b62609e`, OpenWrt 25.12.6, Linux 6.12.112, GCC 15.3.0. The internal release label remains `v25.12.6-ax3200-vanilla-r1`; do not confuse it with the first build. The owner performed the checks over SSH; no agent connected to the router.

- Successful boot; customized wireless configuration present (2.4 GHz channel 6 HT20, 5 GHz channel 36 HE80, country ES). LuCI configured with Footstrap and Spanish.
- All eight official repositories operational after retrying `apk update` (11272 packages available at the time). Targeted LuCI upgrade: 20 packages proposed, none protected; they subsequently no longer appeared as upgradeable. All 11 ucode packages were explicitly confirmed at `2026.07.09~b885dd0f-r3`; the interpreter and `fw4 check` passed. Eight CLI tools and related libraries were upgraded without errors; after the last six upgrades, the upgradeable list was empty with indexes available. No blanket upgrade was performed.
- All 75 exact constraints remained in `/etc/apk/world` before and after the upgrades and reboot. The general simulation of the remaining 25 upgrades included no protected package. Constraints do not necessarily prevent explicit same-version reinstalls or guarantee that future versions will not appear in the UI.
- Official `kmod-dummy` (6.12.112-r1) installed and loaded; `lsmod` reported `dummy 12288 0`. Evidence of compatibility for this module, not universal ABI certification.
- Successful subsequent reboot: nftables flowtable with `flags offload` and LAN, WAN, PPPoE and both Wi-Fi interfaces; WED attached to the MT7915; schedutil at 10000 µs and BBR active; local DNS returned IPv4 and IPv6 records and the firewall check passed. Packet steering mode 2 was verified before reboot.
- Post-reboot resources: 63.2 MiB RAM used, 134.1 MiB available; 4.3 MiB overlay used, 74.9 MiB available; no swap. These are boot-time snapshots, not performance or long-term stability tests.

APK indexes disappear on reboot: run `apk update` before checking for upgrades. An empty list without indexes does not establish that everything is current. Pending checks: Wi-Fi client browsing and all LuCI views after reboot, clean installation and actual key generation, migration of open/disabled APs, long-term stability, HFO/WED performance under traffic, other official modules and the v2 cache. No release has been published, and these tests do not require another build. See [RESEARCH.md](RESEARCH.md#vanilla-validation-on-redmi-ax6s-2026-12-07) for method, results and warnings.


## Real hardware validation (2026-12-22, 25.12.7 r15)

**Status: initial hardware validation passed; release candidate.** Owner-provided SSH and kernel diagnostics from a Redmi AX6S were reviewed without direct access to the device. Only anonymized technical results are recorded; raw logs, network addresses, identifiers, wireless names, credentials and private DNS endpoints are deliberately omitted.

### Build provenance

- Tested firmware: `v25.12.7-ax3200-vanilla-r15`, source commit `85b7380782655a618da01757fdfd2a2be9552c41`.
- [MT76 preparation](https://github.com/Deci8BelioS/openwrt-ax3200/actions/runs/51142468595) and [full firmware build](https://github.com/Deci8BelioS/openwrt-ax3200/actions/runs/51146348403) succeeded.
- Installed manifest validation: 187 packages. Official target manifest and SDK checksums verified; kernel configuration comparison: 18 allowed differences, zero unexpected.
- Vermagic: `6.12.122-1-30e4de7b4a725a404b096d4b90611e62`. This is not universal binary ABI certification. No release was published.
- Runtime: OpenWrt 25.12.7, Linux 6.12.122, GCC 15.3.0, Binutils 2.44; both CPU cores online.

### Runtime observations

| Component | Result |
| --- | --- |
| Boot and storage | Root filesystem and UBIFS overlay mounted; 916 good UBI blocks, zero bad or corrupted blocks reported. |
| Ethernet | Internal switch link 2.5 Gbps full duplex; WAN and connected LAN ports 1 Gbps. |
| Wi-Fi | Both APs reached forwarding state; 2.4 GHz at 20 MHz and 5 GHz at 80 MHz; both reported 20 dBm. |
| MT76 | Installed r8 modules; MT7915 ROM/WM/WA build dates 2024-12-19 confirmed in kernel log; MT7622 N9 dated 2022-06-30. |
| PPE | IPv4 NAT and IPv6 bound flows observed; existing packet/byte counters increased between samples. |
| WED | MT7915 attached to WED0 version 1; WED1 unused in the observed setup. TX FREE counter advanced by 96; TX MIB remained at 88 during the sampled interval. Coherency counters were zero. Sustained direct TX offload remains unverified. |
| Packet steering | Mode 2, 128 steering flows; RPS mask 3 on Ethernet and both AP interfaces. NET_RX softirq events observed on both CPUs (approximately 64/36 percent cumulative distribution). |
| CPU and TCP | schedutil, 437.5–1350 MHz, 10000 us rate limit; BBR and fq_codel active. |
| Resources | Approximately 237 MiB total usable RAM, 129–130 MiB available, no swap; about 79 MiB overlay available; temperature 50.8 C and CPU idle 90 percent in a short sample. |
| DNS | dnsmasq forwarding to local DoH proxy; IPv4 and IPv6 resolution succeeded with retained custom provider configuration. Reload/reboot recovery not yet tested on r15. |
| Services | Dropbear listening on LAN; xqled monitor running; no error/warning/critical service messages in the supplied filtered snapshot. |

Installed package versions confirmed: dnsmasq 2.93-r7, dropbear 2026.95-r2, hostapd-common and wpad-mbedtls 2025.08.26~ca266cc2-r12, https-dns-proxy 2026.10.19-r3, wifi-scripts 1.0-r5, ucode 2026.07.09~b885dd0f-r5, xqled and luci-app-xqled 0.1.7-r1.

### Kernel observations and limitations

No panic, Oops, MT76 firmware reset or NAND corruption was observed in the supplied log (approximately 12 minutes of uptime). Both APs reached forwarding state within 18 seconds and connected physical links within 20 seconds; this does not measure PPPoE establishment time.

The PCIe root port reported an unassigned 8 GiB BAR, but all three MT7915 endpoint BARs were assigned and the radio initialized. PCIe negotiated Gen1 x1. Other boot diagnostics include an invalid PWM pinctrl group, an unexpected PMIC wrapper interrupt, legacy Ethernet DT interrupt names, initial overlay/entropy seed notices and an out-of-tree GPIO module taint. No functional impact was demonstrated; whether these diagnostics are inherited from 25.12.6 remains unverified. Do not change PCIe allocation, IRQ affinity or device tree solely on this evidence.

### Remaining validation

- 24–48 hours of stability monitoring, Ethernet and Wi-Fi throughput under sustained load, and direct WED TX counter progression.
- DoH reload/reboot recovery, PPPoE reconnection, LED behavior and LuCI views.
- Fresh-install key generation, sysupgrade preservation (including open/disabled APs), and targeted APK upgrade/official module compatibility on 25.12.7.

No firmware change is required by the observations so far. These tests are not a guarantee of long-term stability, universal ABI compatibility or absence of regressions.

## Official feed refresh (2026-12-23)

The next build uses pinned official 25.12 feed heads: packages `36e6781`, LuCI `4131bc4`, routing `bb98454`; telephony and video are unchanged. Nano is 9.4-r2 and uboot-tools (including fit-check-sign) is 2025.10-r3, matching the upstream Makefile. The upstream feed diffs do not touch the files targeted by the existing LuCI package-manager estimate and https-dns-proxy patches. Pins preserve reproducibility; future upstream changes require another reviewed refresh. Official signed APK repositories and protection policy are unchanged. The R20 image built successfully with these pins and completed its initial boot; repository transactions and package-upgrade behavior still require separate testing.

## LuCI refresh (2026-12-25)

Pin official OpenWrt 25.12 LuCI to `796b9c6`, including interface and port descriptions and attended sysupgrade permission and HTML rendering fixes. Other feed pins, MT76 r9 and kernel patches are unchanged. The upstream changes do not touch the custom package-manager patch target. R20 built successfully and the supplied log records a successful LuCI login; broader LuCI page and upgrade testing remains pending.

## AX3200 upstream fixes (2026-12-26)

Backport Dreyk007 commits `180e2d8`, `cfb2127`, `6e65dd5`, `b7464f8`, `58d3600`, `a55efd8`, and seed validation from `6335669`. Keep existing strict official SDK kernel configuration comparison. wifi-scripts is 1.0-r6. DoH cleanup and NTP defaults remain behind the Vanilla fresh-config guard; retained user configurations are not migrated. No tuning or fwupdate changes. Included in the successful R20 build; initial boot checks passed, while Wi-Fi performance, roaming and long-term runtime validation remain pending.

### 2026-12-26: Dreyk MT76 and roaming backports

Imported Dreyk007 b2973b7 MT76 series in its original order, replacing the four r9 patches with their matching upstream commits (0377/0378/0379/0381), not duplicating them. MT76 r10 retains the source and custom firmware. Added the three flowtable/mac80211 patches from 856d4f7 and regulatory wait from 8211f04 (wifi-scripts r7). Existing kernel config checker retained. Included in R20: the supplied kernel log confirms MT7622 and MT7915 radio initialization and both APs reaching AP-ENABLED. Roaming, forwarding-path behavior and sustained Wi-Fi throughput still require explicit tests.

### MediaTek Ethernet maintenance

Backport SDK 25.12 fixes 63135ab9627eaad34898e899567c6383c5f17aea (spurious MDIO timeout) and 247c94692e87cc67fca6d785f99e79844939f505 (PPE MIB cache enable mask). MT7622 supports PPE accounting. No MT76, WED, tuning or configuration changes. Reviewed against Linux 6.12.122 and selected existing backports. R20 builds and boots with these patches; its supplied log shows successful Ethernet MAC/switch initialization and DSA setup, with no MDIO timeout observed. MDIO stress behavior and PPE MIB accounting have not yet been measured.

Backport MediaTek SDK VLAN deletion fix e149e7a8be6ac45566db9334524d14d60963d873 for MT7530/MT7531 (preserve FID_BRIDGED). Existing 722-series backports do not duplicate this change. SDK nft_flow_offload reference-release patch 9ecee5eb348957e6220cfe119bff71134bd1fcbe is intentionally excluded because Linux 6.12.122 transfers or releases route references in flow_offload_fill_route(). The VLAN FID backport is included in R20, but VLAN deletion and reconfiguration have not yet been exercised on hardware.


## R20 hardware smoke test (2026-12-28)

**Status: build and initial boot/network smoke test passed; functional switch and performance validation remain in progress.** The owner supplied the system log from the R20 image. The repository build workflow completed successfully for source commit `242a3d99078aa06437c1af630f82208a4b74b13f` ([GitHub Actions run 20](https://github.com/Deci8BelioS/openwrt-ax3200/actions/runs/52367203081)). The kernel build timestamp in the log matches that commit's build window. The log identifies Linux 6.12.122, GCC 15.3.0 and the Xiaomi Redmi Router AX6S device target. The device was not accessed directly by an agent.

Only anonymized technical observations are retained here. Network addresses, MAC addresses, hostnames, client names, PPPoE/session identifiers, SSIDs, credentials and DNS server addresses from the supplied log are deliberately omitted.

### Runtime observations

| Component | Result |
| --- | --- |
| Boot and storage | The read-only SquashFS root and UBIFS overlay mounted. The log also reports a null-UUID overlayfs fallback and a legacy warning about using mtdblock on NAND; neither is shown preventing startup. |
| MT7531 / DSA | WAN and LAN1–LAN3 PHYs were detected with the MediaTek MT7531 PHY driver. The log reports `DSA: tree 0 setup`. |
| CPU-to-switch link | Fixed link established at 2.5 Gbps full duplex. |
| Ethernet ports | WAN and LAN1 negotiated at 1 Gbps full duplex. LAN3 reported 10 Mbps in the captured state; this single observation does not establish a switch fault. Recheck negotiation with the peer active and the cable verified. No active LAN2 link was established in the captured interval. |
| WAN | The configured VLAN link came up; PPPoE authentication succeeded, WAN became operational and the Internet status monitor reported online. |
| Wi-Fi | MT7622 and MT7915 devices initialized; firmware components were loaded and both 2.4 GHz and 5 GHz AP interfaces reached `AP-ENABLED`. |
| Management | The log records successful LuCI and SSH authentication. Credentials and client identifiers are not retained. |
| MDIO | No `MDIO timeout` message appears in the supplied boot log. This confirms only the observed initialization period, not stress or long-duration behavior. |

### Diagnostics and interpretation

- The boot log reports an invalid MT7622 PWM pinctrl group and an unexpected PMIC wrapper interrupt. Neither is shown to prevent boot or networking; they are not evidence of an MT7531/DSA failure.
- The Ethernet driver reports the legacy Device Tree warning `missing interrupt-names`. The MAC and switch nevertheless initialize and establish the 2.5 Gbps link. Review the binding/DT warning separately rather than changing the switch driver based on this log alone.
- PCIe reports an unassigned large root-port BAR, while the MT7915 endpoint BARs are assigned and the wireless device initializes. No PCIe change is justified by this observation alone.
- The temporary `No default route present` messages from odhcpd precede successful PPPoE establishment and the WAN-online event.
- No kernel panic, Oops, MT76 firmware reset, explicit NAND I/O failure or MDIO timeout was observed in the supplied capture. The overlayfs and mtdblock warnings should still be tracked separately.

### What this test does not establish

The log does not exercise hardware VLAN deletion, so it cannot validate the MT7530/MT7531 `FID_BRIDGED` fix functionally. It also contains no PPE MIB counter sampling or throughput measurements, so the MIB-cache backport and hardware flow-offload performance remain unverified. DSA setup is confirmed, but advanced VLAN behavior, sustained traffic, roaming and long-term stability are not certified.

### Remaining R20 validation

- Create, modify and delete bridge VLAN entries; inspect `bridge vlan show` and verify connectivity after each change.
- Sample PPE MIB/accounting counters during sustained traffic and measure WAN/LAN throughput.
- Activate the LAN3 peer and confirm that the port renegotiates at the expected speed.
- Exercise concurrent Ethernet and Wi-Fi traffic, client roaming, PPPoE reconnect and MDIO operation under load.
- Continue long-duration stability and upgrade-preservation testing before treating the branch as stable.

No firmware change is indicated by the R20 boot log alone. These initial results are a smoke test, not a guarantee of long-term stability, complete VLAN correctness or universal binary ABI compatibility.

## LuCI refresh (2026-12-30)

Pin official OpenWrt 25.12 LuCI to `1d5ca2b` (`26.363.61380`), 28 commits after `796b9c6`. For the packages in the image this brings:

- session tokens derived from `/dev/urandom`, and a login that tries every session cookie of the same name;
- escaped host names in the firewall rule tooltips, and escaped names in the iptables status view;
- form checks against section names already in use, and no DHCP section name clash;
- no more "null" text in dialogs, and translation updates.

Other feed pins, package selection, MT76 and kernel patches are unchanged. No LuCI Makefile changed in this range. The custom package-manager patch applies cleanly and its target file is unchanged upstream. R21 builds with this pin and its log records a successful LuCI login; broader page testing remains pending.

## U-Boot environment check (2026-12-30)

Import `916763f3` from Dreyk007's `xq-25.12`. `bootcount` now leaves a damaged or unreadable U-Boot environment alone, checks every value it writes, and logs `nvram verified` only when all eight values are confirmed. Before, it could overwrite a damaged environment with built-in defaults. On a healthy environment it behaves as before. Upstream tested it in QEMU with mocked tools. R21 logs `nvram verified` on a healthy environment; a damaged one has not been tested on the AX3200. See the follow-up of 2027-01-01 at the end of this document.

## Defaults for clean installations (2026-12-30)

Import `4853e338` and `556638fb` from Dreyk007's `xq-25.12`. Both run only on a fresh configuration:

- the DoH cleanup leaves dnsmasq instances alone that the DoH proxy does not manage;
- DHCP option 42 announces the router as time server only while it serves the time to the LAN.

A clean installation with the image's own settings gets the same result as before. The difference shows only when the settings differ at the first boot. Checked by running the old and the new script against a mocked `uci`. R21 booted with kept settings, which skips this code, so a clean installation remains to be tested. The matching QEMU bench cases were not imported, because the bench of this branch is older.

## Automatic channel without radar channels (2026-12-30)

Import `995111dc` from Dreyk007's `xq-25.12`. When automatic selection may not use radar channels, the width fallback no longer counts blocks that contain them. Before, the radio could stay down in countries where only a narrower width was possible. In Spain, channels 36-48 allow 80 MHz without radar, so nothing changes. `hostapd.uc` is identical to that commit. R21 includes it and both radios start on fixed channels; the fallback itself has not been exercised on the AX3200.

## WNM-Sleep without the extra key exchange (2026-12-30)

Import `8df7639f` from Dreyk007's `xq-25.12`. The 5 GHz network no longer sets `wnm_sleep_mode_no_keys`, so a phone that wakes up gets the group key in the answer instead of a separate handshake that could end in a disconnect. WNM-Sleep itself stays on.

At the owner's request this also applies to kept configurations, as upstream does: the option is removed once from `default_radio0` and `default_radio1`, unless `wpa_disable_eapol_key_retries` is on. This is a deliberate exception to the rule that kept settings stay untouched. Networks with other section names are left alone. Checked with a mocked `uci`. On R21 the option is absent, but it was already absent on R20 in the tested configuration, so its removal has not been observed on the AX3200.

## R21 hardware smoke test (2026-12-31)

**Status: build and initial boot/network smoke test passed with kept settings.** [GitHub Actions run 21](https://github.com/Deci8BelioS/openwrt-ax3200/actions/runs/52854143324) built commit `6b9fbf2dd658691f7a1f068f281818d51274dbb3`. The kernel configuration comparison reports 18 differences from the official SDK, none unexpected, and the build uses the official vermagic. The image was kept as an artifact, not published as a release.

The owner supplied the boot log and the output of a read-only diagnostic script, run about one minute after boot. The device was not accessed directly by an agent. Addresses, names and identifiers are omitted.

| Component | Result |
| --- | --- |
| U-Boot environment | `bootcount` logs `nvram verified`; all eight values are correct. |
| Storage | No bad blocks; maximum erase counter 12. |
| WAN and DNS | PPPoE connects, ping without loss, DNS over HTTPS answers. |
| Wi-Fi | Both APs reach `AP-ENABLED`: channel 6 at 20 MHz and channel 48 at 80 MHz. |
| Offloading | Hardware offload and WED are on. `20-firewall-wifi` reloaded the firewall once at boot, and both AP interfaces are in the flowtable. |
| Kept settings | The PPPoE connection, DNS rebind exception and time servers survived the upgrade. |
| Kernel log | No panic, Oops, firmware reset or MDIO timeout. The messages described for R20 appear again. |

### Remaining R21 validation

- Flash once without keeping settings, before any release.
- Check Wi-Fi with clients: the log contains no client connections yet.
- Recheck LAN3, which again reported 10 Mbps, with its peer active.
- The remaining R20 items above still apply.

## CPU temperature in htop (2027-01-01)

Select `libsensors`. The image builds `htop` with sensor support, but `htop` loads the library at run time and the image did not include it, so it could not show the CPU temperature. The option is still off by default in `htop`: F2, Display options, "Also show CPU temperature". The `lm-sensors` tools are not added. Not built yet.

The feeds were checked on the same day against the official `openwrt-25.12` heads and the pins stay as they are. LuCI is already at the head. The 29 newer commits of the packages feed (up to `4b5fdf5`) and the 7 of the routing feed (up to `373928a`) do not touch any package of the image.

## U-Boot environment: failed single reads (2027-01-01)

Import `f111d094` from Dreyk007's `xq-25.12`, a follow-up to `916763f3`. After the check of the whole environment, `bootcount` read every key again on its own and took a failed read for a wrong value, so it could write the flash although nothing was wrong. It now compares all keys with the one checked read, writes all corrections at once and then checks the whole environment again.

The script is identical to that commit. The old and the new version were compared in seven cases with mocked tools: when the single reads fail, the old one wrote eight times and the new one does not write; two wrong values take one write instead of two; a damaged or unreadable environment is still not written. The source of `fw_setenv` in U-Boot 2025.10, the version of this image, supports the batch write from standard input. Not built or booted on the AX3200 yet.
