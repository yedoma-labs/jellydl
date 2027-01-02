#!/usr/bin/env bash
# Watchdog for jellydl-daemon: keeps the daemon alive without any service
# manager. Probes the Unix socket with `jellydl ask ping` (bounded by a
# timeout) and (re)starts `jellydl-daemon` whenever it is not answering.
# Pending jobs are persisted in $dir/jobs and partial files resume via HTTP
# Range, so a restart loses nothing but completed job history.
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
# Consecutive failed probes before a present-but-unresponsive daemon is
# killed and restarted (guards against a wedged process).
STUCK_LIMIT=5

log() { printf '%s watchdog: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$CONFIG_DIR/watchdog.log"; }

# One bounded probe. `jellydl ask ping` itself has a 5 s deadline, but a
# missing or wedged binary must not hang the loop either.
probe() {
    if [ ! -x "$JELLYDL" ]; then return 1; fi
    if command -v timeout >/dev/null 2>&1; then
        timeout 6 "$JELLYDL" ask ping >/dev/null 2>&1
    else
        "$JELLYDL" ask ping >/dev/null 2>&1
    fi
}

daemon_running() { pgrep -x jellydl-daemon >/dev/null 2>&1; }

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
        if probe; then return 0; fi
        sleep 2
    done
    return 1
}

mkdir -p "$CONFIG_DIR"
log "watchdog started (interval ${INTERVAL}s, daemon $DAEMON, client $JELLYDL)"
if [ ! -x "$JELLYDL" ] || [ ! -x "$DAEMON" ]; then
    log "missing binary (jellydl=$JELLYDL, jellydl-daemon=$DAEMON); exiting instead of looping uselessly"
    exit 1
fi
stuck=0
while true; do
    if probe; then
        stuck=0
    elif ! daemon_running; then
        log "daemon not running, starting it"
        start_daemon || true
        if wait_up; then stuck=0; else stuck=1; fi
    else
        stuck=$((stuck + 1))
        if [ "$stuck" -ge "$STUCK_LIMIT" ]; then
            log "daemon present but unresponsive for ${STUCK_LIMIT} probes, killing and restarting"
            pkill -x jellydl-daemon 2>/dev/null || true
            sleep 2
            start_daemon || true
            if wait_up; then stuck=0; else stuck=1; fi
        else
            log "daemon present but not answering (probe $stuck/$STUCK_LIMIT); leaving it alone"
        fi
    fi
    sleep "$INTERVAL"
done
