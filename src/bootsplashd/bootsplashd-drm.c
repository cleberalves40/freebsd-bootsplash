/*
 * bootsplashd-drm — SDL2 KMSDRM backend for freebsd-bootsplash (PR-4 / Test #2).
 * Draws FreeBSD orb PNG + progress bar; reads FIFO protocol.
 * Progress fill is interpolated every frame to avoid stepwise flicker.
 * On QUIT/VERBOSE: SDL_Quit() releases DRM.
 */

#include <SDL.h>
#include <SDL_image.h>

#include <errno.h>
#include <fcntl.h>
#include <math.h>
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

/* Exponential smoothing rate (higher = snappier). */
#define PROGRESS_SMOOTH_HZ 6.0f
/* Cap linear catch-up so long jumps still look continuous. */
#define PROGRESS_MAX_PCT_PER_SEC 45.0f
/* Max time to ease the bar to 100% after QUIT before forcing exit. */
#define DRAIN_MAX_MS 2000

static char *fifo_path;
static char *log_path;
static char *bg_path;
static char *msg_text;
static int progress_target;
static float progress_display;
static int create_fifo = 1;
static FILE *logfp;
static const char *exit_reason = "QUIT";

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
bar_geometry(int win_w, int win_h, SDL_Rect *bar_bg)
{
	bar_bg->x = (int)(win_w * 0.25f);
	bar_bg->y = (int)(win_h * 0.78f);
	bar_bg->w = (int)(win_w * 0.50f);
	bar_bg->h = (int)(win_h * 0.02f);
	if (bar_bg->h < 8)
		bar_bg->h = 8;
}

/*
 * Build a static scene (black + orb + empty bar track) once.
 * Each frame only composites that texture and the fill — avoids re-clear
 * flicker and repeated logo scaling.
 */
