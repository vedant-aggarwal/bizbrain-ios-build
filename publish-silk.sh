#!/bin/bash
# Encrypts the phone apps (ios/, android/ and web/ of a bizbrain-rs commit) and the
# made-up shop its checks run on into src.bin, and pushes it to the silk branch.
# Usage: publish-silk.sh <bizbrain-rs checkout> <ref> <made-up shop folder>
set -euo pipefail
repo=$1; ref=$2; shop=$3; here=$(cd "$(dirname "$0")" && pwd)
[ "$(git -C "$here" branch --show-current)" = silk ] || { echo "not on the silk branch"; exit 1; }
sha=$(git -C "$repo" rev-parse --short "$ref"); tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
git -C "$repo" -c core.autocrlf=false archive --format=tar "$ref" ios web android | tar -xf - -C "$tmp"
mkdir "$tmp/shop" && cp -r "$shop"/. "$tmp/shop/"
tar -czf - -C "$tmp" . | SRC_KEY="$(cat "$HOME/.bizbrain-signing/ios-src.key")" openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -salt -pass env:SRC_KEY -out "$here/src.bin"
echo "bizbrain-rs $sha (ios)" > "$here/build.txt"
cd "$here" && git add -A && git commit -qm "Build bizbrain-rs $sha (ios)" && git push -q origin HEAD:silk
echo "pushed $sha ($(du -h src.bin | cut -f1))"
