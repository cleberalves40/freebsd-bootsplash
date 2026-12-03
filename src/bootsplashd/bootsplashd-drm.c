/*
 * bootsplashd-drm — SDL2 KMSDRM backend for freebsd-bootsplash (PR-4 / Test #2).
 * Draws FreeBSD orb PNG + progress bar + status text; reads FIFO protocol.
 * On QUIT/VERBOSE: SDL_Quit() releases DRM. Fallback to vt is done by the
 * shell dispatcher when this binary exits non-zero at startup.
 *
 * Build: see Makefile (FreeBSD clang + SDL2 + SDL2_image).
 */

#include <SDL.h>
#include <SDL_image.h>

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define DEFAULT_FIFO "/var/run/bootsplash.fifo"
#define DEFAULT_LOG "/var/log/bootsplash.log"
#define DEFAULT_BG "/boot/images/freebsd-logo-rev.png"

static char *fifo_path;
static char *log_path;
static char *bg_path;
static char *msg_text;
static int progress;
static int create_fifo = 1;
static FILE *logfp;

static void
logline(const char *fmt, ...)
{
	va_list ap;
	char ts[32];
	time_t now = time(NULL);
	struct tm tm;

	localtime_r(&now, &tm);
	strftime(ts, sizeof(ts), "%Y-%m-%dT%H:%M:%S", &tm);
	if (logfp == NULL) {
		logfp = fopen(log_path, "a");
		if (logfp == NULL)
			return;
	}
	fprintf(logfp, "%s ", ts);
	va_start(ap, fmt);
	vfprintf(logfp, fmt, ap);
	va_end(ap);
	fputc('\n', logfp);
	fflush(logfp);
}

static void
usage(void)
{
	fprintf(stderr,
	    "usage: bootsplashd-drm [-f fifo] [-l log] [-i background.png] [--no-create]\n");
	exit(1);
}

static int
ensure_fifo(void)
{
	struct stat st;
	char *dir;
	char *slash;

	dir = strdup(fifo_path);
	if (dir == NULL)
		return -1;
	slash = strrchr(dir, '/');
	if (slash != NULL) {
		*slash = '\0';
		if (dir[0] != '\0')
			mkdir(dir, 0755);
	}
	free(dir);

	if (stat(fifo_path, &st) == 0) {
		if (!S_ISFIFO(st.st_mode)) {
			logline("ERR %s exists and is not a FIFO", fifo_path);
			return -1;
		}
		return 0;
	}
	if (!create_fifo) {
		logline("ERR missing FIFO %s", fifo_path);
		return -1;
	}
	unlink(fifo_path);
	if (mkfifo(fifo_path, 0600) != 0) {
		logline("ERR mkfifo %s: %s", fifo_path, strerror(errno));
		return -1;
	}
	return 0;
}

