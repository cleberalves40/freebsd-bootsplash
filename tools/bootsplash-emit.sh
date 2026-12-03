#!/bin/sh
# bootsplash-emit.sh — best-effort FIFO emit for rc milestones (PR-5).
# Never fails the caller: missing client/FIFO/agent → exit 0.
#
# Usage:
#   bootsplash-emit.sh [-f fifo] [-c client] PROGRESS <0-100>
#   bootsplash-emit.sh [-f fifo] [-c client] MSG <text...>
#   bootsplash-emit.sh [-f fifo] [-c client] QUIT|VERBOSE|PING

set -eu

FIFO="${BOOTSPLASH_FIFO:-/var/run/bootsplash.fifo}"
CLIENT="${BOOTSPLASH_CLIENT:-/usr/local/bin/bootsplash-client}"

usage() {
	cat <<'EOF' >&2
usage: bootsplash-emit.sh [-f fifo] [-c client] PROGRESS <0-100>
       bootsplash-emit.sh [-f fifo] [-c client] MSG <text...>
       bootsplash-emit.sh [-f fifo] [-c client] QUIT|VERBOSE|PING
EOF
	exit 1
}

while [ $# -gt 0 ]; do
	case "$1" in
	-f|--fifo)
		[ $# -ge 2 ] || usage
		FIFO=$2
		shift 2
		;;
	-c|--client)
		[ $# -ge 2 ] || usage
		CLIENT=$2
		shift 2
		;;
	-h|--help)
		usage
		;;
	--)
		shift
		break
		;;
	-*)
		usage
		;;
	*)
		break
		;;
	esac
done

[ $# -ge 1 ] || usage

if [ ! -x "$CLIENT" ]; then
	exit 0
fi
if [ ! -p "$FIFO" ]; then
	exit 0
fi

set +e
"$CLIENT" -f "$FIFO" "$@" >/dev/null 2>&1
exit 0
