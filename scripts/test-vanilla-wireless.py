#!/usr/bin/env python3
"""Exercise the Wi-Fi defaults with isolated paths and fake UCI; no router access."""
import os
import subprocess
import tempfile
from pathlib import Path

source = Path("package/base-files/files/etc/uci-defaults/77_wireless").read_text()
key = "0123456789abcdef01234567"

def run_case(fresh, entropy_ok=True, configured=False, one_radio=False):
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        marker = root / "fresh"
        if fresh:
            marker.touch()
        wireless = root / "wireless"
        wireless.touch()
        log = root / "uci.log"
        script = source.replace(". /lib/functions.sh", ":").replace(". /lib/functions/system.sh", ":")
        script = script.replace("/tmp/vanilla-fresh-config", str(marker))
        script = script.replace("/etc/config/wireless", str(wireless))
        script = script.replace("[ -x /sbin/wifi ] && /sbin/wifi config", ":")
        for token, value in {"%ENABLE%":"y", "%SSID%":"", "%COUNTRY%":"ES", "%ENCRYPTION%":"psk2+ccmp"}.items():
            script = script.replace(token, value)
        mocks = r'''
uci() {
    [ "$1" != "-q" ] || shift
    case "$1" in
        get)
            case "$2" in
                ax3200.defaults.applied) return 1 ;;
                wireless.radio1.type) [ "$ONE_RADIO" = 0 ] || return 1; echo mac80211 ;;
                wireless.radio*.type) echo mac80211 ;;
                wireless.radio0.band) echo 2g ;;
                wireless.radio1.band) echo 5g ;;
                wireless.default_radio[01]) echo wifi-iface ;;
                wireless.default_radio0.device) echo radio0 ;;
                wireless.default_radio1.device) echo radio1 ;;
                wireless.default_radio*.mode) echo ap ;;
                wireless.default_radio*.disabled) echo 1 ;;
                wireless.default_radio*.ssid) if [ "$CONFIGURED" = 1 ]; then echo Existing; else echo OpenWrt; fi ;;
                wireless.default_radio*.encryption) echo none ;;
                wireless.default_radio*.key) return 1 ;;
                *) return 1 ;;
            esac ;;
        set|commit|revert) printf '%s\n' "$*" >> "$LOG" ;;
        *) return 1 ;;
    esac
}
board_name() { echo xiaomi,redmi-router-ax6s; }
get_mac_label() { echo 00:11:22:33:44:55; }
hexdump() { [ "$ENTROPY_OK" = 1 ] || return 1; printf '%s' "$TEST_KEY"; }
'''
        env = dict(os.environ, LOG=str(log), TEST_KEY=key, ENTROPY_OK=str(int(entropy_ok)),
                   CONFIGURED=str(int(configured)), ONE_RADIO=str(int(one_radio)))
        result = subprocess.run(["bash", "-c", mocks + "\n" + script],
                                env=env, capture_output=True, text=True, timeout=10)
        lines = log.read_text().splitlines() if log.exists() else []
        assert key not in result.stdout + result.stderr, "Key leaked to output"
        return result.returncode, lines

status, changes = run_case(False)
assert status == 0 and not changes, "Restored configuration must not be changed"

status, changes = run_case(True, configured=True)
assert status == 0 and not any(line.startswith("set ") for line in changes), "Existing SSID must not be changed"

status, changes = run_case(True, entropy_ok=False)
assert status != 0 and not changes, "Entropy failure must not enable an AP"

for one_radio in (False, True):
    status, changes = run_case(True, one_radio=one_radio)
    assert status == 0, "Fresh initialization failed"
    for radio, encryption in [(0, "psk2+ccmp"), (1, "sae-mixed")][:1 if one_radio else 2]:
        prefix = f"set wireless.default_radio{radio}."
        assert changes.index(prefix + "key=" + key) < changes.index(prefix + "disabled=0")
        assert changes.index(prefix + "encryption=" + encryption) < changes.index(prefix + "disabled=0")
        assert f"set wireless.radio{radio}.country=ES" in changes
    if one_radio:
        assert not any(line.startswith("set wireless.radio1.") for line in changes)
print("Wi-Fi defaults: fresh, restored, custom SSID, entropy failure and single radio checks passed.")