static void
paint(SDL_Renderer *ren, SDL_Texture *logo, int win_w, int win_h)
{
	SDL_Rect dst, bar_bg, bar_fg;
	int lw = 0, lh = 0;
	float bar_x = 0.25f, bar_y = 0.78f, bar_w = 0.50f, bar_h = 0.02f;

	SDL_SetRenderDrawColor(ren, 0, 0, 0, 255);
	SDL_RenderClear(ren);

	if (logo != NULL) {
		SDL_QueryTexture(logo, NULL, NULL, &lw, &lh);
		if (lw > 0 && lh > 0) {
			/* Scale orb to at most 40% of the shorter screen side. */
			int max_side = (win_w < win_h ? win_w : win_h) * 2 / 5;
			int tw = lw, th = lh;
			if (tw > max_side || th > max_side) {
				if (tw > th) {
					th = th * max_side / tw;
					tw = max_side;
				} else {
					tw = tw * max_side / th;
					th = max_side;
				}
			}
			dst.w = tw;
			dst.h = th;
			dst.x = (win_w - tw) / 2;
			dst.y = (win_h - th) / 3;
			SDL_RenderCopy(ren, logo, NULL, &dst);
		}
	}

	bar_bg.x = (int)(win_w * bar_x);
	bar_bg.y = (int)(win_h * bar_y);
	bar_bg.w = (int)(win_w * bar_w);
	bar_bg.h = (int)(win_h * bar_h);
	if (bar_bg.h < 8)
		bar_bg.h = 8;

	SDL_SetRenderDrawColor(ren, 32, 32, 32, 255);
	SDL_RenderFillRect(ren, &bar_bg);

	bar_fg = bar_bg;
	if (progress < 0)
		progress = 0;
	if (progress > 100)
		progress = 100;
	bar_fg.w = bar_bg.w * progress / 100;
	SDL_SetRenderDrawColor(ren, 192, 16, 16, 255);
	SDL_RenderFillRect(ren, &bar_fg);

	/* MSG as simple rectangles is too weak; rely on log + bar for MVP.
	 * Optional: SDL_ttf later. Draw a thin highlight under the orb. */
	(void)msg_text;

	SDL_RenderPresent(ren);
}

static int
handle_line(char *line)
{
	if (strncmp(line, "QUIT", 4) == 0)
		return 1;
	if (strncmp(line, "VERBOSE", 7) == 0)
		return 1;
	if (strncmp(line, "PROGRESS ", 9) == 0) {
		progress = atoi(line + 9);
		logline("RX PROGRESS %d", progress);
		return 0;
	}
	if (strncmp(line, "MSG ", 4) == 0) {
		free(msg_text);
		msg_text = strdup(line + 4);
		logline("RX MSG %s", msg_text ? msg_text : "");
		return 0;
	}
	if (strcmp(line, "PING") == 0) {
		logline("INFO pong");
		return 0;
	}
	logline("WARN unknown: %s", line);
	return 0;
}

