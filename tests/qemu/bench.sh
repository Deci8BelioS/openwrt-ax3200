#!/usr/bin/env bash
#
# QEMU bench of the Xiaomi AX3200 / Redmi AX6S build. It boots armsr/armv8 with the
# router's programs and package selection, virtio network cards, and an isolated LAN client
# and ISP. The generic EFI image is used so the same command works for our build and --official.
#
#   tests/qemu/bench.sh                 # local --qemu build
#   tests/qemu/bench.sh --official      # official armsr/armv8 image for this OpenWrt release
#   tests/qemu/bench.sh --shell          # open a LAN namespace shell after the checks
#   tests/qemu/bench.sh --hook FILE     # source a bash hook after boot and WAN setup
#
# QEMU cannot show the AX3200 radios/WED, PPE, MT7531 ports, NAND/UBI, U-Boot environment,
# LEDs/buttons or hardware speed. Those are reported as skipped; no operation is run against
# those devices here. Results and the serial console are saved below tmp/qemu-bench/.
# shellcheck disable=SC2016,SC2329
# SC2016: single-quoted commands passed to SSH expand on the guest; SC2329: checks are called by name.

set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO"
W="$REPO/tmp/qemu-bench"
VERSION="$(sed -n 's/^VERSION_NUMBER:=.*,[[:space:]]*\([0-9][0-9.]*\))$/\1/p' include/version.mk)"
VERSION="${VERSION:-25.12.6}"
OFFICIAL_URL="https://downloads.openwrt.org/releases/$VERSION/targets/armsr/armv8"
IMAGE_NAME="openwrt-$VERSION-armsr-armv8-generic-squashfs-combined-efi.img.gz"
SOURCE=local
SHELL_AFTER=0
HOOK=""
ONLY=""
RUN_START="$(date +%s)"
NS_PIDS=()

usage() {
    cat <<EOF
Usage: $0 [--official] [--shell] [--hook <file>] [--only <pppoe,wifi,pptp,l2tp>]
  --official   boot the official OpenWrt $VERSION armsr/armv8 image (sha256sums checked)
  --shell      open a shell in the LAN namespace after the tests; the router stays up
  --hook FILE  source a bash snippet after boot and WAN setup instead of running the checks
  --only GROUPS run the common boot checks and these function groups only (comma-separated)
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --official) SOURCE=official ;;
        --shell) SHELL_AFTER=1 ;;
        --hook) HOOK="$(realpath "${2:?--hook needs a file}")"; shift ;;
        --only) ONLY="${2:?--only needs a group}"; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown option: $1"; usage; exit 1 ;;
    esac
    shift
done

for group in ${ONLY//,/ }; do
    case "$group" in
        pppoe|wifi|pptp|l2tp) ;;
        *) echo "Unknown group for --only: $group"; usage; exit 1 ;;
    esac
done
[ -z "$ONLY" ] || [ "$SOURCE" = local ] || {
    echo "--only function groups require the local AX3200 image."; exit 1;
}
group_selected() { [ -z "$ONLY" ] || [[ ",$ONLY," == *",$1,"* ]]; }

[ "$(id -u)" = 0 ] || { echo "Run as root with NET_ADMIN and SYS_ADMIN, /dev/net/tun and /dev/ppp."; exit 1; }
for path in /dev/net/tun /dev/ppp; do
    [ -c "$path" ] || { echo "Missing $path; use a container with the QEMU bench devices."; exit 1; }
done
for tool in bash dirname id stat mkdir chown rm cat cp mv kill date sleep realpath find sed grep \
    head tail tr tee awk ip unshare nsenter qemu-system-aarch64 ssh curl gzip sha256sum \
    dnsmasq dig udhcpc python3 ping; do
    command -v "$tool" >/dev/null || { echo "Missing required tool: $tool"; exit 1; }
done
if [ "$SOURCE" = local ] && group_selected pppoe; then
    for tool in pppoe-server kea-dhcp6 iperf3; do
        command -v "$tool" >/dev/null || { echo "Missing PPPoE test tool: $tool"; exit 1; }
    done
fi
if [ "$SOURCE" = local ] && group_selected pptp; then
    command -v pptpd >/dev/null || { echo "Missing PPTP test tool: pptpd"; exit 1; }
fi
if [ "$SOURCE" = local ] && group_selected l2tp; then
    command -v xl2tpd >/dev/null || { echo "Missing L2TP test tool: xl2tpd"; exit 1; }
fi

# The bench runs as root, while the build owns tmp/ in a normal checkout.
OWNER="${HOST_UID:-$(stat -c %u "$REPO")}:${HOST_GID:-$(stat -c %g "$REPO")}"
mkdir -p "$REPO/tmp"
chown "$OWNER" "$REPO/tmp"
rm -rf "$W"
mkdir -p "$W"
RESULTS="$W/results.txt"
: > "$RESULTS"

log() { echo "[bench] $*"; }
result() { echo "$*" | tee -a "$RESULTS"; }

