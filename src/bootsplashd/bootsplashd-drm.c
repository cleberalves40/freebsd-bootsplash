/*
 * bootsplashd-drm — SDL2 KMSDRM backend for freebsd-bootsplash (PR-7).
 * Theme.toml geometry/colors, FreeBSD orb PNG, smooth progress bar, on-screen MSG
 * (SDL2_ttf + DejaVu), fade-out handoff before SDL_Quit releases DRM.
 */

#include <SDL.h>
#include <SDL_image.h>
#include <SDL_ttf.h>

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
#define DEFAULT_FONT "/usr/local/share/fonts/dejavu/DejaVuSans.ttf"

#define PROGRESS_SMOOTH_HZ 6.0f
#define PROGRESS_MAX_PCT_PER_SEC 45.0f
#define DRAIN_MAX_MS 2000
#define FADE_MS 500
#define MSG_FONT_PT 28

struct theme_cfg {
	float bar_x, bar_y, bar_w, bar_h;
	float msg_y;
	Uint8 bar_fg_r, bar_fg_g, bar_fg_b;
	Uint8 bar_bg_r, bar_bg_g, bar_bg_b;
	Uint8 msg_fg_r, msg_fg_g, msg_fg_b;
	char *background;
};

static char *fifo_path;
static char *log_path;
static char *bg_path;
static char *theme_name;
static char *font_path;
static char *msg_text;
static int progress_target;
static float progress_display;
static int create_fifo = 1;
static int dump_theme_only;
static int msg_dirty = 1;
static FILE *logfp;
static const char *exit_reason = "QUIT";
static struct theme_cfg theme;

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
	    "usage: bootsplashd-drm [-f fifo] [-l log] [-i background.png]\n"
	    "         [-t theme] [-F font.ttf] [--dump-theme] [--no-create]\n");
	exit(1);
}

static void
theme_defaults(struct theme_cfg *t)
{
	t->bar_x = 0.25f;
	t->bar_y = 0.78f;
	t->bar_w = 0.50f;
	t->bar_h = 0.02f;
	t->msg_y = 0.72f;
	t->bar_fg_r = 192;
	t->bar_fg_g = 16;
	t->bar_fg_b = 16;
	t->bar_bg_r = 32;
	t->bar_bg_g = 32;
	t->bar_bg_b = 32;
	t->msg_fg_r = 0xca;
	t->msg_fg_g = 0xd8;
	t->msg_fg_b = 0xd9;
	t->background = NULL;
}

static int
parse_hex_rgb(const char *s, Uint8 *r, Uint8 *g, Uint8 *b)
{
	unsigned int rv, gv, bv;

	if (s == NULL || s[0] != '#' || strlen(s) < 7)
		return -1;
	if (sscanf(s + 1, "%02x%02x%02x", &rv, &gv, &bv) != 3)
		return -1;
	*r = (Uint8)rv;
	*g = (Uint8)gv;
	*b = (Uint8)bv;
	return 0;
}

static char *
strip_quotes(char *s)
{
	size_t n;

	while (*s == ' ' || *s == '\t')
		s++;
	n = strlen(s);
	/* fgets keeps trailing \n; strip it or closing " never matches. */
	while (n > 0 && (s[n - 1] == ' ' || s[n - 1] == '\t' ||
	    s[n - 1] == '\r' || s[n - 1] == '\n')) {
		s[n - 1] = '\0';
		n--;
	}
	if (n >= 2 && s[0] == '"' && s[n - 1] == '"') {
		s[n - 1] = '\0';
		s++;
	}
	return s;
}

static const char *
resolve_theme_toml(const char *name)
{
	static char path[512];

	if (name == NULL || name[0] == '\0')
		return NULL;
	if (strchr(name, '/') != NULL) {
		snprintf(path, sizeof(path), "%s", name);
		if (access(path, R_OK) == 0)
			return path;
		snprintf(path, sizeof(path), "%s/theme.toml", name);
		if (access(path, R_OK) == 0)
			return path;
		return NULL;
	}
	snprintf(path, sizeof(path),
	    "/usr/local/share/freebsd-bootsplash/themes/%s/theme.toml", name);
	if (access(path, R_OK) == 0)
		return path;
	snprintf(path, sizeof(path), "themes/%s/theme.toml", name);
	if (access(path, R_OK) == 0)
		return path;
	return NULL;
}

