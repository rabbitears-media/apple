#!/usr/bin/env bash
# Makes build/license-plist/license-plist, the tool open-source.py runs to
# list the open-source packages an app ships: LicensePlist at LICENSE_PLIST_VERSION,
# checked against its published digest. Remade only when the pin changes.
set -euo pipefail
cd "$(dirname "$0")/../.."

LICENSE_PLIST_VERSION=3.28.3
LICENSE_PLIST_SHA256=5b5be263636889415b0dceca736f9ca8cf8f3ed23f80ed675a52c7ddd4842f06
LICENSE_PLIST_URL=https://github.com/mono0926/LicensePlist/releases/download/$LICENSE_PLIST_VERSION/license-plist.zip

dir=build/license-plist
pin="$LICENSE_PLIST_VERSION $LICENSE_PLIST_SHA256"
[ "$(cat "$dir/.pin" 2>/dev/null)" != "$pin" ] || exit 0

mkdir -p build
tmp="$(mktemp -d build/license-plist.XXXXXX)"
trap 'rm -rf "$tmp"' EXIT
curl --fail --silent --show-error --location --output "$tmp/license-plist.zip" "$LICENSE_PLIST_URL"
echo "$LICENSE_PLIST_SHA256  $tmp/license-plist.zip" | shasum -a 256 --check --status ||
    { echo "error: $LICENSE_PLIST_URL does not match LICENSE_PLIST_SHA256" >&2; exit 1; }
unzip -q "$tmp/license-plist.zip" license-plist -d "$tmp"
echo "$pin" >"$tmp/.pin"
rm -f "$tmp/license-plist.zip"
rm -rf "$dir"
mv "$tmp" "$dir"
trap - EXIT
