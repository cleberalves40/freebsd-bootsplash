#!/bin/sh
# install-dropins.sh — install theme + client/tools + rc.conf.d sample (enable NO).
# Does NOT enable bootsplash. Does NOT install quiet PNG unless --quiet-png.
# See docs/DESIGN.md (PR-2) and docs/TEST-PLAN.md.
#
# Usage:
#   doas ./tools/install-dropins.sh
#   ./tools/install-dropins.sh --destdir /tmp/fbs-root   # no root needed
#   ./tools/install-dropins.sh --dry-run

set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
PREFIX=/usr/local
DESTDIR=""
DRY_RUN=0
QUIET_PNG=0
INSTALL_RC_CONF=1

usage() {
	cat <<'EOF' >&2
usage: install-dropins.sh [--prefix DIR] [--destdir DIR] [--dry-run]
                          [--quiet-png] [--no-rc-conf]
env:   none required

Installs (under PREFIX, optionally prefixed by DESTDIR):
  share/freebsd-bootsplash/themes/freebsd-orb-mvp/
  bin/bootsplash-client
  libexec/freebsd-bootsplash/{bootsplashd,fake-progress.sh,fifo-log-sink.sh,...}
  etc/rc.d/bootsplash
  etc/rc.conf.d/bootsplash          (from sample; bootsplash_enable=NO)

Does NOT:
  - set bootsplash_enable=YES
  - install loader quiet PNG unless --quiet-png (forbidden for Test #1)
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
	--quiet-png)
		QUIET_PNG=1
		shift
		;;
	--no-rc-conf)
		INSTALL_RC_CONF=0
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

# Strip trailing slashes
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

install_file() {
	# install_file mode src dest
	mode=$1
	src=$2
	dest=$3
	run mkdir -p "$(dirname "$dest")"
	if [ "$DRY_RUN" -eq 1 ]; then
		printf 'DRY: install -m %s %s -> %s\n' "$mode" "$src" "$dest"
	else
		install -m "$mode" "$src" "$dest"
	fi
}

echo "install-dropins: ROOT=$ROOT"
echo "install-dropins: BASE=$BASE (DESTDIR='${DESTDIR}' PREFIX='$PREFIX')"
if [ "$QUIET_PNG" -eq 1 ]; then
	echo "WARNING: --quiet-png installs boot_mute drop-in; Test #1 preflight MUST abort until removed." >&2
fi

# --- theme ---
THEME_SRC="$ROOT/themes/freebsd-orb-mvp"
THEME_DST="$BASE/share/freebsd-bootsplash/themes/freebsd-orb-mvp"
[ -f "$THEME_SRC/theme.toml" ] || {
	echo "install-dropins: missing $THEME_SRC/theme.toml" >&2
	exit 1
}
run mkdir -p "$THEME_DST"
install_file 0644 "$THEME_SRC/theme.toml" "$THEME_DST/theme.toml"
if [ -f "$THEME_SRC/README.md" ]; then
	install_file 0644 "$THEME_SRC/README.md" "$THEME_DST/README.md"
fi

# Verify orb path exists on real system installs (skip under DESTDIR-only trees)
if [ -z "$DESTDIR" ] && [ "$DRY_RUN" -eq 0 ]; then
	orb=/boot/images/freebsd-logo-rev.png
	if [ ! -f "$orb" ]; then
		echo "WARNING: theme references $orb but file is missing on this host." >&2
	fi
fi

# --- client + daemon + tools ---
[ -f "$ROOT/src/client/bootsplash-client" ] || {
	echo "install-dropins: missing bootsplash-client" >&2
	exit 1
}
[ -f "$ROOT/src/bootsplashd/bootsplashd" ] || {
	echo "install-dropins: missing bootsplashd" >&2
	exit 1
}
[ -f "$ROOT/rc.d/bootsplash" ] || {
	echo "install-dropins: missing rc.d/bootsplash" >&2
	exit 1
}
install_file 0755 "$ROOT/src/client/bootsplash-client" "$BASE/bin/bootsplash-client"