static void
load_theme_file(const char *path, struct theme_cfg *t)
{
	FILE *fp;
	char line[512];
	char *eq, *key, *val;

	fp = fopen(path, "r");
	if (fp == NULL) {
		logline("WARN theme open %s: %s", path, strerror(errno));
		return;
	}
	logline("INFO theme file=%s", path);
	while (fgets(line, sizeof(line), fp) != NULL) {
		char *p = line;

		while (*p == ' ' || *p == '\t')
			p++;
		if (*p == '\0' || *p == '#' || *p == '[')
			continue;
		eq = strchr(p, '=');
		if (eq == NULL)
			continue;
		*eq = '\0';
		key = p;
		val = strip_quotes(eq + 1);
		/* trim key */
		{
			char *ke = key + strlen(key);
			while (ke > key && (ke[-1] == ' ' || ke[-1] == '\t'))
				*--ke = '\0';
		}
		if (strcmp(key, "background") == 0) {
			free(t->background);
			t->background = strdup(val);
		} else if (strcmp(key, "bar_x") == 0) {
			t->bar_x = strtof(val, NULL);
		} else if (strcmp(key, "bar_y") == 0) {
			t->bar_y = strtof(val, NULL);
		} else if (strcmp(key, "bar_w") == 0) {
			t->bar_w = strtof(val, NULL);
		} else if (strcmp(key, "bar_h") == 0) {
			t->bar_h = strtof(val, NULL);
		} else if (strcmp(key, "msg_y") == 0) {
			t->msg_y = strtof(val, NULL);
		} else if (strcmp(key, "bar_fg") == 0) {
			parse_hex_rgb(val, &t->bar_fg_r, &t->bar_fg_g, &t->bar_fg_b);
		} else if (strcmp(key, "bar_bg") == 0) {
			parse_hex_rgb(val, &t->bar_bg_r, &t->bar_bg_g, &t->bar_bg_b);
		} else if (strcmp(key, "msg_fg") == 0) {
			parse_hex_rgb(val, &t->msg_fg_r, &t->msg_fg_g, &t->msg_fg_b);
		}
	}
	fclose(fp);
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
	bar_bg->x = (int)(win_w * theme.bar_x);
	bar_bg->y = (int)(win_h * theme.bar_y);
	bar_bg->w = (int)(win_w * theme.bar_w);
	bar_bg->h = (int)(win_h * theme.bar_h);
	if (bar_bg->h < 8)
		bar_bg->h = 8;
}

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
	SDL_SetRenderDrawColor(ren, theme.bar_bg_r, theme.bar_bg_g, theme.bar_bg_b, 255);
	SDL_RenderFillRect(ren, &bar_bg);

	SDL_SetRenderTarget(ren, NULL);
	return scene;
}

static SDL_Texture *
render_msg_texture(SDL_Renderer *ren, TTF_Font *font)
{
	SDL_Surface *surf;
	SDL_Texture *tex;
	SDL_Color fg;

	if (font == NULL || msg_text == NULL || msg_text[0] == '\0')
		return NULL;
	fg.r = theme.msg_fg_r;
	fg.g = theme.msg_fg_g;
	fg.b = theme.msg_fg_b;
	fg.a = 255;
	surf = TTF_RenderUTF8_Blended(font, msg_text, fg);
	if (surf == NULL)
		return NULL;
	tex = SDL_CreateTextureFromSurface(ren, surf);
	SDL_FreeSurface(surf);
	return tex;
}

static void
paint(SDL_Renderer *ren, SDL_Texture *scene, SDL_Texture *msg_tex,
    int win_w, int win_h, float pct)
{
	SDL_Rect bar_bg, bar_fg, msg_dst;
	int tw = 0, th = 0;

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
		SDL_SetRenderDrawColor(ren, theme.bar_bg_r, theme.bar_bg_g,
		    theme.bar_bg_b, 255);
		SDL_RenderFillRect(ren, &bar_bg);
	}

	bar_geometry(win_w, win_h, &bar_bg);
	bar_fg = bar_bg;
	bar_fg.w = (int)(bar_bg.w * (pct / 100.0f) + 0.5f);
	if (bar_fg.w > 0) {
		SDL_SetRenderDrawColor(ren, theme.bar_fg_r, theme.bar_fg_g,
		    theme.bar_fg_b, 255);
		SDL_RenderFillRect(ren, &bar_fg);
	}

	if (msg_tex != NULL) {
		SDL_QueryTexture(msg_tex, NULL, NULL, &tw, &th);
		msg_dst.w = tw;
		msg_dst.h = th;
		msg_dst.x = (win_w - tw) / 2;
		msg_dst.y = (int)(win_h * theme.msg_y);
		SDL_RenderCopy(ren, msg_tex, NULL, &msg_dst);
	}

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
		msg_dirty = 1;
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

