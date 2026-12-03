#!/bin/sh
# drm-build-smoke.sh — compile bootsplashd-drm (no KMS claim; safe off-seat).

set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$ROOT"

if [ ! -x /usr/bin/clang ]; then
	echo "SKIP: no /usr/bin/clang"
	exit 0
fi
if [ ! -f /usr/local/include/SDL2/SDL.h ]; then
	echo "SKIP: SDL2 headers missing"
	exit 0
fi

make clean
make CC=/usr/bin/clang all
file src/bootsplashd/bootsplashd-drm | grep -q FreeBSD || {
	echo "FAIL: binary is not FreeBSD ELF"
	exit 1
}
if [ -f /usr/local/include/SDL2/SDL_ttf.h ]; then
	# PR-7 links SDL2_ttf when headers are present (Makefile always requests it).
	:
fi
echo "PASS: drm-build-smoke (bootsplashd-drm linked)"
exit 0
