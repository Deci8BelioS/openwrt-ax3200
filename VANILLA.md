# Migration validation status

The 25.12.7 / 6.12.122 migration is not yet validated for installation. Historical runtime results below apply only to the earlier firmware. Patch application, build, SDK comparison and runtime tests are pending. Do not treat matching vermagic as proof of ABI compatibility.

# Vanilla branch

The `vanilla-25.12.7` branch retains Dreyk007's kernel, drivers, WED, PPE, packet steering, BBR and build toolchain. The selected LuCI packages are built from the pinned official feed with a backport of LuCI #8804 to correct package dependency estimates. Footstrap is part of that feed and depends on luci-base. Spanish and Footstrap are defaults for fresh configurations. CLI utilities remain selected in ax3200.config; bridger, tcpdump-mini, zram-swap and the inherited custom LuCI apps are excluded. The standalone cpufreq configuration and init script are copied from luci-app-tuning so its schedutil rate-limit adjustment is retained without that UI. The https-dns-proxy patches apply in order; provider selection uses package defaults, not added backup providers. The custom settings migration for DNS backups remains. The pinned LuCI feed exposes Exclude DFS channels for 5 GHz with automatic channel selection, and the Wi-Fi scripts retain the 160 MHz fallback. ZRAM-specific runtime settings are removed.

Use a fresh checkout for the first build after deleting feed patches: build.sh restores only files touched by patches still present, so an old patched feed checkout may otherwise retain stale changes. The stock package repository URLs target 25.12.7; the packages, routing and telephony feeds follow the new Dreyk007 base. This does not establish ABI compatibility with every official package; matching vermagic alone is not proof. Verify the manifest, APK repositories, LuCI package upgrade transactions and device behavior before flashing or publishing a stable release. Do not perform blanket APK upgrades.

The upstream README, UPGRADING and research documents describe the original build and may differ from this branch; this file records the branch-specific changes.

## Build and verification

The migration branch `vanilla-25.12.7` is based on Dreyk007's OpenWrt 25.12.7 tree with Linux 6.12.122 and retains the official LuCI revision `5387366`. The packages feed is pinned to `68f46d5`, which already includes htop 3.5.3, iperf3 3.22, nano 9.4, curl 8.23.0, BIND 9.20.31 and c-ares 1.34.9; their old update patches are not carried forward. The ucode Makefile specifies `2026.07.09~b885dd0f-r5`; confirm the final version in the build manifest. The official Footstrap feed includes Spanish translations; the seed selects them explicitly. The rootfs preparation copies the overlay before enabling rc.common services, so cpufreq and luci-themes should be enabled automatically; the CPU governor and its rate limit were confirmed on the second build after reboot.

The manual Build AX3200 Vanilla firmware workflow uses the vanilla-25.12.7 branch, separate release tags, and uploads artifacts by default. Publication is opt-in and pre-release only. The local build script rejects unrecognized changes to the LuCI feed and checks the installed manifest for required and excluded packages. The workflow compares package names and versions with the official manifest when available. It does not prove runtime or binary compatibility. Do not update the patched https-dns-proxy backend, kernel or core networking libraries blindly; use a coherent firmware rebuild. On a test router, run apk update, inspect apk list --upgradeable, and simulate targeted LuCI upgrades before applying them. Use official signed repositories only.

The uHTTPd backports fix self-signed certificate IDs and use P-384 for newly generated ECC certificates. The Wi-Fi script backports honor a configured 0 dBm transmit power and restore noscan for fixed-frequency station, ad-hoc and mesh links.

Dropbear tracks the official 25.12 update to 2026.95, including the root authentication fixes. The https-dns-proxy reload backport removes stale proxy entries from the selected dnsmasq instances and preserves entries recorded in the user backup.

Mbed TLS is updated to 3.6.8. The sysupgrade backport keeps edited APK configuration files in backups made with the overlay option. Hostapd retains the fork's Wi-Fi changes and backports the upstream ucode and ubus fixes from 25.12. Its package release is bumped to r10 to identify the resulting build.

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

## Internet LED

The firmware includes the xqled APK signing key at `/etc/apk/keys/xqled.pem`. LuCI can install signed APKs from xqled releases starting with `v0.1.6`. Install the backend before the LuCI app and its translations. On an existing firmware build, copy the public key from the xqled repository to that path before installing the signed APKs.

Each build fetches the source of the latest stable release from [Deci8BelioS/xqled](https://github.com/Deci8BelioS/xqled) and compiles both packages against this OpenWrt tree. Until the first stable release is published, the build uses a pinned standalone commit. Actions includes the selected release and exact Git commit in `xqled-source.txt`. Updates in the standalone repository do not change the kernel cache key.

The image includes xqled, its LuCI page under System → Internet LED, and Spanish and Russian translations. The English catalog is kept alongside the translations. LuCI displays the English source strings when English is selected. Russian can be selected in LuCI. The Russian catalog in this image covers xqled. The monitor is enabled on new configurations. It uses the blue and amber Internet LEDs to indicate connectivity, and leaves the power LED alone. ICMP probes measure reachability to their configured targets.

The board no longer creates the stock WAN activity trigger. On upgrade, the first-boot migration removes the unmodified OpenWrt `system.led_wan` rule and preserves customized rules, other LEDs and any existing `/etc/config/xqled_monitor` settings. If a custom rule already uses either Internet LED or a legacy xqled controller is present, xqled stays inactive to avoid competing writers. Resolve that conflict before starting the monitor. On PPPoE, select the actual IPv6 interface in LuCI if netifd exposes it as `wan_6` instead of `wan6`.

The next firmware build and device validation are pending. Confirm the first boot, an upgrade preserving settings, the LED colors, and the behavior after reloading the native LED service.

## Initial build (Vanilla)

In GitHub Actions, open Build AX3200 firmware, select vanilla, leave release_tag empty, disable publish_release and enable use_build_cache. GitHub may display the workflow name from the default branch. The workflow produces artifacts, not a stable release. Do not use the inherited updater or Dreyk007's automatic upgrade guide for this branch. The initial build is a test, not authorization to install the firmware.

Build AX3200 Vanilla firmware is the only workflow defined under `.github/workflows` on `vanilla`. The inherited workflow definitions are archived under `.github/disabled-workflows`. The AX3200 workflow runs a mocked Wi-Fi initialization test before building, including retained settings and entropy failure. Device verification is still required.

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