# QEMU and all namespace processes are tracked by PID files. Cleanup is safe to repeat and runs
# on ordinary exit, test failure, and Ctrl-C/TERM.
cleanup() {
    set +e
    for pidfile in "$W"/*.pid; do
        [ -f "$pidfile" ] && kill "$(cat "$pidfile" 2>/dev/null)" 2>/dev/null
    done
    for pid in "${NS_PIDS[@]}"; do kill "$pid" 2>/dev/null; done
    for link in tap-lan tap-wan v-lan v-wan br-lan0 br-wan0; do ip link del "$link" 2>/dev/null; done
    rm -f "$W"/official/*.part
    chown -R "$OWNER" "$W" 2>/dev/null
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# ---------------------------------------------------------------------------------------------
# Image. Use the combined EFI disk image and a fresh UEFI variable store for every run.
download_official_file() {
    local name="$1" part="$IMG_DIR/$1.part"
    rm -f "$part"
    if ! curl --http1.1 -fLsS --connect-timeout 10 --max-time 300 \
        --retry 4 --retry-all-errors --retry-delay 2 --retry-max-time 600 \
        -o "$part" "$OFFICIAL_URL/$name"; then
        rm -f "$part"
        return 1
    fi
    mv "$part" "$IMG_DIR/$name"
}

if [ "$SOURCE" = official ]; then
    IMG_DIR="$W/official"
    mkdir -p "$IMG_DIR"
    download_official_file sha256sums
    download_official_file "$IMAGE_NAME"
    (cd "$IMG_DIR" && grep -F "$IMAGE_NAME" sha256sums | sha256sum -c --status)
    IMAGE_GZ="$IMG_DIR/$IMAGE_NAME"
else
    IMAGE_GZ="$(find bin/targets/armsr/armv8 -maxdepth 1 -type f \
        -name 'openwrt-armsr-armv8-generic-squashfs-combined-efi.img.gz' -print -quit 2>/dev/null || true)"
    [ -n "$IMAGE_GZ" ] || {
        echo "No armsr/armv8 QEMU image; run ./build.sh --qemu or use --official."
        exit 1
    }
fi
gzip -dc "$IMAGE_GZ" > "$W/disk.img"
CODE="${AAVMF_CODE:-/usr/share/AAVMF/AAVMF_CODE.fd}"
VARS="${AAVMF_VARS:-/usr/share/AAVMF/AAVMF_VARS.fd}"
[ -s "$CODE" ] || { echo "Missing AAVMF code firmware: $CODE"; exit 1; }
[ -s "$VARS" ] || { echo "Missing AAVMF variable template: $VARS"; exit 1; }
cp "$VARS" "$W/AAVMF_VARS.fd"
result "INFO  image: $SOURCE ($IMAGE_GZ)"

# ---------------------------------------------------------------------------------------------
# Isolated topology: router LAN eth0 -> LAN client, WAN eth1 -> ISP/DNS and the test host.
nsx() {
    local ns="$1"
    shift
    nsenter --net="/proc/$(cat "$W/ns-$ns.pid")/ns/net" -- "$@"
}
ns_create() {
    local ns="$1"
    unshare --net -- sleep infinity &
    local pid=$!
    echo "$pid" > "$W/ns-$ns.pid"
    NS_PIDS+=("$pid")
    sleep 0.2
    nsx "$ns" ip link set lo up
}

for side in lan wan; do
    ns_create "$side"
    ip link add "br-${side}0" type bridge
    ip tuntap add dev "tap-$side" mode tap
    ip link add "v-$side" type veth peer name eth0 netns "$(cat "$W/ns-$side.pid")"
    ip link set "tap-$side" master "br-${side}0"
    ip link set "v-$side" master "br-${side}0"
    for link in "br-${side}0" "tap-$side" "v-$side"; do ip link set "$link" up; done
    nsx "$side" ip link set eth0 up
done

LAN_IP=192.168.1.1
nsx lan ip addr add 192.168.1.10/24 dev eth0
nsx lan ip route add default via "$LAN_IP"

# TEST-NET-1 is the simulated ISP and RFC 2544's benchmarking range is the internet-side host.
nsx wan ip addr add 192.0.2.1/24 dev eth0
nsx wan ip addr add 198.18.0.1/32 dev lo
nsx wan dnsmasq --no-resolv --no-hosts --interface=eth0 --bind-interfaces --listen-address=192.0.2.1 \
    --dhcp-range=192.0.2.100,192.0.2.150,255.255.255.0,1h \
    --dhcp-option=option:router,192.0.2.1 --dhcp-option=option:dns-server,192.0.2.1 \
    --local=/#/ \
    --dhcp-leasefile="$W/wan.leases" --pid-file="$W/dnsmasq-wan.pid"

# ---------------------------------------------------------------------------------------------
# Boot the armsr EFI disk. ARM virtio-MMIO enumerates these devices in reverse QEMU order, so WAN
# is added first and LAN second to keep guest eth0 on LAN and eth1 on WAN. No hardware MAC address
# is embedded in the repository or the image.
log "Booting armsr/armv8 (cortex-a53, 2 CPUs, 256 MiB)..."
qemu-system-aarch64 -machine virt -cpu cortex-a53 -smp 2 -m 256 \
    -drive if=pflash,format=raw,unit=0,readonly=on,file="$CODE" \
    -drive if=pflash,format=raw,unit=1,file="$W/AAVMF_VARS.fd" \
    -drive if=none,file="$W/disk.img",format=raw,id=rootdisk \
    -device virtio-blk-device,drive=rootdisk \
    -netdev tap,id=wan,ifname=tap-wan,script=no,downscript=no \
    -device virtio-net-device,netdev=wan \
    -netdev tap,id=lan,ifname=tap-lan,script=no,downscript=no \
    -device virtio-net-device,netdev=lan \
    -display none -monitor none -serial "file:$W/console.log" \
    -daemonize -pidfile "$W/qemu.pid"

SSH_OPTS=(-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR
          -o BatchMode=yes -o ConnectTimeout=5)
r() { nsx lan ssh "${SSH_OPTS[@]}" "root@$LAN_IP" "$@"; }

wait_ssh() {
    local start now
    start="$(date +%s)"
    until r true 2>/dev/null; do
        now="$(date +%s)"
        if [ "$((now - start))" -ge 180 ]; then
            echo "Router SSH did not answer within 180 s; last console lines:" >&2
            tail -n 40 "$W/console.log" >&2
            return 1
        fi
        sleep 5
    done
    BOOT_SECS="$(( $(date +%s) - start ))"
}

wait_for() {
    local limit="$1" start
    shift
    start="$(date +%s)"
    until (set +o pipefail; "$@") >/dev/null 2>&1; do
        [ "$(( $(date +%s) - start ))" -lt "$limit" ] || return 1
        sleep 3
    done
}

BOOT_SECS=0
wait_ssh
log "SSH up after $BOOT_SECS s"
result "INFO  boot to SSH: $BOOT_SECS s (TCG emulation, not a speed measurement)"

# armsr generic has no network layout of its own, so board.d/99-default_network makes eth0 the
# LAN and, when a second card exists at first boot, eth1 the WAN (DHCP). The bench only reasserts
# that WAN, so a run also works after a hook or --shell session changed it.
LANDEV="eth0"
WANDEV="eth1"
if ! r "ip link show '$LANDEV' >/dev/null && ip link show '$WANDEV' >/dev/null"; then
    echo "Expected virtio NICs eth0 (LAN) and eth1 (WAN) are missing."
    r 'ip -br link' || true
    exit 1
fi
r "uci -q get network.wan >/dev/null || uci set network.wan=interface
   uci set network.wan.device='$WANDEV'; uci set network.wan.proto=dhcp
   uci -q delete network.wan.username; uci -q delete network.wan.password
   uci commit network; /etc/init.d/network reload" >/dev/null
wan_up() { r 'ubus call network.interface.wan status' | grep -q '"up": true'; }
wait_for 60 wan_up || true

FAILS=0
SKIPS=0
check() {
    local name="$1" out
    shift
    if out="$(set +o pipefail; "$@" 2>&1)"; then
        result "PASS  $name"
    else
        result "FAIL  $name"
        [ -n "$out" ] && printf '%s\n' "$out" | tail -n 8 | sed 's/^/      /' | tee -a "$RESULTS"
        FAILS=$((FAILS + 1))
    fi
}
skip() { result "SKIP  $1: $2"; SKIPS=$((SKIPS + 1)); }
info() { result "INFO  $*"; }
section() { result "----  $*"; }
has() { r "command -v '$1'" >/dev/null 2>&1; }
wan_addr() { r 'ubus call network.interface.wan status' | sed -n 's/.*"address": "\([0-9.]*\)".*/\1/p' | head -n 1; }

# --- Boot and build defaults
t_kernel_clean() { ! r dmesg | grep -E -i 'Oops|BUG:|Kernel panic|segfault'; }
t_no_unknown_symbols() { ! r dmesg | grep -i 'Unknown symbol'; }
t_uci_defaults_done() { [ -z "$(r 'find /etc/uci-defaults -maxdepth 1 -type f -print')" ]; }
t_lan_is_eth0() { r 'ip link show eth0 >/dev/null && readlink -f /sys/class/net/eth0/device/driver | grep -q virtio_net'; }

# One-shot init scripts have no long-running process: boot/done/sysfixtime run boot setup;
# system/sysctl/sysfsutils apply settings; luci-themes updates theme links; cpufreq/zram/firewall/
# packet_steering/lm-sensors apply kernel or device state; etherwake/gpio_switch/led update
# hardware state; luci_statistics/ucitrack register triggers; urandom_seed reads/saves the seed.
# xl2tpd deliberately does nothing at boot; the L2TP group checks its on-demand start.
# Conditional daemons below are idle only when their own configuration disables them, has no job,
# or this isolated ISP cannot provide the external endpoint that the service probes.
t_enabled_services() {
    r 'failed=0
       attempt=0
       while [ "$attempt" -le 15 ]; do
           failed=0; missing=
           service_list=$(ubus call service list)
           for f in /etc/rc.d/S*; do
               [ -L "$f" ] || continue
               name=${f##*/}; name=${name#S??}
               case "$name" in
                   boot|done|sysfixtime|system|luci-themes|sysctl|sysfsutils|cpufreq|zram|firewall|packet_steering|lm-sensors|etherwake|luci_statistics|ucitrack|gpio_switch|led|urandom_seed|xl2tpd)
                       continue ;;
                   cron)
                       # cron creates no daemon until a crontab job exists.
                       [ -n "$(find /etc/crontabs -type f -print -quit 2>/dev/null)" ] || continue ;;
                   sqm)
                       # SQM is installed but its AX3200 default queue is disabled.
                       sqm_enabled=0
                       for section in $(uci -q show sqm | sed -n "s/^sqm\\.\\([^.=]*\\)=queue$/\\1/p"); do
                           [ "$(uci -q get "sqm.$section.enabled")" = 1 ] && sqm_enabled=1
                       done
                       [ "$sqm_enabled" = 1 ] || continue ;;
                   miniupnpd)
                       # miniupnpd starts only when /etc/config/upnpd has a config section.
                       [ -f /etc/config/upnpd ] && uci -q show upnpd | grep -q "^upnpd\\.config=" || continue
                       [ "$(uci -q get upnpd.config.enabled)" != 0 ] || continue ;;
                   radius)
                       # The default RADIUS section is disabled.
                       [ "$(uci -q get radius.@radius[0].disabled)" = 0 ] || continue ;;
                   https-dns-proxy)
                       # The base ISP has no public resolver/DoH route; Round 3 supplies a local endpoint.
                       continue ;;
                   wifi_schedule)
                       # The package default and its schedule entries are disabled.
                       [ "$(uci -q get wifi_schedule.@global[0].enabled)" = 1 ] || continue ;;
               esac
               pids=$(printf "%s" "$service_list" | jsonfilter -e "@.$name.instances.*.pid" 2>/dev/null)
               running=$(printf "%s" "$service_list" | jsonfilter -e "@.$name.instances.*.running" 2>/dev/null)
               if [ -z "$pids" ] || ! printf "%s\n" "$running" | grep -q "^true$"; then
                   missing="$missing $name"
                   failed=1
                   continue
               fi
               for pid in $pids; do
                   if ! kill -0 "$pid" 2>/dev/null; then
                       missing="$missing $name(pid=$pid)"
                       failed=1
                   fi
               done
           done
           [ "$failed" = 0 ] && return 0
           [ "$attempt" -ge 15 ] && break
           attempt=$((attempt + 1))
           sleep 2
       done
       echo "enabled services without a live procd instance: ${missing# }"
       return 1'
}
t_wifi_modules() {
    r 'set -e
       modprobe mt7615e
       modprobe mt7915e
       lsmod | grep -q "^mt7615e "
       lsmod | grep -q "^mt7915e "'
}
t_custom_settings() {
    r 'test "$(sysctl -n net.ipv4.tcp_congestion_control)" = bbr
       test "$(sysctl -n net.netfilter.nf_conntrack_max)" = 32768
       test "$(uci -q get system.@system[0].zram_size_mb)" = 120
       test "$(uci -q get system.@system[0].zram_comp_algo)" = lz4
       test "$(uci -q get network.globals.packet_steering)" = 2
       test "$(uci -q get https-dns-proxy.config.dnsmasq_config_update)" = "*"
       test "$(uci -q get https-dns-proxy.config.force_dns)" = 0'
}
report_armsr_defaults() {
    result "INFO  armsr firstboot-default snapshot (guest is still on its generic DHCP WAN):"
    while IFS= read -r line; do [ -n "$line" ] && result "INFO  defaults: $line"; done < <(r 'echo "markers:"; uci -q show ax3200.defaults
       echo "wireless:"; uci -q show wireless | grep -E "radio[01]\\.(band|channel|htmode|country)|default_radio[01]\\.(ssid|encryption|disabled)"
       echo "network.wan:"; uci -q show network.wan || true
       echo "watchcat:"; uci -q show watchcat || true
       echo "luci-statistics:"; uci -q get luci_statistics.collectd_interface.Interfaces || true
       echo "firewall defaults:"; uci -q show firewall.@defaults[0]
       z=0; while [ "$z" -lt 8 ]; do
           [ "$(uci -q get firewall.@zone[$z].name)" = wan ] && uci -q show firewall.@zone[$z]
           z=$((z + 1))
       done
       echo "dropbear-interface:"; uci -q get dropbear.@dropbear[0].Interface || true
       echo "theme:"; uci -q get luci.main.mediaurlbase || true
       echo "ddns config:"; uci -q show ddns | grep "\\.enabled=" || true')
}
t_zram_active() { r 'grep -q "^/dev/zram" /proc/swaps'; }
doh_forwarding_generated() {
    r 'grep -Fq "server=127.0.0.1#5053" /var/etc/dnsmasq.conf.* &&
       grep -Fq "server=127.0.0.1#5054" /var/etc/dnsmasq.conf.* &&
       grep -Fq "server=127.0.0.1#5055" /var/etc/dnsmasq.conf.* &&
       grep -Fq "server=127.0.0.1#5056" /var/etc/dnsmasq.conf.*'
}
t_doh_forwarding() { wait_for 60 doh_forwarding_generated; }
t_ntp_setting() { r 'test "$(uci -q get system.ntp.enable_server)" = 1 && uci -q get system.ntp.server | grep -q openwrt.pool.ntp.org'; }
t_ntp_response() {
    nsx lan python3 -I -c '
import socket, struct, sys
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(5)
s.sendto(b"\x23" + 47 * b"\0", ("192.168.1.1", 123))
data = s.recv(512)
mode, seconds = data[0] & 7, struct.unpack("!I", data[40:44])[0]
print("mode", mode, "transmit", seconds)
sys.exit(0 if mode == 4 and seconds else 1)'
}
t_packet_steering_devices() { r 'test -d /sys/class/net/eth0/queues/rx-0 && test -d /sys/class/net/eth1/queues/rx-0'; }
t_packet_steering_default() { r 'test "$(uci -q get network.globals.packet_steering)" = 2'; }

# --- LAN services
t_lan_dhcp() {
    # The namespace uses a static address for the other checks; remove it while acting as a DHCP
    # client, then restore it even when the lease request fails.
    nsx lan ip addr del 192.168.1.10/24 dev eth0 || return
    local rc=0
    nsx lan udhcpc -i eth0 -n -q -f -t 5 -x hostname:benchclient -s /bin/true || rc=$?
    nsx lan ip addr add 192.168.1.10/24 dev eth0 || return
    nsx lan ip route replace default via "$LAN_IP" dev eth0 || return
    return "$rc"
}
t_dns_router_name() {
    local name
    name="$(r 'uci -q get system.@system[0].hostname')"
    [ "$(nsx lan dig +short +time=3 +tries=2 "$name.lan" @"$LAN_IP")" = "$LAN_IP" ]
}
t_dns_dhcp_client() { nsx lan dig +short +time=3 +tries=2 benchclient.lan @"$LAN_IP" | grep -q '^192\.168\.1\.'; }
t_luci_page() { nsx lan curl -s --max-time 60 "http://$LAN_IP/cgi-bin/luci/" | grep -q 'luci_password'; }
luci_session() {
    nsx lan curl -fsS --max-time 60 "http://$LAN_IP/ubus" -d \
        '{"jsonrpc":"2.0","id":1,"method":"call","params":["00000000000000000000000000000000","session","login",{"username":"root","password":""}]}' \
        | sed -n 's/.*"ubus_rpc_session":[[:space:]]*"\([0-9a-f]*\)".*/\1/p'
}
t_luci_login() { [ -n "$(luci_session)" ]; }
t_luci_ru() {
    local page
    page="$(nsx lan curl -sS --max-time 60 -H 'Accept-Language: ru' "http://$LAN_IP/cgi-bin/luci/")"
    [[ "$page" == *'lang="ru"'* && "$page" == *'Пароль'* ]]
}
t_lan_ssh() { r true; }

# --- WAN and firewall
t_wan_dhcp() { [[ "$(wan_addr)" =~ ^192\.0\.2\.(10[0-9]|1[1-4][0-9]|150)$ ]]; }
t_fw4() { r 'nft list tables' | grep -q 'table inet fw4'; }
t_nat() { nsx lan ping -c 3 -W 2 198.18.0.1; }
t_wan_stealth() {
    local address
    address="$(wan_addr)"
    [ -n "$address" ] || return 1
    nsx wan ping -c 2 -W 2 "$address" >/dev/null || { echo "WAN address $address did not answer ping"; return 1; }
    nsx wan python3 - "$address" <<'PY'
import socket, sys
address = sys.argv[1]
for port in (22, 80):
    sock = socket.socket()
    sock.settimeout(3)
    try:
        sock.connect((address, port))
    except TimeoutError:
        pass
    except ConnectionRefusedError:
        print(f"TCP/{port} was rejected instead of silently dropped")
        sys.exit(1)
    except OSError as exc:
        print(f"TCP/{port} answered with {exc}")
        sys.exit(1)
    else:
        print(f"TCP/{port} is open")
        sys.exit(1)
    finally:
        sock.close()
print("TCP/22 and TCP/80 timed out; ping answered")
PY
}

# --- Function groups. The protocols run in the task's isolated WAN namespace and return the
# guest to DHCP between groups. Each group reports wall time separately from the whole boot.
group_start() { GROUP_START="$(date +%s)"; }
group_done() { info "$1 group duration: $(( $(date +%s) - GROUP_START )) s"; }

wan_dhcp_restore() {
    r "uci set network.wan.proto=dhcp; uci set network.wan.device='$WANDEV'
       uci -q delete network.wan.username; uci -q delete network.wan.password; uci -q delete network.wan.ipv6
       if uci -q get network.wan6 >/dev/null; then
           uci set network.wan6.device='$WANDEV'; uci set network.wan6.proto=dhcpv6
           uci -q delete network.wan6.reqprefix; uci -q delete network.wan6.reqaddress
       fi
       uci commit network; /etc/init.d/network reload; ifup wan" >/dev/null
    wait_for 60 t_wan_dhcp || true
}

wan_pptp_configure() {
    r "uci set network.underlay=interface; uci set network.underlay.proto=dhcp
       uci set network.underlay.device='$WANDEV'; uci set network.underlay.defaultroute=0
       uci set network.wan.proto=pptp; uci -q delete network.wan.device
       uci -q delete network.wan.ipv6; uci set network.wan.server=192.0.2.1
       uci set network.wan.username=bench; uci set network.wan.password=bench
       if uci -q get network.wan6 >/dev/null; then
           uci set network.wan6.device=@underlay; uci set network.wan6.disabled=1
       fi
       uci commit network; /etc/init.d/network reload; ifup wan" >/dev/null
    firewall_add_underlay
}

wan_l2tp_configure() {
    r "uci set network.underlay=interface; uci set network.underlay.proto=dhcp
       uci set network.underlay.device='$WANDEV'; uci set network.underlay.defaultroute=0
       uci set network.wan.proto=l2tp; uci -q delete network.wan.device
       uci -q delete network.wan.ipv6; uci set network.wan.server=192.0.2.1
       uci set network.wan.username=bench; uci set network.wan.password=bench
       if uci -q get network.wan6 >/dev/null; then
           uci set network.wan6.device=@underlay; uci set network.wan6.disabled=1
       fi
       uci commit network; /etc/init.d/network reload; ifup wan" >/dev/null
    firewall_add_underlay
}

wan_dhcp_restore_tunnel() {
    r "uci -q delete network.underlay
       uci set network.wan.proto=dhcp; uci set network.wan.device='$WANDEV'
       uci -q delete network.wan.server; uci -q delete network.wan.username; uci -q delete network.wan.password
       uci -q delete network.wan.pppd_options; uci -q delete network.wan.defaultroute
       if uci -q get network.wan6 >/dev/null; then
           uci set network.wan6.device='$WANDEV'; uci set network.wan6.proto=dhcpv6; uci -q delete network.wan6.disabled
       fi
       uci commit network; /etc/init.d/network reload; ifup wan" >/dev/null
    firewall_remove_underlay
    wait_for 60 t_wan_dhcp || true
}

firewall_add_underlay() {
    r 'z=0
       while [ "$z" -lt 8 ]; do
           if [ "$(uci -q get firewall.@zone[$z].name)" = wan ]; then
               uci -q del_list firewall.@zone[$z].network=underlay >/dev/null 2>&1 || true
               uci add_list firewall.@zone[$z].network=underlay
           fi
           z=$((z + 1))
       done
       uci commit firewall; fw4 -q reload' >/dev/null
}
firewall_remove_underlay() {
    r 'z=0
       while [ "$z" -lt 8 ]; do
           if [ "$(uci -q get firewall.@zone[$z].name)" = wan ]; then
               uci -q del_list firewall.@zone[$z].network=underlay >/dev/null 2>&1 || true
           fi
           z=$((z + 1))
       done
       uci commit firewall; fw4 -q reload' >/dev/null
}

pppoe_wan_up() {
    r 'ubus call network.interface.wan status' | grep -q '"address": "10\.64\.0\.'
}
pppoe_ipv6_pd() {
    r 'ubus call network.interface.wan6 status' | grep -q '"mask": 60' &&
        r 'ip -6 addr show dev br-lan' | grep -q '2001:db8:100:'
}
lan_has_pd_address() {
    nsx lan ip -6 addr show dev eth0 | grep -q '2001:db8:100:' &&
        nsx lan ip -6 route show default dev eth0 | grep -q .
}
wan_ppp_device() {
    r 'ubus call network.interface.wan status | jsonfilter -e "@.l3_device"' | head -n 1
}

# The ISP side of IPv6 on the PPP link: kea delegates /60s from 2001:db8:100::/48, and a bare RA
# (M and O set, no prefix) every 5 s gives the router its default route, as an ISP's BRAS would;
# kea sends no RA. A new PPP session gets a new ppp device, so both are restarted for it.
isp_ppp_link() { nsx wan ip -o link | awk -F': ' '$2 ~ /^ppp/ {print $1 ":" $2}' | tail -n 1; }
isp_ppp_ll() { nsx wan ip -6 -o addr show dev "$1" | grep -q ' peer '; }
isp_link_changed() { local now; now="$(isp_ppp_link)"; [ -n "$now" ] && [ "$now" != "$1" ]; }
isp_ipv6_start() {
    local dev="$1" name
    for name in kea6 ra; do
        [ -f "$W/$name.pid" ] && kill "$(cat "$W/$name.pid")" 2>/dev/null || true
        rm -f "$W/$name.pid"
    done
    sleep 1
    # pppd gives the link a link-local address of the form "local peer remote". Kea takes the
    # remote one for the interface's own (netlink's IFA_ADDRESS of a point-to-point link) and
    # cannot bind to it; the same local address without the peer works.
    wait_for 20 isp_ppp_ll "$dev" || true
    local line ll peer
    line="$(nsx wan ip -6 -o addr show dev "$dev" | grep ' peer ' | head -n 1)"
    if [ -n "$line" ]; then
        ll="$(sed -n 's/.* inet6 \([^ ]*\) peer \([^ ]*\) .*/\1/p' <<< "$line")"
        peer="$(sed -n 's/.* inet6 \([^ ]*\) peer \([^ ]*\) .*/\2/p' <<< "$line")"
        nsx wan ip -6 addr del "$ll" peer "$peer" dev "$dev"
        nsx wan ip -6 addr add "$ll/64" dev "$dev" nodad
    fi
    nsx wan ip -6 route replace 2001:db8:100::/48 dev "$dev"
    cat > "$W/kea6.json" <<KEA
{
  "Dhcp6": {
    "interfaces-config": { "interfaces": [ "$dev" ] },
    "valid-lifetime": 600,
    "preferred-lifetime": 300,
    "renew-timer": 150,
    "rebind-timer": 300,
    "lease-database": { "type": "memfile", "persist": false },
    "server-id": { "type": "EN", "enterprise-id": 2495, "identifier": "0102", "persist": false },
    "subnet6": [
      {
        "id": 1,
        "subnet": "2001:db8:0:1::/64",
        "interface": "$dev",
        "pd-pools": [
          { "prefix": "2001:db8:100::", "prefix-len": 48, "delegated-len": 60 }
        ]
      }
    ]
  }
}
KEA
    # Kea keeps its PID and logger lock files in /run/kea, which only its packaged service
    # creates; a container has none. Its DUID is set above, so it needs no file in /var/lib/kea.
    mkdir -p /run/kea
    nsx wan kea-dhcp6 -d -c "$W/kea6.json" >> "$W/kea6.log" 2>&1 &
    echo "$!" > "$W/kea6.pid"
    nsx wan python3 -I -c '
import socket, struct, sys, time
idx = socket.if_nametoindex(sys.argv[1])
s = socket.socket(socket.AF_INET6, socket.SOCK_RAW, socket.IPPROTO_ICMPV6)
s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_MULTICAST_HOPS, 255)
s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_MULTICAST_IF, idx)
ra = struct.pack("!BBHBBHII", 134, 0, 0, 64, 0xC0, 1800, 0, 0)
while True:
    s.sendto(ra, ("ff02::1", 0, 0, idx))
    time.sleep(5)' "$dev" >> "$W/ra.log" 2>&1 &
    echo "$!" > "$W/ra.pid"
}

