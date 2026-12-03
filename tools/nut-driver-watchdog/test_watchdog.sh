#!/bin/sh
# Offline tests for nut-driver-watchdog.sh with fake upsc and launchctl.
# Run: sh tools/nut-driver-watchdog/test_watchdog.sh
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$HERE/nut-driver-watchdog.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

FAKE_UPSC="$WORK/upsc"
FAKE_LAUNCHCTL="$WORK/launchctl"
CALLS="$WORK/kickstart_calls"
MODE_FILE="$WORK/mode"

cat > "$FAKE_UPSC" <<EOF
#!/bin/sh
case "\$(cat "$MODE_FILE")" in
  ok)        echo "OL"; exit 0 ;;
  stale)     echo "Error: Data stale" >&2; exit 1 ;;
  noconn)    echo "Error: Driver not connected" >&2; exit 1 ;;
  upsd_down) echo "Error: Connection failure: Connection refused" >&2; exit 1 ;;
esac
EOF
cat > "$FAKE_LAUNCHCTL" <<EOF
#!/bin/sh
echo "\$*" >> "$CALLS"
exit 0
EOF
chmod +x "$FAKE_UPSC" "$FAKE_LAUNCHCTL"

failures=0
run() {
    LAUNCHCTL="$FAKE_LAUNCHCTL" sh "$SCRIPT" -u test@localhost -l com.example.nut-driver \
        -c "$FAKE_UPSC" -s "$WORK/state" -n 2 -m "$1" 2>/dev/null
}
calls() { if [ -f "$CALLS" ]; then wc -l < "$CALLS" | tr -d ' '; else echo 0; fi; }
check() {
    if [ "$2" = "$3" ]; then echo "ok   - $1"; else echo "FAIL - $1 (expected $3, got $2)"; failures=$((failures + 1)); fi
}

echo ok > "$MODE_FILE"; run 300
check "healthy: no restart" "$(calls)" 0

echo stale > "$MODE_FILE"; run 300
check "first stale: waits for threshold" "$(calls)" 0
run 300
check "second stale: restarts driver" "$(calls)" 1
check "restart uses kickstart -k on system label" "$(cat "$CALLS")" "kickstart -k system/com.example.nut-driver"

run 300; run 300
check "rate limit: no second restart within interval" "$(calls)" 1

run 0
check "after interval: restarts again" "$(calls)" 2

echo upsd_down > "$MODE_FILE"; run 0; run 0; run 0
check "upsd down: driver not touched" "$(calls)" 2

echo noconn > "$MODE_FILE"; run 0; run 0
check "driver not connected: restarts" "$(calls)" 3

echo ok > "$MODE_FILE"; run 0
check "recovery resets counter" "$(cat "$WORK/state/fail_count")" 0

LAUNCHCTL="$FAKE_LAUNCHCTL" sh "$SCRIPT" -u test@localhost -l 'bad;label' -c "$FAKE_UPSC" -s "$WORK/state" 2>/dev/null
check "invalid label rejected" "$?" 64

if [ "$failures" -eq 0 ]; then echo "all tests passed"; else echo "$failures test(s) failed"; exit 1; fi
