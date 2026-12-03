#!/bin/sh
# theme-parse-smoke.sh — PR-7 theme.toml parse via bootsplashd-drm --dump-theme (no KMS).

set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$ROOT"

if [ ! -x /usr/bin/clang ]; then
	echo "SKIP: no /usr/bin/clang"
	exit 0
fi
if [ ! -f /usr/local/include/SDL2/SDL_ttf.h ]; then
	echo "SKIP: SDL2_ttf headers missing"
	exit 0
fi

make CC=/usr/bin/clang all

BIN=src/bootsplashd/bootsplashd-drm
[ -x "$BIN" ] || {
	echo "FAIL: missing $BIN"
	exit 1
}

out=$("$BIN" -t freebsd-orb-mvp --dump-theme)
printf '%s\n' "$out" | grep -q 'bar_x=0.2500' || {
	echo "FAIL: bar_x not parsed"
	echo "$out" >&2
	exit 1
}
printf '%s\n' "$out" | grep -q 'msg_y=0.7200' || {
	echo "FAIL: msg_y not parsed"
	echo "$out" >&2
	exit 1
}
printf '%s\n' "$out" | grep -qi 'bar_fg=#c01010' || {
	echo "FAIL: bar_fg not parsed"
	echo "$out" >&2
	exit 1
}
printf '%s\n' "$out" | grep -q 'freebsd-logo-rev.png' || {
	echo "FAIL: background not parsed"
	echo "$out" >&2
	exit 1
}
# Path must be unquoted (strip_quotes must drop TOML "…" and fgets \n).
bg_line=$(printf '%s\n' "$out" | grep '^background=' | head -1)
case "$bg_line" in
*\"*)
	echo "FAIL: background still quoted: $bg_line" >&2
	exit 1
	;;
esac
printf '%s\n' "$bg_line" | grep -qx 'background=/boot/images/freebsd-logo-rev.png' || {
	echo "FAIL: unexpected background line: $bg_line" >&2
	exit 1
}

# Defaults when theme missing
out2=$("$BIN" -t no-such-theme-xyz --dump-theme)
printf '%s\n' "$out2" | grep -q 'bar_x=0.2500' || {
	echo "FAIL: defaults missing without theme"
	exit 1
}

echo "PASS: theme-parse-smoke"
exit 0