int
main(int argc, char **argv)
{
	SDL_Window *win = NULL;
	SDL_Renderer *ren = NULL;
	SDL_Texture *logo = NULL;
	SDL_Surface *surf = NULL;
	int fifo_fd = -1;
	int done = 0;
	int win_w = 0, win_h = 0;
	char buf[512];
	size_t buflen = 0;
	int i;

	fifo_path = strdup(DEFAULT_FIFO);
	log_path = strdup(DEFAULT_LOG);
	bg_path = strdup(DEFAULT_BG);
	msg_text = strdup("ready");
	progress = 0;

	for (i = 1; i < argc; i++) {
		if ((strcmp(argv[i], "-f") == 0 || strcmp(argv[i], "--fifo") == 0) && i + 1 < argc) {
			free(fifo_path);
			fifo_path = strdup(argv[++i]);
		} else if ((strcmp(argv[i], "-l") == 0 || strcmp(argv[i], "--log") == 0) && i + 1 < argc) {
			free(log_path);
			log_path = strdup(argv[++i]);
		} else if ((strcmp(argv[i], "-i") == 0 || strcmp(argv[i], "--image") == 0) && i + 1 < argc) {
			free(bg_path);
			bg_path = strdup(argv[++i]);
		} else if (strcmp(argv[i], "--no-create") == 0) {
			create_fifo = 0;
		} else if (strcmp(argv[i], "-h") == 0 || strcmp(argv[i], "--help") == 0) {
			usage();
		} else {
			usage();
		}
	}

	setenv("SDL_VIDEODRIVER", "KMSDRM", 1);
	/* Avoid picking up a stray Wayland/X11 session during tests. */
	unsetenv("WAYLAND_DISPLAY");
	unsetenv("DISPLAY");

	if (ensure_fifo() != 0)
		return 2;

	logline("INFO start backend=drm fifo=%s image=%s", fifo_path, bg_path);

	if (SDL_Init(SDL_INIT_VIDEO) != 0) {
		logline("ERR SDL_Init: %s", SDL_GetError());
		return 3;
	}
	if ((IMG_Init(IMG_INIT_PNG) & IMG_INIT_PNG) == 0) {
		logline("ERR IMG_Init: %s", IMG_GetError());
		SDL_Quit();
		return 3;
	}

	win = SDL_CreateWindow("freebsd-bootsplash",
	    SDL_WINDOWPOS_UNDEFINED, SDL_WINDOWPOS_UNDEFINED,
	    0, 0, SDL_WINDOW_FULLSCREEN_DESKTOP);
	if (win == NULL) {
		logline("ERR SDL_CreateWindow: %s", SDL_GetError());
		IMG_Quit();
		SDL_Quit();
		return 3;
	}
	ren = SDL_CreateRenderer(win, -1, SDL_RENDERER_ACCELERATED | SDL_RENDERER_PRESENTVSYNC);
	if (ren == NULL)
		ren = SDL_CreateRenderer(win, -1, 0);
	if (ren == NULL) {
		logline("ERR SDL_CreateRenderer: %s", SDL_GetError());
		SDL_DestroyWindow(win);
		IMG_Quit();
		SDL_Quit();
		return 3;
	}

	SDL_GetWindowSize(win, &win_w, &win_h);
	logline("INFO window %dx%d", win_w, win_h);

	surf = IMG_Load(bg_path);
	if (surf == NULL) {
		logline("WARN IMG_Load %s: %s (bar only)", bg_path, IMG_GetError());
	} else {
		logo = SDL_CreateTextureFromSurface(ren, surf);
		SDL_FreeSurface(surf);
		if (logo == NULL)
			logline("WARN CreateTexture: %s", SDL_GetError());
	}

	/* RDWR open so we do not block for a writer. */
	fifo_fd = open(fifo_path, O_RDWR | O_NONBLOCK);
	if (fifo_fd < 0) {
		logline("ERR open fifo: %s", strerror(errno));
		done = 1;
	}

	paint(ren, logo, win_w, win_h);

	while (!done) {
		SDL_Event ev;
		struct pollfd pfd;
		int n;

		while (SDL_PollEvent(&ev)) {
			if (ev.type == SDL_QUIT)
				done = 1;
			if (ev.type == SDL_KEYDOWN && ev.key.keysym.sym == SDLK_ESCAPE) {
				logline("INFO exit reason=VERBOSE (Esc)");
				done = 1;
			}
		}

		pfd.fd = fifo_fd;
		pfd.events = POLLIN;
		n = poll(&pfd, 1, 50);
		if (n > 0 && (pfd.revents & POLLIN)) {
			char tmp[256];
			ssize_t r = read(fifo_fd, tmp, sizeof(tmp));
			if (r > 0) {
				size_t j;
				for (j = 0; j < (size_t)r; j++) {
					if (tmp[j] == '\n' || buflen >= sizeof(buf) - 1) {
						buf[buflen] = '\0';
						if (buflen > 0 && handle_line(buf))
							done = 1;
						buflen = 0;
						paint(ren, logo, win_w, win_h);
					} else if (tmp[j] != '\r') {
						buf[buflen++] = tmp[j];
					}
				}
			} else if (r == 0) {
				/* Writer closed; keep waiting for new writers. */
			}
		} else {
			/* Keep presenting so the splash stays visible. */
			SDL_RenderPresent(ren);
		}
	}

	logline("INFO exit reason=QUIT cleanup");
	if (fifo_fd >= 0)
		close(fifo_fd);
	if (logo)
		SDL_DestroyTexture(logo);
	if (ren)
		SDL_DestroyRenderer(ren);
	if (win)
		SDL_DestroyWindow(win);
	IMG_Quit();
	SDL_Quit(); /* drops DRM master / KMSDRM resources */

	free(fifo_path);
	free(log_path);
	free(bg_path);
	free(msg_text);
	if (logfp)
		fclose(logfp);
	return 0;
}