test_pppoe_group() {
    group_start
    section "PPPoE and IPv6-PD"
    nsx wan ip -6 addr add 2001:db8:200::1/128 dev lo 2>/dev/null || true
    nsx wan iperf3 -s -D -B 198.18.0.1 --pidfile "$W/iperf3.pid"
    cat > "$W/pppoe-server-options" <<OPTIONS
noauth
+ipv6
noipdefault
nodefaultroute
lcp-echo-interval 5
lcp-echo-failure 3
ms-dns 192.0.2.1
mtu 1492
mru 1492
OPTIONS
    nsx wan pppoe-server -I eth0 -L 10.64.0.1 -R 10.64.0.10 -N 1 \
        -S ax3200-qemu-bench -O "$W/pppoe-server-options" -X "$W/pppoe-server.pid" \
        > "$W/pppoe-server.log" 2>&1 || true
    # The router's default PPPoE setup: ipv6 1 on wan, and wan6 as the DHCPv6 client on @wan.
    r "uci set network.wan.proto=pppoe; uci set network.wan.device='$WANDEV'
       uci set network.wan.username=bench; uci set network.wan.password=bench; uci set network.wan.ipv6=1
       uci set network.wan6=interface; uci set network.wan6.device=@wan; uci set network.wan6.proto=dhcpv6
       uci set network.wan6.reqprefix=60; uci set network.wan6.reqaddress=none
       uci commit network; /etc/init.d/network reload" >/dev/null
    if ! wait_for 90 pppoe_wan_up; then
        check "PPPoE WAN is up with the server IPv4 lease" pppoe_wan_up
        info "PPPoE server log: $(tail -n 8 "$W/pppoe-server.log" 2>/dev/null | tr '\n' ' ')"
        wan_dhcp_restore
        group_done PPPoE
        return
    fi
    check "PPPoE WAN is up with the server IPv4 lease" pppoe_wan_up
    local link
    wait_for 20 isp_link_changed "" || true
    link="$(isp_ppp_link)"
    if [ -z "$link" ]; then
        check "PPPoE server created a PPP link for DHCPv6-PD" false
    else
        isp_ipv6_start "${link#*:}"
        wait_for 90 pppoe_ipv6_pd || true
        check "PPPoE WAN receives a delegated /60 and assigns its prefix to br-lan" pppoe_ipv6_pd
        nsx lan sysctl -w net.ipv6.conf.eth0.accept_ra=2 >/dev/null 2>&1 || true
        wait_for 45 lan_has_pd_address || true
        check "LAN client learns a delegated IPv6 address and default route from RA" lan_has_pd_address
        wait_for 30 nsx lan ping -6 -c 1 -W 2 2001:db8:200::1 || true
        check "LAN client reaches the IPv6 internet-side host through PPPoE" \
            nsx lan ping -6 -c 3 -W 2 2001:db8:200::1
    fi
    check "NAT over PPPoE" t_nat
    check "SSH TCP/22 and TCP/80 silent on PPPoE WAN (SSH answers on LAN only)" t_wan_stealth
    check "1492 MTU, fw4 MSS clamp, and short TCP iperf3 transfer over PPPoE" pppoe_mss_iperf
    if [ -n "$link" ]; then
        # ipv6 auto next to wan6 on @wan: ppp6-up must not add wan_6, or two odhcp6c fight over
        # one ubus name and netifd restarts the loser several times a second.
        r "uci set network.wan.ipv6=auto; uci commit network; logger -t qemu-bench ipv6-auto; ifup wan" >/dev/null
        if wait_for 90 isp_link_changed "$link"; then
            link="$(isp_ppp_link)"
            isp_ipv6_start "${link#*:}"
        fi
        wait_for 90 pppoe_wan_up || true
        wait_for 90 pppoe_ipv6_pd || true
        check "ipv6 auto with wan6 on @wan: ppp6-up skips wan_6 and logs why" pppoe_auto_no_wan_6
        check "ipv6 auto with wan6 on @wan: one stable odhcp6c on the PPP device" pppoe_one_odhcp6c
        check "ipv6 auto with wan6 on @wan: the /60 still reaches br-lan" pppoe_ipv6_pd
    fi
    wan_dhcp_restore
    group_done PPPoE
}

