#!/usr/bin/env bash
# Watchdog for jellydl-daemon: keeps the daemon alive without any service
# manager. Probes the Unix socket with `jellydl ask ping` and (re)starts
# `jellydl-daemon` whenever it is not answering. Pending jobs are persisted
# in $dir/jobs and partial files resume via HTTP Range, so a restart loses
# nothing but completed job history.
#
# Usage: scripts/jellydl-watchdog.sh [interval-seconds] [jellydl-daemon path]
# Run it in the background (nohup scripts/jellydl-watchdog.sh >>"$HOME/.config/jellydl/watchdog.log" 2>&1 &)
# or under launchd/systemd; for an always-on setup prefer the service units
# in scripts/systemd/ and scripts/launchd/.
set -u
INTERVAL="${1:-15}"
DAEMON="${2:-$(command -v jellydl-daemon || echo "$HOME/.local/bin/jellydl-daemon")}"
JELLYDL="${JELLYDL:-$(command -v jellydl || echo "$HOME/.local/bin/jellydl")}"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/jellydl"

log() { printf '%s watchdog: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$CONFIG_DIR/watchdog.log"; }

start_daemon() {
    if [ ! -x "$DAEMON" ]; then
        log "jellydl-daemon not found or not executable: $DAEMON"
        return 1
    fi
    nohup "$DAEMON" >> "$CONFIG_DIR/daemon.log" 2>&1 &
    log "started jellydl-daemon (pid $!)"
}

# Wait until the daemon answers on the socket (bounded, so a stuck start is
# retried instead of waited on forever).
wait_up() {
    local i
    for i in 1 2 3 4 5 6 7 8 9 10; do
        if "$JELLYDL" ask ping >/dev/null 2>&1; then return 0; fi
        sleep 2
    done
    return 1
}

mkdir -p "$CONFIG_DIR"
log "watchdog started (interval ${INTERVAL}s, daemon $DAEMON)"
while true; do
    if ! "$JELLYDL" ask ping >/dev/null 2>&1; then
        if pgrep -x jellydl-daemon >/dev/null 2>&1; then
            # A process exists but is not answering yet (starting up, or
            # stuck); do not pile a second instance on top of it.
            log "daemon process present but not answering; leaving it alone"
        else
            log "daemon not running, starting it"
            start_daemon || true
            wait_up || log "daemon did not come up within 20s"
        fi
    fi
    sleep "$INTERVAL"
done
