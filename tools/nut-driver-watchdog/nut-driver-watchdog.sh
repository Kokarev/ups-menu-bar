#!/bin/sh
# nut-driver-watchdog — restart a stuck NUT driver service on macOS.
#
# Meant to run as root from a LaunchDaemon once a minute. It asks NUT for
# ups.status. When upsd answers "Data stale" or "Driver not connected" for
# FAILS consecutive runs, it restarts the driver's launchd service with
# `launchctl kickstart -k`, at most once per MIN_INTERVAL seconds.
#
# Any other failure (for example upsd itself not answering) is only logged:
# restarting the driver cannot fix it.
#
# This tool is optional and separate from the UPS Menu Bar app, which never
# changes NUT or driver services itself.

set -u

UPS="${UPS:-}"
LABEL="${LABEL:-}"
UPSC="${UPSC:-}"
FAILS="${FAILS:-2}"
MIN_INTERVAL="${MIN_INTERVAL:-300}"
STATE_DIR="${STATE_DIR:-/var/db/nut-driver-watchdog}"
LAUNCHCTL="${LAUNCHCTL:-/bin/launchctl}"
LOGGER_TAG="nut-driver-watchdog"

usage() {
    cat <<'EOF'
Usage: nut-driver-watchdog.sh -u UPS@HOST[:PORT] -l LAUNCHD_LABEL [options]

  -u UPS       NUT UPS identifier, e.g. myups@127.0.0.1
  -l LABEL     launchd label of the NUT driver service (system domain)
  -c PATH      upsc executable (default: first of the standard Homebrew/MacPorts paths)
  -n N         consecutive bad checks before a restart (default 2)
  -m SECONDS   minimum time between restarts (default 300)
  -s DIR       state directory (default /var/db/nut-driver-watchdog)
EOF
}

while getopts "u:l:c:n:m:s:h" opt; do
    case "$opt" in
        u) UPS="$OPTARG" ;;
        l) LABEL="$OPTARG" ;;
        c) UPSC="$OPTARG" ;;
        n) FAILS="$OPTARG" ;;
        m) MIN_INTERVAL="$OPTARG" ;;
        s) STATE_DIR="$OPTARG" ;;
        h) usage; exit 0 ;;
        *) usage >&2; exit 64 ;;
    esac
done

log() {
    # Log to the unified log and to stderr (captured by launchd if configured).
    if command -v logger >/dev/null 2>&1; then
        logger -t "$LOGGER_TAG" -- "$*"
    fi
    printf '%s %s: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$LOGGER_TAG" "$*" >&2
}

is_uint() {
    case "$1" in
        ''|*[!0-9]*) return 1 ;;
        *) return 0 ;;
    esac
}

if [ -z "$UPS" ] || [ -z "$LABEL" ]; then
    usage >&2
    exit 64
fi
case "$LABEL" in
    *[!A-Za-z0-9._-]*) log "invalid launchd label: $LABEL"; exit 64 ;;
esac
if ! is_uint "$FAILS" || [ "$FAILS" -lt 1 ] || ! is_uint "$MIN_INTERVAL"; then
    log "invalid -n or -m value"
    exit 64
fi

if [ -z "$UPSC" ]; then
    for candidate in /opt/homebrew/bin/upsc /opt/homebrew/opt/nut/bin/upsc \
                     /usr/local/bin/upsc /opt/local/bin/upsc; do
        if [ -x "$candidate" ]; then
            UPSC="$candidate"
            break
        fi
    done
fi
if [ -z "$UPSC" ] || [ ! -x "$UPSC" ]; then
    log "upsc not found or not executable: ${UPSC:-<none>}"
    exit 69
fi

if ! mkdir -p "$STATE_DIR" 2>/dev/null; then
    log "cannot create state directory $STATE_DIR"
    exit 73
fi
COUNT_FILE="$STATE_DIR/fail_count"
LAST_FILE="$STATE_DIR/last_restart"

read_number() {
    value=$(cat "$1" 2>/dev/null || true)
    if is_uint "$value"; then printf '%s' "$value"; else printf '0'; fi
}

output=$("$UPSC" "$UPS" ups.status 2>&1)
rc=$?

if [ "$rc" -eq 0 ]; then
    previous=$(read_number "$COUNT_FILE")
    if [ "$previous" -gt 0 ]; then
        log "$UPS healthy again (status: $output)"
    fi
    printf '0' > "$COUNT_FILE"
    exit 0
fi

case "$output" in
    *"Data stale"*|*"Driver not connected"*)
        ;;
    *)
        # Not a driver symptom (e.g. upsd down, unknown UPS): do not touch the driver.
        log "$UPS check failed, not a driver symptom, no action: $output"
        printf '0' > "$COUNT_FILE"
        exit 0
        ;;
esac

count=$(( $(read_number "$COUNT_FILE") + 1 ))
printf '%s' "$count" > "$COUNT_FILE"
log "$UPS driver symptom ($count/$FAILS): $output"

if [ "$count" -lt "$FAILS" ]; then
    exit 0
fi

now=$(date +%s)
last=$(read_number "$LAST_FILE")
if [ $(( now - last )) -lt "$MIN_INTERVAL" ]; then
    log "restart of $LABEL skipped: last restart $(( now - last ))s ago (< ${MIN_INTERVAL}s)"
    exit 0
fi

log "restarting driver service system/$LABEL"
if "$LAUNCHCTL" kickstart -k "system/$LABEL"; then
    printf '%s' "$now" > "$LAST_FILE"
    printf '0' > "$COUNT_FILE"
    log "driver service system/$LABEL restarted"
    exit 0
fi
log "launchctl kickstart failed for system/$LABEL"
exit 70