pppoe_auto_no_wan_6() {
    r 'logread | sed -n "/qemu-bench: ipv6-auto/,\$p"' | grep -q 'ppp6-up.*not adding wan_6' || {
        echo "no ppp6-up skip message after switching to ipv6 auto"; return 1;
    }
    ! r 'ubus list network.interface.wan_6' >/dev/null 2>&1 || { echo "wan_6 exists"; return 1; }
}
# odhcp6c forks to run its state script (on every RA too), and the child briefly has the same
# command line: count only the processes whose parent is not an odhcp6c.
odhcp6c_pids() {
    r "for p in \$(pgrep -f 'odhcp6c .*$1\$'); do
           pp=\$(sed -n 's/^PPid:[[:space:]]*//p' /proc/\$p/status 2>/dev/null)
           [ \"\$(cat /proc/\$pp/comm 2>/dev/null)\" = odhcp6c ] || echo \$p
       done" | tr '\n' ' '
}
pppoe_one_odhcp6c() {
    local dev pids seen="" _
    dev="$(wan_ppp_device)"
    # Watch for 30 s: two clients, or ubus errors, are the fault that ppp6-up avoids.
    for _ in 1 2 3 4 5 6 7; do
        pids="$(odhcp6c_pids "$dev")"
        seen="$seen [$pids]"
        sleep 5
    done
    # One client, the same one all the time.
    if [ "$(echo "$seen" | tr -d '[]' | tr ' ' '\n' | grep . | sort -u | wc -l)" != 1 ] ||
        r 'logread | sed -n "/qemu-bench: ipv6-auto/,\$p"' | grep -q 'ubus error'; then
        r 'ps w | grep "[o]dhcp6c"; ubus call network.interface dump
           logread | sed -n "/qemu-bench: ipv6-auto/,\$p"' > "$W/odhcp6c-diag.txt" 2>&1
        echo "odhcp6c on $dev every 5 s:$seen (details: odhcp6c-diag.txt)"
        return 1
    fi
}
pppoe_mss_iperf() {
    local dev
    dev="$(wan_ppp_device)"
    [ -n "$dev" ] && [ "$(r "cat /sys/class/net/$dev/mtu")" = 1492 ] || {
        echo "PPP device $dev does not have MTU 1492"; return 1;
    }
    [ "$(r 'uci -q get firewall.@zone[1].mtu_fix')" = 1 ] || {
        echo "WAN firewall zone does not enable mtu_fix"; return 1;
    }
    r 'nft list table inet fw4 | grep -Fq "tcp option maxseg size set rt mtu"' || {
        echo "fw4 MSS clamp rule is missing"; return 1;
    }
    nsx lan iperf3 --connect-timeout 3000 -c 198.18.0.1 -t 3
}

wifi_aps_ready() {
    r 'iw dev | sed -n "/Interface phy0-ap0/,/multicast TXQ/p" | grep -q "type AP"' &&
        r 'iw dev | sed -n "/Interface phy1-ap0/,/multicast TXQ/p" | grep -q "type AP"' &&
        r 'iw dev' | grep -q 'channel 1 (2412 MHz)' &&
        r 'iw dev' | grep -q 'channel 36 (5180 MHz)'
}
wifi_config_valid() {
    r 'set -e
       test "$(uci -q get wireless.radio0.band)" = 2g
       test "$(uci -q get wireless.radio0.channel)" = 1
       test "$(uci -q get wireless.radio0.htmode)" = HT20
       test "$(uci -q get wireless.radio1.band)" = 5g
       test "$(uci -q get wireless.radio1.channel)" = 36
       test "$(uci -q get wireless.radio1.htmode)" = HE80
       test "$(uci -q get wireless.radio0.country)" = PA
       test "$(uci -q get wireless.radio1.country)" = PA
       test "$(uci -q get wireless.default_radio0.disabled)" = 0
       test "$(uci -q get wireless.default_radio1.disabled)" = 0
       test "$(uci -q get wireless.default_radio0.encryption)" = psk2+ccmp
       test "$(uci -q get wireless.default_radio1.encryption)" = sae-mixed
       uci -q get wireless.default_radio0.ssid | grep -q -- -2g-0
       uci -q get wireless.default_radio1.ssid | grep -q -- -5g-1'
}
wifi_acs_presets() {
    r 'set -e
       test "$(uci -q get wireless.radio0.channels)" = 1-11
       test "$(uci -q get wireless.radio0.acs_chan_bias)" = "1:0.6 6:0.6 11:0.6"
       uci -q get wireless.radio0.hostapd_options | grep -q acs_num_scans=2
       test "$(uci -q get wireless.radio1.acs_exclude_dfs)" = 1
       uci -q get wireless.radio1.hostapd_options | grep -q acs_num_scans=1
       uci -q get wireless.radio1.hostapd_options | grep -q min_tx_power=15
       test "$(uci -q get ax3200.defaults.acs)" = 1'
}
test_wifi_group() {
    group_start
    section "Wi-Fi defaults with mac80211_hwsim"
    r 'uci set wireless.radio0.log_level=0; uci set wireless.radio1.log_level=0
       uci set wireless.radio0.band=2g; uci set wireless.radio0.channel=1; uci set wireless.radio0.htmode=HT20
       uci set wireless.radio1.band=5g; uci set wireless.radio1.channel=36; uci set wireless.radio1.htmode=HE80
       uci -q delete wireless.default_radio0.key; uci -q delete wireless.default_radio1.key
       uci commit wireless; sh /rom/etc/uci-defaults/77_wireless' >/dev/null
    check "77_wireless supplies the AX3200 2.4/5 GHz bands, channel, mode, country, SSID and encryption" wifi_config_valid
    # The first boot saw 6 GHz radios, so the ACS presets of 99-custom-settings matched no band
    # and only set their marker. Clear the marker and run the script again with the AX3200 bands;
    # its other once-per-configuration blocks keep their own markers and stay as they are.
    r 'uci -q delete ax3200.defaults.acs; uci commit ax3200; sh /rom/etc/uci-defaults/99-custom-settings' >/dev/null
    check "99-custom-settings ACS presets for the 2.4 and 5 GHz radios" wifi_acs_presets
    r 'wifi reload >/tmp/qemu-bench-wifi-reload.log 2>&1 &' >/dev/null
    wait_for 90 wifi_aps_ready || true
    check "hostapd starts APs on both hwsim radios (2.4 GHz WPA2, 5 GHz SAE-mixed)" wifi_aps_ready
    r 'logread | grep -E "hostapd|netifd: radio[01]" | tail -n 80' | while IFS= read -r line; do
        result "INFO  hostapd: $line"
    done
    group_done Wi-Fi
}

ppp_log() { r 'logread | grep -E "pppd|pptp|l2tp|xl2tpd|netifd: (wan|Interface .wan)" | tail -n 25'; }
pptp_wan_up() { r 'ubus call network.interface.wan status' | grep -q '"address": "10\.66\.0\.'; }
pptp_wan_down() { ! pptp_wan_up; }
start_pptpd_server() {
    cat > "$W/pptpd.conf" <<EOF
localip 10.66.0.1
remoteip 10.66.0.10
connections 1
EOF
    cat > "$W/pptpd-options" <<EOF
name qemu-pptpd
require-mschap-v2
require-mppe-128
refuse-pap
refuse-chap
refuse-mschap
ms-dns 192.0.2.1
mtu 1400
mru 1400
lcp-echo-interval 5
lcp-echo-failure 3
debug
logfile $W/pptpd-pppd.log
EOF
    printf 'bench qemu-pptpd bench *\n' > /etc/ppp/chap-secrets
    nsx wan pptpd --fg --noipparam --conf "$W/pptpd.conf" --option "$W/pptpd-options" \
        --pidfile "$W/pptpd.pid" --listen 192.0.2.1 > "$W/pptpd.log" 2>&1 &
    echo "$!" > "$W/pptpd-launch.pid"
}
# The image has no PPTP; a user installs ppp-mod-pptp. ./build.sh --qemu builds it as a package,
# so install every package of the build that the image lacks: that is ppp-mod-pptp and what it
# needs (kmod-pptp, kmod-gre, kmod-mppe, its crypto modules, resolveip).
install_pptp_packages() {
    local installed file name files=()
    installed=" $(r 'apk info' | tr '\n' ' ') "
    r 'rm -rf /tmp/bench-apk; mkdir /tmp/bench-apk'
    while IFS= read -r file; do
        name="$(basename "$file" | sed -E 's/-[0-9][^-]*(-r[0-9]+)?\.apk$//')"
        case "$installed" in *" $name "*) continue ;; esac
        r "cat > /tmp/bench-apk/${file##*/}" < "$file"
        files+=("/tmp/bench-apk/${file##*/}")
    done < <(find bin/targets/armsr/armv8/packages bin/packages/aarch64_generic -name '*.apk' 2>/dev/null | sort)
    [ "${#files[@]}" -gt 0 ] || { echo "no package beyond the image in bin/; build with ./build.sh --qemu"; return 1; }
    echo "installing: ${files[*]##*/}"
    r "apk add --allow-untrusted ${files[*]}" && r 'apk info -e ppp-mod-pptp && test -f /etc/ppp/options.pptp' &&
        r '/etc/init.d/network restart' && wait_for 60 t_wan_dhcp
}
test_pptp_legacy_rejected() {
    r 'cp /etc/ppp/options.pptp /tmp/options.pptp.package
       cat > /etc/ppp/options.pptp <<"EOF"
noipdefault
noauth
nobsdcomp
nodeflate
idle 0
mppe required,no40,no56,stateless
maxfail 0
EOF
       /etc/init.d/network reload' >/dev/null
    wan_pptp_configure
    if wait_for 20 pptp_wan_up; then
        echo "tunnel unexpectedly connected with the pre-fix MPPE option syntax"; return 1
    fi
    # The failure must be the one of the old syntax, not any other.
    r 'logread | grep -E "unrecognized option .mppe."' | tail -n 2 | grep . || {
        echo "pppd did not reject the old mppe option"; ppp_log; return 1;
    }
    pptp_wan_down
}
t_pptp_up_mppe() {
    wait_for 90 pptp_wan_up || { ppp_log; return 1; }
    r 'logread | grep -i mppe | tail -n 12' | grep -Eiq 'mppe.*128|128.*mppe' || {
        echo "no MPPE-128 negotiation in router log"; ppp_log; return 1;
    }
    grep -Eiq 'mppe.*128|128.*mppe' "$W/pptpd-pppd.log" 2>/dev/null || {
        echo "no MPPE-128 negotiation in pptpd log"; tail -n 25 "$W/pptpd-pppd.log" 2>/dev/null; return 1;
    }
}
test_pptp_group() {
    group_start
    section "PPTP and MPPE"
    check "ppp-mod-pptp and its kernel modules install from the build" install_pptp_packages
    if ! r 'apk info -e ppp-mod-pptp' >/dev/null 2>&1; then
        skip "PPTP" "ppp-mod-pptp could not be installed"
        group_done PPTP
        return
    fi
    start_pptpd_server
    check "PPTP fails with the options.pptp of OpenWrt 25.12.6 (mppe required,no40,no56,stateless)" \
        test_pptp_legacy_rejected
    r 'cp /tmp/options.pptp.package /etc/ppp/options.pptp' >/dev/null
    wan_pptp_configure
    check "PPTP tunnel negotiates MPPE-128 with the fixed options" t_pptp_up_mppe
    if pptp_wan_up; then
        check "NAT over PPTP" t_nat
        check "SSH TCP/22 and TCP/80 silent on PPTP WAN (SSH answers on LAN only)" t_wan_stealth
    fi
    wan_dhcp_restore_tunnel
    group_done PPTP
}