LIBEXEC="$BASE/libexec/freebsd-bootsplash"
run mkdir -p "$LIBEXEC"
install_file 0755 "$ROOT/src/bootsplashd/bootsplashd" "$LIBEXEC/bootsplashd"
if [ -f "$ROOT/src/bootsplashd/bootsplashd-vt" ]; then
	install_file 0755 "$ROOT/src/bootsplashd/bootsplashd-vt" "$LIBEXEC/bootsplashd-vt"
else
	# Older trees: dispatcher is the vt agent itself
	install_file 0755 "$ROOT/src/bootsplashd/bootsplashd" "$LIBEXEC/bootsplashd-vt"
fi

# Build DRM helper when FreeBSD clang + SDL2 are available (PR-4).
if [ "$DRY_RUN" -eq 0 ]; then
	if [ -x /usr/bin/clang ] && [ -f "$ROOT/src/bootsplashd/bootsplashd-drm.c" ]; then
		if make -C "$ROOT" CC=/usr/bin/clang src/bootsplashd/bootsplashd-drm >/dev/null 2>&1; then
			echo "install-dropins: built bootsplashd-drm"
		else
			echo "WARNING: bootsplashd-drm build failed (vt-only install)." >&2
		fi
	fi
fi
if [ -x "$ROOT/src/bootsplashd/bootsplashd-drm" ]; then
	install_file 0755 "$ROOT/src/bootsplashd/bootsplashd-drm" "$LIBEXEC/bootsplashd-drm"
fi

for f in fake-progress.sh fifo-log-sink.sh install-dropins.sh rollback.sh \
	bootsplash-emit.sh bootsplash-rc-watchdog.sh bootsplash-quit.sh \
	bootsplash-shutdown.sh; do
	[ -f "$ROOT/tools/$f" ] || {
		echo "install-dropins: missing tools/$f" >&2
		exit 1
	}
	install_file 0755 "$ROOT/tools/$f" "$LIBEXEC/$f"
done

# rc.d scripts (not enabled — rc.conf.d keeps enable=NO)
install_file 0755 "$ROOT/rc.d/bootsplash" "$BASE/etc/rc.d/bootsplash"
for m in bootsplash_m_fs bootsplash_m_devd bootsplash_m_net \
	bootsplash_m_dbus bootsplash_m_seatd bootsplash_m_done \
	bootsplash_shutdown; do
	[ -f "$ROOT/rc.d/$m" ] || {
		echo "install-dropins: missing rc.d/$m" >&2
		exit 1
	}
	install_file 0755 "$ROOT/rc.d/$m" "$BASE/etc/rc.d/$m"
done

# --- rc.conf.d sample (enable NO) ---
if [ "$INSTALL_RC_CONF" -eq 1 ]; then
	SAMPLE="$ROOT/configs/rc.conf.d-bootsplash.sample"
	[ -f "$SAMPLE" ] || {
		echo "install-dropins: missing $SAMPLE" >&2
		exit 1
	}
	RCCONF_D="$BASE/etc/rc.conf.d"
	run mkdir -p "$RCCONF_D"
	dest="$RCCONF_D/bootsplash"
	wrote_sample=0
	if [ -e "$dest" ] && [ "$DRY_RUN" -eq 0 ]; then
		# Preserve local edits (including enable=YES on a test host).
		echo "install-dropins: keeping existing $dest (not overwriting)"
	else
		install_file 0644 "$SAMPLE" "$dest"
		wrote_sample=1
	fi
	# Only force enable=NO on a freshly installed sample — never clobber a kept file.
	if [ "$DRY_RUN" -eq 0 ] && [ "$wrote_sample" -eq 1 ] && [ -f "$dest" ]; then
		if grep -q '^bootsplash_enable=' "$dest"; then
			tmp=$(mktemp)
			sed 's/^bootsplash_enable=.*/bootsplash_enable="NO"/' "$dest" >"$tmp"
			install -m 0644 "$tmp" "$dest"
			rm -f "$tmp"
		fi
	fi
fi

