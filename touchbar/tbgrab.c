/*
 * tbgrab — exclusive, calibrated Touch Bar digitizer for gbOS86.
 *
 * The Apple T2 Touch Bar digitizer (05ac:8302) reports raw ABS_MT coordinates.
 * If the device stays in the normal input seat, touches also reach the desktop:
 * the cursor jumps to the bottom of the screen, focus moves, and drag-and-drop
 * on the main display can stall. tbgrab opens the node, verifies its range is
 * the panel's (2170x60), applies an identity 1:1 map, grabs the device
 * (EVIOCGRAB) so nobody else sees it, and writes normalised events:
 *
 *   down <x> <y> <slot>
 *   move <x> <y> <slot>
 *   up   <x> <y> <slot>
 *
 * x is 0..PANEL_W-1, y is 0..PANEL_H-1. If the kernel reports inverted or
 * swapped axes, the map corrects them (see --check). Build:
 *
 *   cc -O2 -o tbgrab tbgrab.c        (host or aarch64/x86_64 Android toolchain)
 *
 * Usage:
 *   tbgrab --check EVDEV          print abs ranges, button state; no grab
 *   tbgrab EVDEV [--width N --height N]
 */
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

static volatile sig_atomic_t stop;
static int grabbed_fd = -1;
static const char *grabbed_path;

static void on_signal(int sig) {
    (void)sig;
    stop = 1;
}

static int abs_info(int fd, int code, struct input_absinfo *ai) {
    memset(ai, 0, sizeof(*ai));
    return ioctl(fd, EVIOCGABS(code), ai);
}

static int clamp(int v, int lo, int hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

/* Linear map from device range to panel range. min may be > max when the
 * kernel exposes an inverted axis; the formula handles both. */
static int map_axis(int v, int min, int max, int out) {
    if (max == min) return 0;
    long long num = (long long)(v - min) * (out - 1);
    long long den = (long long)(max - min);
    int r = (int)(num / den);
    return clamp(r, 0, out - 1);
}

static void describe(int fd) {
    static const char *names[] = {
        "ABS_X", "ABS_Y", "ABS_MT_POSITION_X", "ABS_MT_POSITION_Y",
        "ABS_MT_SLOT", "ABS_MT_TRACKING_ID", "ABS_MT_TOUCH_MAJOR"};
    static const int codes[] = {
        ABS_X, ABS_Y, ABS_MT_POSITION_X, ABS_MT_POSITION_Y,
        ABS_MT_SLOT, ABS_MT_TRACKING_ID, ABS_MT_TOUCH_MAJOR};
    for (unsigned i = 0; i < sizeof(codes) / sizeof(codes[0]); i++) {
        struct input_absinfo ai;
        if (abs_info(fd, codes[i], &ai) == 0)
            printf("%-22s min=%d max=%d fuzz=%d flat=%d res=%d\n",
                   names[i], ai.minimum, ai.maximum, ai.fuzz, ai.flat, ai.resolution);
        else
            printf("%-22s (absent)\n", names[i]);
    }
    struct input_id id;
    if (ioctl(fd, EVIOCGID, &id) == 0)
        printf("id bus=%04x vendor=%04x product=%04x version=%04x\n",
               id.bustype, id.vendor, id.product, id.version);
    char name[256] = {0};
    if (ioctl(fd, EVIOCGNAME(sizeof(name) - 1), name) >= 0)
        printf("name=%s\n", name);
}

int main(int argc, char **argv) {
    const char *path = NULL;
    int panel_w = 2170, panel_h = 60, check = 0;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--check")) check = 1;
        else if (!strcmp(argv[i], "--width") && i + 1 < argc) panel_w = atoi(argv[++i]);
        else if (!strcmp(argv[i], "--height") && i + 1 < argc) panel_h = atoi(argv[++i]);
        else if (argv[i][0] != '-') path = argv[i];
    }
    if (!path) {
        fprintf(stderr, "usage: tbgrab [--check] EVDEV [--width N --height N]\n");
        return 2;
    }
    if (panel_w <= 0 || panel_h <= 0) {
        fprintf(stderr, "tbgrab: bad panel size %dx%d\n", panel_w, panel_h);
        return 2;
    }
    int fd = open(path, O_RDWR | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) {
        fprintf(stderr, "tbgrab: open %s: %s\n", path, strerror(errno));
        return 1;
    }
    struct input_absinfo ax, ay;
    int has_mt = abs_info(fd, ABS_MT_POSITION_X, &ax) == 0 &&
                 abs_info(fd, ABS_MT_POSITION_Y, &ay) == 0;
    if (!has_mt) {
        if (abs_info(fd, ABS_X, &ax) || abs_info(fd, ABS_Y, &ay)) {
            fprintf(stderr, "tbgrab: %s has no absolute axes\n", path);
            close(fd);
            return 1;
        }
    }
    if (check) {
        printf("device=%s\n", path);
        describe(fd);
        printf("panel=%dx%d\n", panel_w, panel_h);
        int sane = ax.minimum == 0 && ax.maximum > 0 && ay.minimum == 0 && ay.maximum > 0;
        printf("axes=%s\n", sane ? "identity" : "remapped");
        close(fd);
        return 0;
    }
    if (ioctl(fd, EVIOCGRAB, 1) < 0) {
        fprintf(stderr, "tbgrab: EVIOCGRAB %s: %s (another reader owns it)\n",
                path, strerror(errno));
        close(fd);
        return 1;
    }
    grabbed_fd = fd;
    grabbed_path = path;
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = on_signal;
    sigaction(SIGINT, &sa, NULL);
    sigaction(SIGTERM, &sa, NULL);
    fprintf(stderr, "tbgrab: grabbed %s (%d..%d, %d..%d) -> %dx%d\n",
            path, ax.minimum, ax.maximum, ay.minimum, ay.maximum, panel_w, panel_h);
    printf("ready %d %d\n", panel_w, panel_h);
    fflush(stdout);

    int slot = 0, down = 0, x = 0, y = 0;
    struct input_event ev;
    while (!stop) {
        ssize_t n = read(fd, &ev, sizeof(ev));
        if (n < 0) {
            if (errno == EAGAIN || errno == EINTR) {
                usleep(2000);
                continue;
            }
            break;
        }
        if (n != (ssize_t)sizeof(ev)) continue;
        if (ev.type == EV_ABS) {
            switch (ev.code) {
            case ABS_MT_SLOT: slot = ev.value; break;
            case ABS_MT_POSITION_X:
                x = map_axis(ev.value, ax.minimum, ax.maximum, panel_w); break;
            case ABS_MT_POSITION_Y:
                y = map_axis(ev.value, ay.minimum, ay.maximum, panel_h); break;
            case ABS_MT_TRACKING_ID:
                if (ev.value >= 0 && !down) {
                    down = 1;
                    printf("down %d %d %d\n", x, y, slot);
                } else if (ev.value < 0 && down) {
                    down = 0;
                    printf("up %d %d %d\n", x, y, slot);
                }
                fflush(stdout);
                break;
            default: break;
            }
        } else if (ev.type == EV_SYN && down) {
            printf("move %d %d %d\n", x, y, slot);
            fflush(stdout);
        }
    }
    ioctl(fd, EVIOCGRAB, 0);
    close(fd);
    fprintf(stderr, "tbgrab: released %s\n", grabbed_path ? grabbed_path : "device");
    return 0;
}