l2tp_wan_up() { r 'ubus call network.interface.wan status' | grep -q '"address": "10\.65\.0\.'; }
l2tp_modules_loaded() { r 'grep -q "^l2tp_core " /proc/modules && grep -q "^l2tp_ppp " /proc/modules'; }
start_l2tp_server() {
    cat > "$W/xl2tpd-options" <<EOF
require-pap
refuse-chap
refuse-mschap
refuse-mschap-v2
refuse-eap
ms-dns 192.0.2.1
mtu 1400
mru 1400
lcp-echo-interval 5
lcp-echo-failure 3
debug
logfile $W/xl2tpd-pppd.log
EOF
    cat > "$W/xl2tpd.conf" <<EOF
[global]
listen-addr = 192.0.2.1
[lns default]
ip range = 10.65.0.10-10.65.0.10
local ip = 10.65.0.1
require pap = yes
refuse chap = yes
require authentication = yes
pppoptfile = $W/xl2tpd-options
EOF
    : > "$W/xl2tpd-secrets"
    printf 'bench * bench *\n' > /etc/ppp/pap-secrets
    nsx wan xl2tpd -D -c "$W/xl2tpd.conf" -s "$W/xl2tpd-secrets" \
        -p "$W/xl2tpd.pid" -C "$W/xl2tpd.ctl" > "$W/xl2tpd.log" 2>&1 &
    echo "$!" > "$W/xl2tpd-launch.pid"
}
t_l2tp_idle() {
    ! r 'pidof xl2tpd' >/dev/null 2>&1 || { echo "xl2tpd runs at DHCP idle"; return 1; }
    ! r 'grep -qE "^l2tp_(core|ppp) " /proc/modules' || { echo "L2TP module loaded at DHCP idle"; return 1; }
}
t_l2tp_up() {
    wait_for 90 l2tp_wan_up || { ppp_log; return 1; }
    r 'pidof xl2tpd' >/dev/null || { echo "on-demand xl2tpd did not start"; return 1; }
    l2tp_modules_loaded || { echo "L2TP modules did not load on demand"; r 'lsmod'; return 1; }
    r 'logread' | grep -q 'Using l2tp kernel support' || { echo "xl2tpd did not use kernel L2TP support"; return 1; }
}
test_l2tp_group() {
    group_start
    section "L2TP on demand"
    check "DHCP idle: xl2tpd is stopped and L2TP modules are absent" t_l2tp_idle
    start_l2tp_server
    wan_l2tp_configure
    check "L2TP tunnel starts xl2tpd and loads modules on demand" t_l2tp_up
    if l2tp_wan_up; then
        check "NAT over L2TP" t_nat
        check "SSH TCP/22 and TCP/80 silent on L2TP WAN (SSH answers on LAN only)" t_wan_stealth
    fi
    wan_dhcp_restore_tunnel
    info "router xl2tpd after switching WAN back to DHCP: $(r 'pidof xl2tpd || echo stopped'); commit 5fe42f254c changes boot() to idle and starts on demand, but adds no shutdown-on-DHCP behavior"
    group_done L2TP
}

