#!/bin/sh
# rc-progress-smoke.sh — exercise PR-5 emit helper + milestones + watchdog (no reboot).

set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
WORKDIR=$(mktemp -d /tmp/bootsplash-rcprog.XXXXXX)
FIFO="$WORKDIR/f.fifo"
LOG="$WORKDIR/log"
CLIENT="$ROOT/src/client/bootsplash-client"
EMIT="$ROOT/tools/bootsplash-emit.sh"
WATCHDOG="$ROOT/tools/bootsplash-rc-watchdog.sh"
SINK="$ROOT/tools/fifo-log-sink.sh"

cleanup() {
	if [ -n "${SPID:-}" ]; then
		kill "$SPID" 2>/dev/null || true
		wait "$SPID" 2>/dev/null || true
	fi
	rm -rf "$WORKDIR"
}
trap cleanup EXIT INT TERM

fail() {
	echo "FAIL: $*" >&2
	exit 1
}

[ -x "$CLIENT" ] || fail "missing bootsplash-client"
[ -x "$EMIT" ] || fail "missing bootsplash-emit.sh"
[ -x "$WATCHDOG" ] || fail "missing bootsplash-rc-watchdog.sh"
[ -x "$SINK" ] || fail "missing fifo-log-sink.sh"

echo "smoke: workdir=$WORKDIR"
mkfifo -m 0600 "$FIFO"
"$SINK" -f "$FIFO" -o "$LOG" &
SPID=$!
i=0
while [ "$i" -lt 50 ]; do
	kill -0 "$SPID" 2>/dev/null || break
	i=$((i + 1))
	sleep 0.05
done

# --- emit helper round-trip (PR-5 + PR-8 ladder) ---
"$EMIT" -f "$FIFO" -c "$CLIENT" MSG "filesystems ready"
"$EMIT" -f "$FIFO" -c "$CLIENT" PROGRESS 20
"$EMIT" -f "$FIFO" -c "$CLIENT" MSG "devd ready"
"$EMIT" -f "$FIFO" -c "$CLIENT" PROGRESS 30
"$EMIT" -f "$FIFO" -c "$CLIENT" MSG "networking ready"
"$EMIT" -f "$FIFO" -c "$CLIENT" PROGRESS 40
"$EMIT" -f "$FIFO" -c "$CLIENT" MSG "dbus ready"
"$EMIT" -f "$FIFO" -c "$CLIENT" PROGRESS 60
"$EMIT" -f "$FIFO" -c "$CLIENT" MSG "seatd ready"
"$EMIT" -f "$FIFO" -c "$CLIENT" PROGRESS 80
"$EMIT" -f "$FIFO" -c "$CLIENT" MSG "boot milestones done"
"$EMIT" -f "$FIFO" -c "$CLIENT" PROGRESS 100
"$EMIT" -f "$FIFO" -c "$CLIENT" QUIT

wait "$SPID" || true
SPID=""

grep -q 'RX MSG filesystems ready' "$LOG" || fail "missing fs MSG"
grep -q 'RX PROGRESS 20' "$LOG" || fail "missing PROGRESS 20"
grep -q 'RX MSG devd ready' "$LOG" || fail "missing devd MSG"
grep -q 'RX PROGRESS 30' "$LOG" || fail "missing PROGRESS 30"
grep -q 'RX MSG networking ready' "$LOG" || fail "missing net MSG"
grep -q 'RX PROGRESS 40' "$LOG" || fail "missing PROGRESS 40"
grep -q 'RX MSG dbus ready' "$LOG" || fail "missing dbus MSG"
grep -q 'RX PROGRESS 60' "$LOG" || fail "missing PROGRESS 60"
grep -q 'RX MSG seatd ready' "$LOG" || fail "missing seatd MSG"
grep -q 'RX PROGRESS 80' "$LOG" || fail "missing PROGRESS 80"
grep -q 'RX PROGRESS 100' "$LOG" || fail "missing PROGRESS 100"
grep -q 'RX QUIT' "$LOG" || fail "missing QUIT from milestones"

# --- watchdog short timeout ---
LOG2="$WORKDIR/log2"
FIFO2="$WORKDIR/f2.fifo"
mkfifo -m 0600 "$FIFO2"
"$SINK" -f "$FIFO2" -o "$LOG2" &
SPID=$!
i=0
while [ "$i" -lt 50 ]; do
	kill -0 "$SPID" 2>/dev/null || break
	i=$((i + 1))
	sleep 0.05
done

"$WATCHDOG" -f "$FIFO2" -t 5 -c "$CLIENT" &
WPID=$!
wait "$WPID" || true
wait "$SPID" || true
SPID=""

grep -q 'RX MSG rc-progress watchdog timeout' "$LOG2" || fail "watchdog MSG missing"
grep -q 'RX QUIT' "$LOG2" || fail "watchdog QUIT missing"

# --- milestone scripts exist and are ordered relative to each other ---
for m in bootsplash_m_net bootsplash_m_dbus bootsplash_m_seatd bootsplash_m_done; do
	[ -x "$ROOT/rc.d/$m" ] || fail "missing rc.d/$m"
done

# Keyword headers must declare the milestone chain (rcorder needs full system
# graph for a clean exit; here we only assert PROVIDE/REQUIRE text).
grep -q 'PROVIDE: bootsplash_m_net' "$ROOT/rc.d/bootsplash_m_net" || fail "m_net PROVIDE"
grep -q 'REQUIRE:.*NETWORKING' "$ROOT/rc.d/bootsplash_m_net" || fail "m_net REQUIRE NETWORKING"
grep -q 'REQUIRE:.*bootsplash_m_net' "$ROOT/rc.d/bootsplash_m_dbus" || fail "m_dbus chain"
grep -q 'REQUIRE:.*bootsplash_m_dbus' "$ROOT/rc.d/bootsplash_m_seatd" || fail "m_seatd chain"
grep -q 'REQUIRE:.*bootsplash_m_seatd' "$ROOT/rc.d/bootsplash_m_done" || fail "m_done chain"
grep -q 'BEFORE: LOGIN' "$ROOT/rc.d/bootsplash_m_done" || fail "m_done BEFORE LOGIN"

# emit with missing FIFO must not fail
"$EMIT" -f "$WORKDIR/no-such.fifo" -c "$CLIENT" PROGRESS 1
"$EMIT" -f "$FIFO" -c /nonexistent/client PROGRESS 1

echo "PASS: rc-progress-smoke"
exit 0