static void
fade_out(SDL_Renderer *ren, SDL_Texture *scene, SDL_Texture *msg_tex,
    int win_w, int win_h, float pct)
{
	Uint64 start = now_ms();
	Uint64 t;
	int alpha;

	logline("INFO fade_ms=%d", FADE_MS);
	SDL_SetRenderDrawBlendMode(ren, SDL_BLENDMODE_BLEND);
	for (;;) {
		SDL_Rect bar_bg, bar_fg, msg_dst;
		int tw = 0, th = 0;

		t = now_ms() - start;
		if (t >= FADE_MS)
			break;
		alpha = (int)((t * 255) / FADE_MS);
		if (alpha > 255)
			alpha = 255;

		if (scene != NULL)
			SDL_RenderCopy(ren, scene, NULL, NULL);
		else {
			SDL_SetRenderDrawColor(ren, 0, 0, 0, 255);
			SDL_RenderClear(ren);
		}
		bar_geometry(win_w, win_h, &bar_bg);
		SDL_SetRenderDrawColor(ren, theme.bar_bg_r, theme.bar_bg_g,
		    theme.bar_bg_b, 255);
		SDL_RenderFillRect(ren, &bar_bg);
		bar_fg = bar_bg;
		bar_fg.w = (int)(bar_bg.w * (pct / 100.0f) + 0.5f);
		if (bar_fg.w > 0) {
			SDL_SetRenderDrawColor(ren, theme.bar_fg_r, theme.bar_fg_g,
			    theme.bar_fg_b, 255);
			SDL_RenderFillRect(ren, &bar_fg);
		}
		if (msg_tex != NULL) {
			SDL_QueryTexture(msg_tex, NULL, NULL, &tw, &th);
			msg_dst.w = tw;
			msg_dst.h = th;
			msg_dst.x = (win_w - tw) / 2;
			msg_dst.y = (int)(win_h * theme.msg_y);
			SDL_RenderCopy(ren, msg_tex, NULL, &msg_dst);
		}
		SDL_SetRenderDrawColor(ren, 0, 0, 0, (Uint8)alpha);
		SDL_RenderFillRect(ren, NULL);
		SDL_RenderPresent(ren);
		SDL_Delay(8);
	}
	SDL_SetRenderDrawColor(ren, 0, 0, 0, 255);
	SDL_SetRenderDrawBlendMode(ren, SDL_BLENDMODE_NONE);
	SDL_RenderClear(ren);
	SDL_RenderPresent(ren);
}