# Capture the startup errors from logread in results.txt so failed init scripts are named.
report_startup_errors() {
    local output
    output="$(r 'logread' | grep -iE 'failed|error|cannot|unknown symbol' || true)"
    if [ -z "$output" ]; then
        info "logread startup errors: none"
    else
        result "INFO  logread startup errors (review each named init/service):"
        while IFS= read -r line; do [ -n "$line" ] && result "INFO  logread: $line"; done <<< "$output"
    fi
}

if [ -n "$HOOK" ]; then
    log "Sourcing hook $HOOK"
    # shellcheck source=/dev/null
    . "$HOOK"
    result "INFO  hook complete; failed checks: $FAILS, skipped: $SKIPS"
    exit "$FAILS"
fi

info "image: $(r 'sed -n "s/^DISTRIB_DESCRIPTION=.\(.*\)/\1/p" /etc/openwrt_release'), kernel $(r uname -r)"
info "board: $(r 'ubus call system board | jsonfilter -e "@.board_name" -e "@.model" | tr "\n" " "')"
info "CPU flags: $(r "sed -n 's/^Features[[:space:]]*:[[:space:]]*//p' /proc/cpuinfo | head -n 1")"
info "memory: $(r "grep -E 'MemTotal|MemAvailable' /proc/meminfo" | tr -s ' ' | tr '\n' ' ')"

