# FreeBSD-native build (use /usr/bin/clang — not Linuxulator cc).
# Force FreeBSD clang — Linuxulator `cc` links the wrong libc.
CC := /usr/bin/clang
PREFIX ?= /usr/local
BINDIR ?= $(PREFIX)/libexec/freebsd-bootsplash

SDL_CFLAGS ?= -I$(PREFIX)/include/SDL2 -D_REENTRANT -D_THREAD_SAFE
SDL_LIBS ?= -L$(PREFIX)/lib -lSDL2 -lSDL2_image -lSDL2_ttf -lm -Wl,-rpath,$(PREFIX)/lib

CFLAGS ?= -O2 -Wall -Wextra -I$(PREFIX)/include
CFLAGS += $(SDL_CFLAGS)

.PHONY: all clean install

all: src/bootsplashd/bootsplashd-drm

src/bootsplashd/bootsplashd-drm: src/bootsplashd/bootsplashd-drm.c
	$(CC) $(CFLAGS) -o $@ src/bootsplashd/bootsplashd-drm.c $(SDL_LIBS)

clean:
	rm -f src/bootsplashd/bootsplashd-drm

install: all
	install -d $(DESTDIR)$(BINDIR)
	install -m 755 src/bootsplashd/bootsplashd-drm $(DESTDIR)$(BINDIR)/bootsplashd-drm
