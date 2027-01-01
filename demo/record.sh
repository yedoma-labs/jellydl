#!/usr/bin/env bash
# Rebuilds the demo: builds jellydl, starts the mock server, records docs/demo.gif with VHS, stops the server.
# Needs: blood, vhs (brew install vhs), python3. Run from anywhere.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
port=8096
trap 'kill "${server:-}" 2>/dev/null || true; rm -rf "$work"' EXIT

cd "$root"
blood build jellydl.main -o "$work/bin/jellydl"
python3 demo/mock_jellyfin.py "$port" &
server=$!
sleep 1

export PATH="$work/bin:$PATH"
export HOME="$work/home"
export JELLYDL_PASSWORD=demo
mkdir -p "$HOME"
vhs demo/demo.tape
echo "wrote $root/docs/demo.gif"