# --- optional quiet PNG (NOT for Test #1) ---
if [ "$QUIET_PNG" -eq 1 ]; then
	SAMPLE_Q="$ROOT/configs/loader.conf.d-bootsplash-quiet.sample"
	# Write an *active* quiet drop-in only if user insisted — uncomment lines
	LOADER_D="${DESTDIR}/boot/loader.conf.d"
	run mkdir -p "$LOADER_D"
	active="$LOADER_D/bootsplash-quiet.conf"
	if [ "$DRY_RUN" -eq 1 ]; then
		printf 'DRY: write active quiet drop-in %s\n' "$active"
	else
		cat >"$active" <<'EOF'
# Installed by freebsd-bootsplash install-dropins.sh --quiet-png
# Remove before Test #1 (agent). Preflight must abort while this exists.
boot_mute="YES"
splash="/boot/images/freebsd-logo-rev.png"
shutdown_splash="/boot/images/freebsd-logo-rev.png"
EOF
		chmod 0644 "$active"
		echo "install-dropins: wrote $active"
	fi
fi

# Manifest for rollback
MANIFEST_DIR="$BASE/share/freebsd-bootsplash"
MANIFEST="$MANIFEST_DIR/install-manifest.txt"
run mkdir -p "$MANIFEST_DIR"
if [ "$DRY_RUN" -eq 1 ]; then
	printf 'DRY: write manifest %s\n' "$MANIFEST"
else
	{
		echo "# freebsd-bootsplash install manifest"
		echo "# prefix=$PREFIX"
		echo "# generated=$(date '+%Y-%m-%dT%H:%M:%S')"
		echo "THEME $PREFIX/share/freebsd-bootsplash/themes/freebsd-orb-mvp"
		echo "FILE $PREFIX/bin/bootsplash-client"
		echo "FILE $PREFIX/libexec/freebsd-bootsplash/bootsplashd"
		echo "FILE $PREFIX/libexec/freebsd-bootsplash/bootsplashd-vt"
		if [ -x "$ROOT/src/bootsplashd/bootsplashd-drm" ] || [ -x "$BASE/libexec/freebsd-bootsplash/bootsplashd-drm" ]; then
			echo "FILE $PREFIX/libexec/freebsd-bootsplash/bootsplashd-drm"
		fi
		echo "FILE $PREFIX/libexec/freebsd-bootsplash/fake-progress.sh"
		echo "FILE $PREFIX/libexec/freebsd-bootsplash/fifo-log-sink.sh"
		echo "FILE $PREFIX/libexec/freebsd-bootsplash/bootsplash-emit.sh"
		echo "FILE $PREFIX/libexec/freebsd-bootsplash/bootsplash-rc-watchdog.sh"
		echo "FILE $PREFIX/libexec/freebsd-bootsplash/bootsplash-quit.sh"
		echo "FILE $PREFIX/libexec/freebsd-bootsplash/bootsplash-shutdown.sh"
		echo "FILE $PREFIX/libexec/freebsd-bootsplash/install-dropins.sh"
		echo "FILE $PREFIX/libexec/freebsd-bootsplash/rollback.sh"
		echo "FILE $PREFIX/etc/rc.d/bootsplash"
		echo "FILE $PREFIX/etc/rc.d/bootsplash_m_fs"
		echo "FILE $PREFIX/etc/rc.d/bootsplash_m_devd"
		echo "FILE $PREFIX/etc/rc.d/bootsplash_m_net"
		echo "FILE $PREFIX/etc/rc.d/bootsplash_m_dbus"
		echo "FILE $PREFIX/etc/rc.d/bootsplash_m_seatd"
		echo "FILE $PREFIX/etc/rc.d/bootsplash_m_done"
		echo "FILE $PREFIX/etc/rc.d/bootsplash_shutdown"
		if [ "$INSTALL_RC_CONF" -eq 1 ]; then
			echo "FILE $PREFIX/etc/rc.conf.d/bootsplash"
		fi
		if [ "$QUIET_PNG" -eq 1 ]; then
			echo "LOADER /boot/loader.conf.d/bootsplash-quiet.conf"
		fi
	} >"$MANIFEST"
	chmod 0644 "$MANIFEST"
fi

echo "install-dropins: done (bootsplash left DISABLED)."
echo "Next: enable only after Test Plan preflight; PR-5 uses bootsplash_rc_progress=YES with fake=NO."
exit 0
