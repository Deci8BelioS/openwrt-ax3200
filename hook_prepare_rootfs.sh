#!/bin/sh
# Called by OpenWrt prepare_rootfs before image creation.
set -eu
root="$1"
top="$2"
apk="$top/staging_dir/host/bin/apk"
[ -f "$root/etc/apk/world" ]
cmp "$top/files/etc/apk/keys/xqled.pem" "$root/etc/apk/keys/xqled.pem"
manifest="$(mktemp)"
trap 'rm -f "$manifest"' EXIT HUP INT TERM
"$apk" --root "$root" --no-network --repositories-file /dev/null \
    list --quiet --manifest > "$manifest"
python3 "$top/vanilla/protect-packages.py" --root "$root" --manifest "$manifest"
# Verify the installed set satisfies the constraints without networking or changes.
"$apk" --root "$root" --no-network --repositories-file /dev/null add --simulate