int
main(int argc, char **argv)
{
	SDL_Window *win = NULL;
	SDL_Renderer *ren = NULL;
	SDL_Texture *logo = NULL;
	SDL_Texture *scene = NULL;
	SDL_Texture *msg_tex = NULL;
	SDL_Surface *surf = NULL;
	TTF_Font *font = NULL;
	int fifo_fd = -1;
	int done = 0;
	int win_w = 0, win_h = 0;
	char buf[512];
	size_t buflen = 0;
	int i;
	Uint64 last_ms;
	Uint64 drain_start_ms = 0;
	int draining = 0;
	const char *toml;

	theme_defaults(&theme);
	fifo_path = strdup(DEFAULT_FIFO);
	log_path = strdup(DEFAULT_LOG);
	bg_path = strdup(DEFAULT_BG);
	font_path = strdup(DEFAULT_FONT);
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
		} else if ((strcmp(argv[i], "-t") == 0 || strcmp(argv[i], "--theme") == 0) && i + 1 < argc) {
			free(theme_name);
			theme_name = strdup(argv[++i]);
		} else if ((strcmp(argv[i], "-F") == 0 || strcmp(argv[i], "--font") == 0) && i + 1 < argc) {
			free(font_path);
			font_path = strdup(argv[++i]);
		} else if (strcmp(argv[i], "--dump-theme") == 0) {
			dump_theme_only = 1;
		} else if (strcmp(argv[i], "--no-create") == 0) {
			create_fifo = 0;
		} else if (strcmp(argv[i], "-h") == 0 || strcmp(argv[i], "--help") == 0) {
			usage();
		} else {
			usage();
		}
	}

	if (theme_name != NULL) {
		toml = resolve_theme_toml(theme_name);
		if (toml != NULL)
			load_theme_file(toml, &theme);
		else
			logline("WARN theme not found: %s", theme_name);
	}
	if (theme.background != NULL && theme.background[0] != '\0') {
		free(bg_path);
		bg_path = strdup(theme.background);
	}

	if (dump_theme_only) {
		printf("background=%s\n", bg_path ? bg_path : "");
		printf("bar_x=%.4f bar_y=%.4f bar_w=%.4f bar_h=%.4f msg_y=%.4f\n",
		    theme.bar_x, theme.bar_y, theme.bar_w, theme.bar_h, theme.msg_y);
		printf("bar_fg=#%02x%02x%02x bar_bg=#%02x%02x%02x msg_fg=#%02x%02x%02x\n",
		    theme.bar_fg_r, theme.bar_fg_g, theme.bar_fg_b,
		    theme.bar_bg_r, theme.bar_bg_g, theme.bar_bg_b,
		    theme.msg_fg_r, theme.msg_fg_g, theme.msg_fg_b);
		printf("font=%s\n", font_path ? font_path : "");
		free(fifo_path);
		free(log_path);
		free(bg_path);
		free(theme_name);
		free(font_path);
		free(msg_text);
		free(theme.background);
		return 0;
	}

	setenv("SDL_VIDEODRIVER", "KMSDRM", 1);
	unsetenv("WAYLAND_DISPLAY");
	unsetenv("DISPLAY");

	if (ensure_fifo() != 0)
		return 2;

	/*
	 * Hold the FIFO open before SDL/DRM init. Early rc milestones (fs/devd)
	 * run while KMS is still coming up; without a reader, writers block the
	 * boot (Test #6 hang). vt agent opens RDWR immediately — match that.
	 */
	fifo_fd = open(fifo_path, O_RDWR | O_NONBLOCK);
	if (fifo_fd < 0) {
		logline("ERR open fifo: %s", strerror(errno));
		return 2;
	}

	logline("INFO start backend=drm fifo=%s image=%s theme=%s smooth=1 msg=1 fade_ms=%d fifo_held=1",
	    fifo_path, bg_path, theme_name ? theme_name : "-", FADE_MS);

	if (SDL_Init(SDL_INIT_VIDEO) != 0) {
		logline("ERR SDL_Init: %s", SDL_GetError());
		close(fifo_fd);
		return 3;
	}
	if ((IMG_Init(IMG_INIT_PNG) & IMG_INIT_PNG) == 0) {
		logline("ERR IMG_Init: %s", IMG_GetError());
		close(fifo_fd);
		SDL_Quit();
		return 3;
	}
	if (TTF_Init() != 0) {
		logline("WARN TTF_Init: %s (MSG disabled)", TTF_GetError());
	} else {
		font = TTF_OpenFont(font_path, MSG_FONT_PT);
		if (font == NULL)
			logline("WARN TTF_OpenFont %s: %s (MSG disabled)",
			    font_path, TTF_GetError());
	}

	win = SDL_CreateWindow("freebsd-bootsplash",
	    SDL_WINDOWPOS_UNDEFINED, SDL_WINDOWPOS_UNDEFINED,
	    0, 0, SDL_WINDOW_FULLSCREEN_DESKTOP);
	if (win == NULL) {
		logline("ERR SDL_CreateWindow: %s", SDL_GetError());
		if (font)
			TTF_CloseFont(font);
		TTF_Quit();
		IMG_Quit();
		SDL_Quit();
		close(fifo_fd);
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
		if (font)
			TTF_CloseFont(font);
		TTF_Quit();
		IMG_Quit();
		SDL_Quit();
		close(fifo_fd);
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

	last_ms = now_ms();
	msg_tex = render_msg_texture(ren, font);
	msg_dirty = 0;
	paint(ren, scene, msg_tex, win_w, win_h, progress_display);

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

		if (msg_dirty) {
			if (msg_tex)
				SDL_DestroyTexture(msg_tex);
			msg_tex = render_msg_texture(ren, font);
			msg_dirty = 0;
		}

		t = now_ms();
		dt = (float)(t - last_ms) / 1000.0f;
		last_ms = t;
		smooth_progress(dt);
		paint(ren, scene, msg_tex, win_w, win_h, progress_display);

		if (draining) {
			if (fabsf(progress_display - (float)progress_target) < 0.2f ||
			    (now_ms() - drain_start_ms) >= DRAIN_MAX_MS)
				done = 1;
		}
	}

	if (ren != NULL)
		fade_out(ren, scene, msg_tex, win_w, win_h, progress_display);

	if (fifo_fd >= 0)
		close(fifo_fd);
	if (msg_tex)
		SDL_DestroyTexture(msg_tex);
	if (scene)
		SDL_DestroyTexture(scene);
	if (logo)
		SDL_DestroyTexture(logo);
	if (ren)
		SDL_DestroyRenderer(ren);
	if (win)
		SDL_DestroyWindow(win);
	if (font)
		TTF_CloseFont(font);
	TTF_Quit();
	IMG_Quit();
	SDL_Quit();
	logline("INFO exit reason=%s drm_released=1 display=%.1f target=%d",
	    exit_reason, progress_display, progress_target);

	free(fifo_path);
	free(log_path);
	free(bg_path);
	free(theme_name);
	free(font_path);
	free(msg_text);
	free(theme.background);
	if (logfp)
		fclose(logfp);
	return 0;
}
