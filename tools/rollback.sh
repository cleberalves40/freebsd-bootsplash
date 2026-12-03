#!/bin/sh
# rollback.sh — disable bootsplash and remove files installed by install-dropins.sh.
# Prefer BE âncora for full system rollback; this is the fine-grained uninstall.
# See docs/TEST-PLAN.md.

set -eu

PREFIX=/usr/local
DESTDIR=""
DRY_RUN=0
KEEP_RC_CONF=0

usage() {
	cat <<'EOF' >&2
usage: rollback.sh [--prefix DIR] [--destdir DIR] [--dry-run] [--keep-rc-conf]

- Sets bootsplash_enable=NO via sysrc when available (skipped under DESTDIR).
- Removes theme, client, libexec tools, optional quiet loader drop-in.
- Removes etc/rc.conf.d/bootsplash unless --keep-rc-conf.
EOF
	exit 1
}

while [ $# -gt 0 ]; do
	case "$1" in
	--prefix)
		[ $# -ge 2 ] || usage
		PREFIX=$2
		shift 2
		;;
	--destdir)
		[ $# -ge 2 ] || usage
		DESTDIR=$2
		shift 2
		;;
	--dry-run)
		DRY_RUN=1
		shift
		;;
	--keep-rc-conf)
		KEEP_RC_CONF=1
		shift
		;;
	-h|--help)
		usage
		;;
	*)
		usage
		;;
	esac
done

PREFIX=${PREFIX%/}
DESTDIR=${DESTDIR%/}
BASE="${DESTDIR}${PREFIX}"

run() {
	if [ "$DRY_RUN" -eq 1 ]; then
		printf 'DRY:'
		printf ' %s' "$@"
		printf '\n'
	else
		"$@"
	fi
}

rm_path() {
	p=$1
	if [ -e "$p" ] || [ -L "$p" ]; then
		run rm -rf "$p"
	fi
}

echo "rollback: BASE=$BASE"

# Disable service flag on the live system (not inside DESTDIR trees)
if [ -z "$DESTDIR" ] && command -v sysrc >/dev/null 2>&1; then
	if [ "$DRY_RUN" -eq 1 ]; then
		echo 'DRY: sysrc bootsplash_enable=NO'
	else
		sysrc bootsplash_enable=NO >/dev/null 2>&1 || true
		# Also patch rc.conf.d drop-in if present
		if [ -f "$PREFIX/etc/rc.conf.d/bootsplash" ]; then
			tmp=$(mktemp)
			sed 's/^bootsplash_enable=.*/bootsplash_enable="NO"/' \
				"$PREFIX/etc/rc.conf.d/bootsplash" >"$tmp"
			install -m 0644 "$tmp" "$PREFIX/etc/rc.conf.d/bootsplash"
			rm -f "$tmp"
		fi
	fi
fi

# Prefer manifest when present
MANIFEST="$BASE/share/freebsd-bootsplash/install-manifest.txt"
if [ -f "$MANIFEST" ]; then
	echo "rollback: using manifest $MANIFEST"
	# shellcheck disable=SC2162
	while IFS= read -r line || [ -n "$line" ]; do
		line=$(printf '%s' "$line" | tr -d '\r')
		# Skip blank and comment lines (avoid '#' inside case patterns — breaks some sh).
		case "$line" in
		''|\#*) continue ;;
		esac
		kind=${line%% *}
		path=${line#* }
		case "$kind" in
		THEME)
			rm_path "${DESTDIR}${path}"
			;;
		FILE)
			if [ "$KEEP_RC_CONF" -eq 1 ]; then
				case "$path" in
				*/etc/rc.conf.d/bootsplash) continue ;;
				esac
			fi
			rm_path "${DESTDIR}${path}"
			;;
		LOADER)
			rm_path "${DESTDIR}${path}"
			;;
		*)
			echo "rollback: WARN unknown manifest entry: $line" >&2
			;;
		esac
	done <"$MANIFEST"
	rm_path "$MANIFEST"
else
	echo "rollback: no manifest; removing well-known paths"
	rm_path "$BASE/share/freebsd-bootsplash/themes/freebsd-orb-mvp"
	rm_path "$BASE/bin/bootsplash-client"
	rm_path "$BASE/libexec/freebsd-bootsplash"
	rm_path "$BASE/etc/rc.d/bootsplash"
	rm_path "$BASE/etc/rc.d/bootsplash_m_fs"
	rm_path "$BASE/etc/rc.d/bootsplash_m_devd"
	rm_path "$BASE/etc/rc.d/bootsplash_m_net"
	rm_path "$BASE/etc/rc.d/bootsplash_m_dbus"
	rm_path "$BASE/etc/rc.d/bootsplash_m_seatd"
	rm_path "$BASE/etc/rc.d/bootsplash_m_done"
	rm_path "$BASE/etc/rc.d/bootsplash_shutdown"
	if [ "$KEEP_RC_CONF" -eq 0 ]; then
		rm_path "$BASE/etc/rc.conf.d/bootsplash"
	fi
	rm_path "${DESTDIR}/boot/loader.conf.d/bootsplash-quiet.conf"
fi

# Clean empty theme parent / share dir if empty
for d in \
	"$BASE/share/freebsd-bootsplash/themes" \
	"$BASE/share/freebsd-bootsplash" \
	"$BASE/libexec/freebsd-bootsplash"
do
	if [ -d "$d" ]; then
		# rmdir only if empty
		if [ "$DRY_RUN" -eq 1 ]; then
			echo "DRY: rmdir $d (if empty)"
		else
			rmdir "$d" 2>/dev/null || true
		fi
	fi
done

# Always try to remove quiet drop-in (Test #1 safety)
rm_path "${DESTDIR}/boot/loader.conf.d/bootsplash-quiet.conf"

echo "rollback: done"
exit 0
