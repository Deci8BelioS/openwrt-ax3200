#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
repo=Deci8BelioS/xqled
stage=$(mktemp -d "$PWD/.xqled-sync.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT

status=$(curl --silent --show-error --location --retry 2 --max-time 60 \
    --output "$stage/release.json" --write-out '%{http_code}' \
    "https://api.github.com/repos/$repo/releases/latest")
case "$status" in
    200)
        tag=$(python3 -c 'import json, sys; print(json.load(sys.stdin)["tag_name"])' < "$stage/release.json")
        git check-ref-format "refs/tags/$tag"
        ref="refs/tags/$tag"
        ;;
    404)
        # The standalone repository may not have published its first stable release yet.
        tag=bootstrap
        ref=810ce925287e0295448e2b5fc80abd42f6419c7a
        echo "No stable xqled release found. Using initial standalone commit $ref."
        ;;
    *)
        echo "Could not resolve the latest xqled release (GitHub HTTP $status)." >&2
        exit 1
        ;;
esac

git -C "$stage" init --quiet
git -C "$stage" fetch --quiet --depth=1 "https://github.com/$repo.git" "$ref"
commit=$(git -C "$stage" rev-parse 'FETCH_HEAD^{commit}')
mkdir "$stage/source"
git -C "$stage" archive "$commit" package/xqled package/luci-app-xqled |
    tar -xf - -C "$stage/source"

packages="$stage/source/package"
test -s "$packages/xqled/Makefile"
test -s "$packages/luci-app-xqled/Makefile"
for script in 98-xqled-drop-stock-wan-led 90-xqled-monitor xqled.init xqled-monitor xqled.rpc; do
    sh -n "$packages/xqled/files/$script"
done

# Replace both package trees only after fetching and validating the new source.
for package in xqled luci-app-xqled; do
    rm -rf -- "package/ax3200/$package"
    mv "$packages/$package" package/ax3200/
done
printf 'repository=%s\nrelease=%s\ncommit=%s\n' "$repo" "$tag" "$commit" > .xqled-source
cat .xqled-source