static SDL_Texture *
build_scene(SDL_Renderer *ren, SDL_Texture *logo, int win_w, int win_h)
{
	SDL_Texture *scene;
	SDL_Rect dst, bar_bg;
	int lw = 0, lh = 0;

	scene = SDL_CreateTexture(ren, SDL_PIXELFORMAT_RGBA8888,
	    SDL_TEXTUREACCESS_TARGET, win_w, win_h);
	if (scene == NULL)
		return NULL;

	SDL_SetRenderTarget(ren, scene);
	SDL_SetRenderDrawColor(ren, 0, 0, 0, 255);
	SDL_RenderClear(ren);

	if (logo != NULL) {
		SDL_QueryTexture(logo, NULL, NULL, &lw, &lh);
		if (lw > 0 && lh > 0) {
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

	bar_geometry(win_w, win_h, &bar_bg);
	SDL_SetRenderDrawColor(ren, 32, 32, 32, 255);
	SDL_RenderFillRect(ren, &bar_bg);

	SDL_SetRenderTarget(ren, NULL);
	return scene;
}

static void
paint(SDL_Renderer *ren, SDL_Texture *scene, int win_w, int win_h, float pct)
{
	SDL_Rect bar_bg, bar_fg;

	if (pct < 0.0f)
		pct = 0.0f;
	if (pct > 100.0f)
		pct = 100.0f;

	if (scene != NULL) {
		SDL_RenderCopy(ren, scene, NULL, NULL);
	} else {
		SDL_SetRenderDrawColor(ren, 0, 0, 0, 255);
		SDL_RenderClear(ren);
		bar_geometry(win_w, win_h, &bar_bg);
		SDL_SetRenderDrawColor(ren, 32, 32, 32, 255);
		SDL_RenderFillRect(ren, &bar_bg);
	}

	bar_geometry(win_w, win_h, &bar_bg);
	bar_fg = bar_bg;
	bar_fg.w = (int)(bar_bg.w * (pct / 100.0f) + 0.5f);
	if (bar_fg.w > 0) {
		SDL_SetRenderDrawColor(ren, 192, 16, 16, 255);
		SDL_RenderFillRect(ren, &bar_fg);
	}

	(void)msg_text;
	SDL_RenderPresent(ren);
}

static void
smooth_progress(float dt)
{
	float delta;
	float max_step;
	float alpha;

	if (dt <= 0.0f)
		dt = 1.0f / 60.0f;
	if (dt > 0.1f)
		dt = 0.1f;

	delta = (float)progress_target - progress_display;
	if (fabsf(delta) < 0.05f) {
		progress_display = (float)progress_target;
		return;
	}

	/* Exponential ease toward target, capped in %/s for long jumps. */
	alpha = 1.0f - expf(-PROGRESS_SMOOTH_HZ * dt);
	max_step = PROGRESS_MAX_PCT_PER_SEC * dt;
	delta *= alpha;
	if (delta > max_step)
		delta = max_step;
	if (delta < -max_step)
		delta = -max_step;
	progress_display += delta;
}

static int
handle_line(char *line)
{
	if (strncmp(line, "QUIT", 4) == 0) {
		logline("RX QUIT");
		exit_reason = "QUIT";
		return 1;
	}
	if (strncmp(line, "VERBOSE", 7) == 0) {
		logline("RX VERBOSE");
		exit_reason = "VERBOSE";
		return 1;
	}
	if (strncmp(line, "PROGRESS ", 9) == 0) {
		progress_target = atoi(line + 9);
		if (progress_target < 0)
			progress_target = 0;
		if (progress_target > 100)
			progress_target = 100;
		logline("RX PROGRESS %d", progress_target);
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

static Uint64
now_ms(void)
{
	return SDL_GetTicks64();
}

int
main(int argc, char **argv)
{
	SDL_Window *win = NULL;
	SDL_Renderer *ren = NULL;
	SDL_Texture *logo = NULL;
	SDL_Texture *scene = NULL;
	SDL_Surface *surf = NULL;
	int fifo_fd = -1;
	int done = 0;
	int win_w = 0, win_h = 0;
	char buf[512];
	size_t buflen = 0;
	int i;
	Uint64 last_ms;
	Uint64 drain_start_ms = 0;
	int draining = 0;

	fifo_path = strdup(DEFAULT_FIFO);
	log_path = strdup(DEFAULT_LOG);
	bg_path = strdup(DEFAULT_BG);
	msg_text = strdup("ready");
	progress_target = 0;
	progress_display = 0.0f;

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
	unsetenv("WAYLAND_DISPLAY");
	unsetenv("DISPLAY");

	if (ensure_fifo() != 0)
		return 2;

	logline("INFO start backend=drm fifo=%s image=%s smooth=1", fifo_path, bg_path);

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
		ren = SDL_CreateRenderer(win, -1, SDL_RENDERER_ACCELERATED);
	if (ren == NULL)
		ren = SDL_CreateRenderer(win, -1, 0);
	if (ren == NULL) {
		logline("ERR SDL_CreateRenderer: %s", SDL_GetError());
		SDL_DestroyWindow(win);
		IMG_Quit();
		SDL_Quit();
		return 3;
	}
	SDL_SetRenderDrawBlendMode(ren, SDL_BLENDMODE_NONE);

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

	scene = build_scene(ren, logo, win_w, win_h);
	if (scene == NULL)
		logline("WARN build_scene failed; using fallback clear");

	fifo_fd = open(fifo_path, O_RDWR | O_NONBLOCK);
	if (fifo_fd < 0) {
		logline("ERR open fifo: %s", strerror(errno));
		done = 1;
	}

	last_ms = now_ms();
	paint(ren, scene, win_w, win_h, progress_display);

	while (!done) {
		SDL_Event ev;
		struct pollfd pfd;
		int n;
		Uint64 t;
		float dt;

		while (SDL_PollEvent(&ev)) {
			if (ev.type == SDL_QUIT) {
				exit_reason = "QUIT";
				done = 1;
			}
			if (ev.type == SDL_KEYDOWN && ev.key.keysym.sym == SDLK_ESCAPE) {
				exit_reason = "VERBOSE";
				logline("INFO Esc → VERBOSE handoff");
				done = 1;
			}
		}

		pfd.fd = fifo_fd;
		pfd.events = POLLIN;
		/* Short poll so we keep animating ~60fps even without FIFO traffic. */
		n = poll(&pfd, (fifo_fd >= 0) ? 1 : 0, 8);
		if (n > 0 && (pfd.revents & POLLIN)) {
			char tmp[256];
			ssize_t r = read(fifo_fd, tmp, sizeof(tmp));
			if (r > 0) {
				size_t j;
				for (j = 0; j < (size_t)r; j++) {
					if (tmp[j] == '\n' || buflen >= sizeof(buf) - 1) {
						buf[buflen] = '\0';
						if (buflen > 0 && handle_line(buf)) {
							/* Let the bar ease to 100% before exit. */
							if (!draining) {
								draining = 1;
								drain_start_ms = now_ms();
								progress_target = 100;
							}
						}
						buflen = 0;
					} else if (tmp[j] != '\r') {
						buf[buflen++] = tmp[j];
					}
				}
			}
		}

		t = now_ms();
		dt = (float)(t - last_ms) / 1000.0f;
		last_ms = t;
		smooth_progress(dt);
		paint(ren, scene, win_w, win_h, progress_display);

		if (draining) {
			if (fabsf(progress_display - (float)progress_target) < 0.2f ||
			    (now_ms() - drain_start_ms) >= DRAIN_MAX_MS)
				done = 1;
		}
	}

	/* One black frame before dropping KMSDRM master — cleaner handoff to Ly. */
	if (ren != NULL) {
		SDL_SetRenderDrawColor(ren, 0, 0, 0, 255);
		SDL_RenderClear(ren);
		SDL_RenderPresent(ren);
	}

	if (fifo_fd >= 0)
		close(fifo_fd);
	if (scene)
		SDL_DestroyTexture(scene);
	if (logo)
		SDL_DestroyTexture(logo);
	if (ren)
		SDL_DestroyRenderer(ren);
	if (win)
		SDL_DestroyWindow(win);
	IMG_Quit();
	SDL_Quit();
	logline("INFO exit reason=%s drm_released=1 display=%.1f target=%d",
	    exit_reason, progress_display, progress_target);

	free(fifo_path);
	free(log_path);
	free(bg_path);
	free(msg_text);
	if (logfp)
		fclose(logfp);
	return 0;
}
