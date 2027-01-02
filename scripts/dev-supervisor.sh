#!/bin/sh
# Dev hot-reload supervisor for the jellydl daemon.
#
# Watches the workspace sources; on any change it rebuilds jellydl-daemon,
# asks the running daemon to shut down, and starts the new binary. Pending
# download jobs survive the restart (they are persisted under the config
# dir), finished files are skipped via the ledger, and partial files resume
# through HTTP Range, so a reload mid-download loses nothing.
#
# Usage: scripts/dev-supervisor.sh [--port N] [--bin DIR]
#   --port N   JELLYDL_HTTP_PORT for the daemon (default: 8765)
#   --bin DIR  directory to build the daemon binary into (default: .)
#
# Requires: blood on PATH, a built ./jellydl (for `jellydl ask shutdown`).

set -eu

PORT=8765
BINDIR=.
while [ $# -gt 0 ]; do
    case "$1" in
        --port) PORT="$2"; shift 2 ;;
        --bin)  BINDIR="$2"; shift 2 ;;
        *) echo "usage: $0 [--port N] [--bin DIR]" >&2; exit 2 ;;
    esac
done

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"
mkdir -p "$BINDIR"
BIN="$BINDIR/jellydl-daemon"
SOCK="${XDG_CONFIG_HOME:-$HOME/.config}/jellydl/daemon.sock"
export JELLYDL_HTTP_PORT="$PORT"

build() {
    echo "[supervisor] building $BIN ..."
    if blood build jellydl.daemon.main -o "$BIN"; then
        echo "[supervisor] build ok"
    else
        echo "[supervisor] build failed, keeping current daemon" >&2
        return 1
    fi
}

start() {
    "$BIN" >/tmp/jellydl-daemon.log 2>&1 &
    DAEMON_PID=$!
    echo "[supervisor] daemon started (pid $DAEMON_PID, http://127.0.0.1:$PORT/)"
}

stop() {
    # Ask politely first; fall back to killing the child we started.
    if [ -x ./jellydl ] && ./jellydl ask shutdown >/dev/null 2>&1; then
        wait "$DAEMON_PID" 2>/dev/null || true
    else
        kill "$DAEMON_PID" 2>/dev/null || true
        wait "$DAEMON_PID" 2>/dev/null || true
    fi
    rm -f "$SOCK"
}

trap 'stop; exit 0' INT TERM

build || exit 1
start

# Fingerprint of every source that feeds the daemon build.
fingerprint() {
    find core daemon daemon_client cli tui mcp -name '*.blood' -type f -exec stat -c '%Y %n' {} + 2>/dev/null | sort | md5sum | cut -d' ' -f1
}

LAST=$(fingerprint)
echo "[supervisor] watching sources; Ctrl-C to stop"
while :; do
    sleep 1
    NOW=$(fingerprint)
    if [ "$NOW" != "$LAST" ]; then
        LAST="$NOW"
        if build; then
            stop
            start
        fi
    fi
done