section "Boot"
check "LAN virtio card is eth0" t_lan_is_eth0
check "kernel log has no Oops, BUG, panic or segfault" t_kernel_clean
check "no Unknown symbol in kernel log" t_no_unknown_symbols
check "first-boot scripts completed (/etc/uci-defaults is empty)" t_uci_defaults_done
check "enabled services have live procd instances or documented idle/one-shot behavior" t_enabled_services
report_startup_errors
if r '[ -f /rom/etc/uci-defaults/99-custom-settings ]'; then
    check "router Wi-Fi modules load without physical radios" t_wifi_modules
    check "AX3200 default settings that apply on armsr" t_custom_settings
    report_armsr_defaults
    check "zram swap is active" t_zram_active
    check "dnsmasq forwards to https-dns-proxy" t_doh_forwarding
    check "OpenWrt NTP server setting" t_ntp_setting
    if t_packet_steering_devices; then
        check "packet steering has virtio RX queues" t_packet_steering_devices
        check "packet steering default is mode 2" t_packet_steering_default
    else
        skip "packet steering devices" "armsr exposes no eth0/eth1 RX queue to configure"
    fi
else
    skip "AX3200 defaults" "--official image has no AX3200 defaults"
    skip "router Wi-Fi modules" "--official image has no AX3200 radio packages"
