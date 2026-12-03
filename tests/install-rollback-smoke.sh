#!/bin/sh
# install-rollback-smoke.sh — DESTDIR install + rollback without touching the live system.

set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
INSTALL="$ROOT/tools/install-dropins.sh"
ROLLBACK="$ROOT/tools/rollback.sh"
DEST=$(mktemp -d /tmp/bootsplash-destdir.XXXXXX)

cleanup() {
	rm -rf "$DEST"
}
trap cleanup EXIT INT TERM

fail() {
	echo "FAIL: $*" >&2
	exit 1
}

[ -x "$INSTALL" ] || fail "missing install-dropins.sh"
[ -x "$ROLLBACK" ] || fail "missing rollback.sh"

echo "smoke: DESTDIR=$DEST"

"$INSTALL" --destdir "$DEST" --prefix /usr/local

THEME="$DEST/usr/local/share/freebsd-bootsplash/themes/freebsd-orb-mvp/theme.toml"
CLIENT="$DEST/usr/local/bin/bootsplash-client"
DAEMON="$DEST/usr/local/libexec/freebsd-bootsplash/bootsplashd"
RCD="$DEST/usr/local/etc/rc.d/bootsplash"
RCCONF="$DEST/usr/local/etc/rc.conf.d/bootsplash"
MANIFEST="$DEST/usr/local/share/freebsd-bootsplash/install-manifest.txt"
EMIT="$DEST/usr/local/libexec/freebsd-bootsplash/bootsplash-emit.sh"
WATCHDOG="$DEST/usr/local/libexec/freebsd-bootsplash/bootsplash-rc-watchdog.sh"
QUITTOOL="$DEST/usr/local/libexec/freebsd-bootsplash/bootsplash-quit.sh"

[ -f "$THEME" ] || fail "theme.toml not installed"
[ -x "$CLIENT" ] || fail "bootsplash-client not installed"
[ -x "$DAEMON" ] || fail "bootsplashd not installed"
[ -x "$RCD" ] || fail "rc.d/bootsplash not installed"
[ -f "$RCCONF" ] || fail "rc.conf.d/bootsplash not installed"
[ -f "$MANIFEST" ] || fail "manifest missing"
[ -x "$EMIT" ] || fail "bootsplash-emit.sh not installed"
[ -x "$WATCHDOG" ] || fail "bootsplash-rc-watchdog.sh not installed"
[ -x "$QUITTOOL" ] || fail "bootsplash-quit.sh not installed"
for m in bootsplash_m_fs bootsplash_m_devd bootsplash_m_net \
	bootsplash_m_dbus bootsplash_m_seatd bootsplash_m_done \
	bootsplash_shutdown; do
	[ -x "$DEST/usr/local/etc/rc.d/$m" ] || fail "rc.d/$m not installed"
done
[ -x "$DEST/usr/local/libexec/freebsd-bootsplash/bootsplash-shutdown.sh" ] || \
	fail "bootsplash-shutdown.sh not installed"
grep -q 'bootsplash_enable="NO"' "$RCCONF" || fail "enable is not NO"
grep -q 'bootsplash_rc_progress="NO"' "$RCCONF" || fail "rc_progress sample is not NO"
grep -q 'background = "/boot/images/freebsd-logo-rev.png"' "$THEME" || fail "orb path missing in theme"
[ ! -e "$DEST/boot/loader.conf.d/bootsplash-quiet.conf" ] || fail "quiet png installed without --quiet-png"

# Client still works against a temp FIFO using installed binary
FIFO_DIR=$(mktemp -d /tmp/bootsplash-ir.XXXXXX)
FIFO="$FIFO_DIR/f.fifo"
LOG="$FIFO_DIR/log"
mkfifo -m 0600 "$FIFO"
"$DEST/usr/local/libexec/freebsd-bootsplash/fifo-log-sink.sh" -f "$FIFO" -o "$LOG" &
SPID=$!
i=0
while [ "$i" -lt 50 ]; do
	kill -0 "$SPID" 2>/dev/null || break
	# sink opens RDWR; give it a tick
	i=$((i + 1))
	sleep 0.05
done
"$CLIENT" -f "$FIFO" MSG "from-destdir"
"$CLIENT" -f "$FIFO" QUIT
wait "$SPID" || true
grep -q 'RX MSG from-destdir' "$LOG" || fail "installed client/sink round-trip failed"
rm -rf "$FIFO_DIR"

"$ROLLBACK" --destdir "$DEST" --prefix /usr/local

[ ! -e "$THEME" ] || fail "theme still present after rollback"
[ ! -e "$CLIENT" ] || fail "client still present after rollback"
[ ! -e "$DAEMON" ] || fail "bootsplashd still present after rollback"
[ ! -e "$RCD" ] || fail "rc.d still present after rollback"
[ ! -e "$DEST/usr/local/etc/rc.d/bootsplash_m_done" ] || fail "milestone rc.d still present"
[ ! -e "$EMIT" ] || fail "emit helper still present after rollback"
[ ! -e "$RCCONF" ] || fail "rc.conf.d still present after rollback"
[ ! -e "$MANIFEST" ] || fail "manifest still present after rollback"

# dry-run should not create a second tree mess
"$INSTALL" --destdir "$DEST" --prefix /usr/local --dry-run >/dev/null

echo "PASS: install-rollback-smoke (DESTDIR)"
exit 0
