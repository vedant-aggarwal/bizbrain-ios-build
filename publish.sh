#!/bin/bash
# Encrypts the phone app (crates/app of a bizbrain-rs commit) into src.bin and
# pushes it here. Usage: publish.sh <bizbrain-rs checkout> <ref>
set -euo pipefail
repo=$1; ref=$2; here=$(cd "$(dirname "$0")" && pwd)
sha=$(git -C "$repo" rev-parse --short "$ref")
git -C "$repo" -c core.autocrlf=false archive --format=tar "$ref:crates/app" | gzip -9 | \
  SRC_KEY="$(cat "$HOME/.bizbrain-signing/ios-src.key")" openssl enc -aes-256-cbc -pbkdf2 -iter 200000 -salt -pass env:SRC_KEY -out "$here/src.bin"
echo "bizbrain-rs $sha (crates/app)" > "$here/build.txt"
cd "$here" && git add -A && git commit -qm "Build bizbrain-rs $sha" && git push -q origin HEAD:main
echo "pushed $sha ($(du -h src.bin | cut -f1))"