fi

if [ -z "$ONLY" ]; then
section "LAN services"
check "DHCP lease for a named LAN client" t_lan_dhcp
check "DNS for the router name" t_dns_router_name
check "DNS for a DHCP client's name" t_dns_dhcp_client
if r '[ -x /www/cgi-bin/luci ] || [ -x /usr/libexec/rpcd/luci ] || [ -d /www/luci-static ]'; then
    check "LuCI login page" t_luci_page
    check "LuCI accepts a login over ubus" t_luci_login
    if r 'test -e /usr/lib/lua/luci/i18n/base.ru.lmo || find /usr/share -path "*/luci/i18n/base.ru.json" -print | grep -q .'; then
        check "LuCI Russian translation" t_luci_ru
    else
        skip "LuCI Russian translation" "Russian LuCI catalogue is not installed"
    fi
else
    skip "LuCI" "the image has no LuCI"
fi
check "SSH answers on LAN" t_lan_ssh
if r 'test "$(uci -q get system.ntp.enable_server)" = 1'; then
    check "NTP server answers on LAN" t_ntp_response
else
    skip "NTP server answers" "system.ntp.enable_server is disabled"
fi

section "WAN and firewall"
check "WAN receives a DHCP address" t_wan_dhcp
check "fw4 inet table is loaded" t_fw4
check "LAN client reaches the internet-side host through NAT" t_nat
if [ "$SOURCE" = local ]; then
    check "SSH TCP/22 and TCP/80 silent on WAN (SSH answers on LAN only)" t_wan_stealth
else
    skip "AX3200 WAN stealth policy" "the official generic image rejects WAN probes; the silent-drop policy is a fork default"
fi

section "Unavailable hardware"
skip "MT7622/MT7915 radios and WED" "QEMU has virtio NICs and no AX3200 radio devices; physical radio behavior is not exercised"
skip "PPE hardware offload" "QEMU has no MediaTek PPE; the software firewall/NAT checks above remain active"
skip "MT7531 switch ports" "QEMU exposes eth0/eth1 only; lan1-lan3 and switch-port behavior are not exercised"
skip "NAND and UBI" "the armsr image boots from a combined EFI disk; NAND/UBI is not present"
skip "U-Boot environment / anti-brick check" "the armsr image uses UEFI/GRUB, not the router bootloader"
skip "LEDs and buttons" "the QEMU virt board exposes no AX3200 LEDs or buttons"
info "physical hardware checks were not run; a clean boot and the independent LAN/WAN checks show that their absence does not prevent the tested services"
fi

if [ "$SOURCE" = local ]; then
    if group_selected pppoe; then test_pppoe_group; fi
    if group_selected wifi; then test_wifi_group; fi
    if group_selected pptp; then test_pptp_group; fi
    if group_selected l2tp; then test_l2tp_group; fi
else
    skip "function groups" "they test the fork's packages and defaults, which the official image lacks"
fi

section "Boot log summary"
check "no kernel Oops, BUG, panic or segfault after the network checks" t_kernel_clean
check "no Unknown symbol after Wi-Fi module load" t_no_unknown_symbols
info "whole-run duration: $(( ($(date +%s) - RUN_START) / 60 )) min"
result "INFO  failed: $FAILS; skipped: $SKIPS"

if [ "$SHELL_AFTER" = 1 ]; then
    log "Opening the LAN namespace shell; exit it to clean up the bench."
    nsenter --net="/proc/$(cat "$W/ns-lan.pid")/ns/net" -- bash -il
fi

exit "$FAILS"
