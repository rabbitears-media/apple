#!/usr/bin/env bash
# Fails when the requests the action queue may send, as openapi.yaml
# declares them, no longer hash to ActionQueue.replayFingerprint: a server
# at replayVersion would then replay a queued request differently. Also
# fails when replayVersion is newer than the spec, and checks that the
# fingerprint moves with a request's shape and not with its prose.
# Usage: test-replay-version.sh [<spec>], openapi.yaml by default.
set -euo pipefail
cd "$(dirname "$0")/.."

spec="${1:-../openapi.yaml}"
source=sources/kit/ActionQueue.swift
fingerprint() { swift run --quiet --package-path tools -c release replay-fingerprint "$1"; }
constant() { sed -nE "s/^ *static let $1 = \"([^\"]+)\"$/\\1/p" "$source"; }

replay="$(constant replayVersion)"
committed="$(constant replayFingerprint)"
version="$(sed -nE '/^info:/,/^[a-z]/s/^  version: (.+)$/\1/p' "$spec")"
[ -n "$replay" ] && [ -n "$committed" ] && [ -n "$version" ] || {
    echo "could not read replayVersion, replayFingerprint or the spec's version" >&2
    exit 1
}

status=0
newest="$(printf '%s\n%s\n' "$replay" "$version" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)"
if [ "$newest" != "$version" ]; then
    echo "ActionQueue.replayVersion $replay is newer than the spec's $version" >&2
    status=1
fi

actual="$(fingerprint "$spec")"
if [ "$actual" != "$committed" ]; then
    cat >&2 <<EOF
A request the action queue may send changed shape in $spec, so a server
at ActionQueue.replayVersion ($replay) would replay it differently. In
$source set replayVersion to "$version" and replayFingerprint to
"$actual".
EOF
    status=1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# Prose of a replayed request's body schema, then its shape.
perl -0pe 's/(\n    WatchStateInput:\n(?:      .*\n)*?        positionMs: .* description: )[^}]*/$1Reworded. /' "$spec" >"$tmp/prose.yaml"
perl -0pe 's/(\n    WatchStateInput:\n      type: object\n)/$1      maxProperties: 9\n/' "$spec" >"$tmp/shape.yaml"
if cmp -s "$spec" "$tmp/prose.yaml" || cmp -s "$spec" "$tmp/shape.yaml"; then
    echo "WatchStateInput is not where this test edits it in $spec" >&2
    status=1
elif [ "$(fingerprint "$tmp/prose.yaml")" != "$actual" ]; then
    echo "replay-fingerprint changed with prose alone" >&2
    status=1
elif [ "$(fingerprint "$tmp/shape.yaml")" = "$actual" ]; then
    echo "replay-fingerprint did not change with a request body's shape" >&2
    status=1
fi
exit "$status"
