/*
 * panel_bridge.c - BUSICOM 141-PF front-panel bridge.
 *
 * A DPI-C shared library loaded into the xezim simulation (--dpi-lib).
 * The board latches one-shot printer events in the clock domain and the
 * simulator calls this bridge once per PANEL_TICK_CYCLES machine cycles
 * (~16ms of machine time):
 *
 *   dpi_panel_keys()                     -> 32-bit key mask (bit i =
 *                                           scancode 129+i held)
 *   dpi_panel_ctrl(evflags, hammer24, lamps)
 *     evflags  [2:0] = {red, advance_evt, hammer_evt}; [6:3] = drum pos
 *     hammer24 [23:20] = drum position at hammer time; [19:0] hammer word
 *     lamps    [2:0] = {negative, overflow, memory}
 *     returns  [3:0] precision, [7:4] rounding, [8] paper button
 *
 * The same library embeds a small HTTP server (pthread) that serves the
 * web front panel (host/web) and accepts key/switch events, so the whole
 * virtual platform is one process: simulator + bridge + web UI.
 *
 * Configuration is compile-time (set by scripts/run_system.sh):
 *   BUSICOM_WEB_DIR_PATH  directory with index.html/app.js/style.css
 *   BUSICOM_PORT          HTTP port (default 8080)
 *
 * Build: cc -O2 -shared -fPIC -pthread \
 *           -DBUSICOM_WEB_DIR_PATH='"/.../host/web"' \
 *           panel_bridge.c -o panel_bridge.so
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#ifndef BUSICOM_WEB_DIR_PATH
#define BUSICOM_WEB_DIR_PATH "/workspace/system/busicom_141pf/host/web"
#endif
#ifndef BUSICOM_PORT
#define BUSICOM_PORT 8080
#endif
#ifndef BUSICOM_FST_PATH
#define BUSICOM_FST_PATH "/workspace/system/busicom_141pf/work/system-verilator-8080/waveform.fst"
#endif
#define PAPER_ROWS 7
#define PAPER_COLS 18
#define NUM_COLS 15 /* numeric drum columns (hammer bits 3..17) */
#define CLOCK_HZ 740000U /* physical 4004 phase clock */
#define KEY_COUNT 32
#define KEY_BASE 129
#define HOLD_MS 250 /* front-panel key press hold time */
#define ADVANCE_TICKS 4 /* panel ticks the paper-advance button stays down */
#define QUIET_TICKS 32 /* idle ticks (no key/printer activity) before the */
/* machine is declared idle: covers >2 full drum character cycles so a */
/* print in progress is never mistaken for idle */
#define STATE_JSON_MAX 32768

/* ------------------------------------------------------------------ */
/* Shared front-panel state                                           */
/* ------------------------------------------------------------------ */
static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
/* Signaled whenever new work arrives (/press, /advance) so a parked
 * simulator thread can sleep with zero CPU instead of spinning. */
static pthread_cond_t work_cond = PTHREAD_COND_INITIALIZER;

/* pending key presses. Panel ticks arrive once per drum half-spin
 * (~spin machine cycles, see tb_top.sv). The firmware samples the
 * keyboard matrix from its main loop, whose period is not constant:
 * short while idle, with keyboard scans interleaved into printing. A key is
 * only registered if a keyboard scan reads its matrix row while it
 * is down, so a press is held for PRESENT_TICKS - one full worst-case
 * main-loop period, guaranteeing at least one sampling pass per press
 * regardless of phase - and followed by RELEASE_TICKS of no key before
 * the next press (several idle-period passes, so the firmware observes
 * one clean released scan and registers one click = one entry). The
 * queue absorbs the spacing: a human can keep typing; keys take effect
 * serially. */
#define QUEUE_CAP 64
/* Kintli $0b0-$0ff scans once per sector (two half-spin ticks), including
 * during printing. 64 ticks cover more than two full drum revolutions. */
#define PRESENT_TICKS 64
#define RELEASE_TICKS 64
/* press presentation states */
#define PS_IDLE 0
#define PS_PRESENT 1
#define PS_RELEASE 2
static struct {
    int code;
    int remaining;
} press_active[1];
static int present_state = PS_IDLE;
static int present_release;
static int press_queue[QUEUE_CAP];
static int press_head, press_count;

static int precision; /* decimal-point selector: 0,1,2,3,4,5,6,8 (no 7) */
static int rounding;  /* 0 float, 1 round, 8 truncate */
static int advance_ticks; /* remaining ticks the paper-advance button is down */

/* Busy tracking for the web UI: a transaction starts on /press or
 * /advance (busy=1) and ends after QUIET_TICKS consecutive ticks with
 * the key presenter idle, the press queue empty, and no hammer or
 * paper-advance events - i.e. the 4004 has finished the key and any
 * print it caused. The web UI reads `busy` from state.json to block
 * input and show a spinner while the machine is working. */
static int busy;
static atomic_int trace_active;
static int quiet_ticks;
static int ready; /* set by the simulation after the firmware boot interval */

static int lamp_memory, lamp_overflow, lamp_negative;
static int red_latch;
/* Retain each column's latest physical strike across HTTP polling intervals. */
static unsigned long strike_sequence;
static unsigned long strike_ids[PAPER_COLS];
static int strike_red[PAPER_COLS];
static char strike_chars[PAPER_COLS][5];
static char paper[PAPER_ROWS][PAPER_COLS][5]; /* utf-8 char cells */
static int paper_red[PAPER_ROWS];
static unsigned long paper_sequence; /* advances; gives visible rows stable IDs */
static char drum_row[PAPER_COLS][5]; /* drum window rendering */
static int drum_position;
static unsigned long drum_tick; /* one bridge sample per TEST half-spin */
static unsigned long pace_lag_ticks;

/* Interactive pacing is applied to the simulator, not synthesized in the
 * browser. Batch regressions leave BUSICOM_REALTIME unset and run freely. */
static void pace_drum_tick(void)
{
    static int initialized, enabled;
    static uint64_t period_ns, next_ns;
    if (!initialized) {
        const char *value = getenv("BUSICOM_REALTIME");
        const char *spin_text = getenv("BUSICOM_SPIN");
        unsigned long spin = spin_text ? strtoul(spin_text, NULL, 10) : 1481UL;
        enabled = value && !strcmp(value, "1") && spin > 0;
        period_ns = (uint64_t)spin * 8U * 1000000000U / CLOCK_HZ;
        initialized = 1;
    }
    if (!enabled) return;
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    uint64_t now_ns = (uint64_t)now.tv_sec * 1000000000U + now.tv_nsec;
    if (!next_ns || now_ns > next_ns + period_ns) {
        if (next_ns) {
            pthread_mutex_lock(&g_lock);
            pace_lag_ticks++;
            pthread_mutex_unlock(&g_lock);
        }
        next_ns = now_ns;
    }
    next_ns += period_ns;
    uint64_t delay = next_ns - now_ns;
    struct timespec sleep_for = { (time_t)(delay / 1000000000U),
                                  (long)(delay % 1000000000U) };
    nanosleep(&sleep_for, NULL);
}

/* ------------------------------------------------------------------ */

/* bounded printf-append: never lets *p pass buf+size */
static void appendf(char **p, size_t *left, const char *fmt, ...)
{
    if (*left <= 1)
        return;
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(*p, *left, fmt, ap);
    va_end(ap);
    if (n < 0)
        return;
    size_t written = (size_t)n < *left - 1 ? (size_t)n : *left - 1;
    *p += written;
    *left -= written;
}

static void set_cell(int row, int col, const char *s)
{
    snprintf(paper[row][col], sizeof(paper[row][col]), "%s", s);
}

static void clear_paper_row(int row)
{
    for (int c = 0; c < PAPER_COLS; c++)
        set_cell(row, c, " ");
    paper_red[row] = 0;
}

static void set_drum_char(int col, const char *s)
{
    snprintf(drum_row[col], sizeof(drum_row[col]), "%s", s);
}

static const char *digit_char(int pos)
{
    static const char *digits[13] = { "0", "1", "2", "3", "4", "5", "6",
                                      "7", "8", "9", ".", ".", "-" };
    return digits[pos];
}

static const char *sym_a_char(int pos)
{
    static const char *sym_a[13] = { "\u25c7", "+", "\u2212", "\u00d7",
                                     "\u00f7", "M+", "M-", "^", "=",
                                     "\u221a", "%", "C", "R" };
    return sym_a[pos];
}

static const char *sym_b_char(int pos)
{
    static const char *sym_b[13] = { "#", "*", "\u2160", "\u2161", "\u2162",
                                     "M+", "M-", "T", "K", "E", "Ex", "C",
                                     "M" };
    return sym_b[pos];
}

static void render_drum_row_at(int pos)
{
    for (int c = 0; c < NUM_COLS; c++)
        set_drum_char(c, digit_char(pos));
    set_drum_char(NUM_COLS, " ");
    set_drum_char(NUM_COLS + 1, sym_a_char(pos));
    set_drum_char(NUM_COLS + 2, sym_b_char(pos));
}

static void record_strike(int col, const char *ch)
{
    strike_ids[col] = ++strike_sequence;
    strike_red[col] = red_latch;
    snprintf(strike_chars[col], sizeof(strike_chars[col]), "%s", ch);
    set_cell(PAPER_ROWS - 1, col, ch);
}

static void hit_hammer_at(int pos, int bits20)
{
    int row = PAPER_ROWS - 1;
    for (int i = 0; i < NUM_COLS; i++)
        if ((bits20 >> (3 + i)) & 1)
            record_strike(i, digit_char(pos));
    if (bits20 & 1)
        record_strike(NUM_COLS + 1, sym_a_char(pos));
    if ((bits20 >> 1) & 1)
        record_strike(NUM_COLS + 2, sym_b_char(pos));
    paper_red[row] = paper_red[row] || red_latch;
}

static void advance_paper(void)
{
    paper_sequence++;
    for (int r = 0; r < PAPER_ROWS - 1; r++) {
        for (int c = 0; c < PAPER_COLS; c++)
            set_cell(r, c, paper[r + 1][c]);
        paper_red[r] = paper_red[r + 1];
    }
    clear_paper_row(PAPER_ROWS - 1);
    red_latch = 0;
}

/* ------------------------------------------------------------------ */
/* DPI entry points: called once per panel tick (~16ms machine time)  */
/* ------------------------------------------------------------------ */

/* On-demand simulation: returns nonzero when the 4004 has work to do -
 * a latched key press waiting in the queue, a key currently being
 * presented, a paper-advance in progress, or an unfinished transaction
 * (busy). The tick loop in tb_top.sv parks on dpi_wait_for_work()
 * (which sleeps with zero CPU and advances no sim time) until work
 * arrives. Called from SV, so it must be thread-safe. */
static int has_work_locked(void)
{
    return busy || press_count > 0 || present_state != PS_IDLE ||
           advance_ticks > 0;
}

int dpi_has_work(void)
{
    int work;

    pthread_mutex_lock(&g_lock);
    work = has_work_locked();
    pthread_mutex_unlock(&g_lock);
    return work;
}

/* Block the simulator thread until the bridge latches work. Uses a
 * condition variable: zero CPU while parked, wakes immediately on
 * /press or /advance. Must only be called when the tick loop is at a
 * safe parking point (firmware idle). */
void dpi_wait_for_work(void)
{
    pthread_mutex_lock(&g_lock);
    while (!has_work_locked())
        pthread_cond_wait(&work_cond, &g_lock);
    pthread_mutex_unlock(&g_lock);
}

int dpi_panel_keys(void)
{
    uint32_t mask = 0;

    pthread_mutex_lock(&g_lock);
    if (!ready) {
        pthread_mutex_unlock(&g_lock);
        return 0; /* retain queued presses until firmware can read them */
    }
    /* release countdown, then present the next queued press */
    if (present_state == 2) { /* release countdown */
        if (--present_release <= 0) {
            present_state = PS_IDLE;
        }
    }
    if (present_state == 0 && press_count > 0) {
        press_active[0].code = press_queue[press_head];
        press_active[0].remaining = PRESENT_TICKS;
        press_head = (press_head + 1) % QUEUE_CAP;
        press_count--;
        present_state = 1;
    }
    if (present_state == 1) {
        mask = UINT32_C(1) << (press_active[0].code - KEY_BASE);
        if (--press_active[0].remaining <= 0) {
            present_state = 2; /* hold elapsed: release */
            present_release = RELEASE_TICKS;
        }
    }
    pthread_mutex_unlock(&g_lock);
    return (int32_t)mask;
}

int dpi_panel_ready(void)
{
    pthread_mutex_lock(&g_lock);
    ready = 1;
    pthread_mutex_unlock(&g_lock);
    return 0;
}

int dpi_panel_ctrl(int evflags, int hammer24, int lamps)
{
    /* evflags: [0]=hammer_evt, [1]=advance_evt, [2]=red, [6:3]=drum pos,
     * [7]=key_seen (the firmware sampled the presented key) */
    int drum_pos = (evflags >> 3) & 0xF;
    int paper_btn;

    pthread_mutex_lock(&g_lock);

    render_drum_row_at(drum_pos);
    drum_position = drum_pos;
    drum_tick++;

    if (evflags & 0x1) /* hammer event: {drum pos, hammer word} latched */
        hit_hammer_at((hammer24 >> 20) & 0xF, hammer24 & 0xFFFFF);
    if (evflags & 0x2) /* paper advance event */
        advance_paper();
    if (evflags & 0x4) /* red ribbon level */
        red_latch = 1;

    lamp_memory = lamps & 0x1;
    lamp_overflow = (lamps >> 1) & 0x1;
    lamp_negative = (lamps >> 2) & 0x1;

    /* paper-advance button: held down for ADVANCE_TICKS ticks per click */
    paper_btn = advance_ticks > 0;
    if (advance_ticks > 0)
        advance_ticks--;

    /* busy tracking for the web UI: a transaction is active until the
     * key presenter is idle, the press queue is empty, and QUIET_TICKS
     * consecutive ticks pass with no hammer or paper-advance events. */
    if (evflags & 0x3) {
        quiet_ticks = 0;
    } else if (busy && press_count == 0 && present_state == PS_IDLE) {
        if (++quiet_ticks >= QUIET_TICKS) {
            busy = 0;
            atomic_store_explicit(&trace_active, 0, memory_order_relaxed);
        }
    } else {
        quiet_ticks = 0;
    }

    int live = ready;
    int controls = (paper_btn << 8) |
                   ((rounding & 0xF) << 4) | (precision & 0xF);
    pthread_mutex_unlock(&g_lock);
    if (live) pace_drum_tick();
    return controls;
}

/* The Verilator runner samples this flag to dump only active operations. */
int dpi_trace_active(void)
{
    return atomic_load_explicit(&trace_active, memory_order_relaxed);
}

/* ------------------------------------------------------------------ */
/* Minimal HTTP server                                                */
/* ------------------------------------------------------------------ */
static int http_write(int fd, const char *buf, size_t len)
{
    size_t off = 0;
    while (off < len) {
        ssize_t n = write(fd, buf + off, len - off);
        if (n <= 0)
            return -1;
        off += (size_t)n;
    }
    return 0;
}

/* the real decimal-point switch has 8 positions: 0,1,2,3,4,5,6,8
 * (user manual); anything else is rejected, keeping the old value */
static int valid_precision(int v)
{
    switch (v) {
    case 0: case 1: case 2: case 3: case 4: case 5: case 6: case 8:
        return v;
    default:
        return -1;
    }
}

/* bounded unsigned-to-decimal, returns chars written */
static size_t u64_dec(char *dst, size_t v)
{
    char tmp[24];
    size_t n = 0;
    do {
        tmp[n++] = (char)('0' + (v % 10));
        v /= 10;
    } while (v && n < sizeof(tmp));
    for (size_t i = 0; i < n; i++)
        dst[i] = tmp[n - 1 - i];
    return n;
}

enum ctype { CT_HTML, CT_CSS, CT_JS, CT_JSON, CT_TEXT };

static const char *ctype_str(enum ctype t)
{
    switch (t) {
    case CT_HTML:
        return "text/html; charset=utf-8\r\n";
    case CT_CSS:
        return "text/css; charset=utf-8\r\n";
    case CT_JS:
        return "application/javascript; charset=utf-8\r\n";
    case CT_JSON:
        return "application/json\r\n";
    default:
        return "text/plain; charset=utf-8\r\n";
    }
}

/* compose the response header from literal segments and one decimal
 * number; no printf-family involvement */
static void respond(int fd, enum ctype ct, const char *body, size_t len)
{
    static const char p1[] =
        "HTTP/1.1 200 OK\r\nContent-Type: ";
    static const char p2[] = "Content-Length: ";
    /* leading CRLF terminates the Content-Length line */
    static const char p3[] = "\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n";
    const char *ctext = ctype_str(ct);
    size_t ct_len = strlen(ctext);
    char hdr[256];
    size_t off = 0;

    if (sizeof(p1) + ct_len + sizeof(p2) + 24 + sizeof(p3) > sizeof(hdr))
        return;
    memcpy(hdr + off, p1, sizeof(p1) - 1);
    off += sizeof(p1) - 1;
    memcpy(hdr + off, ctext, ct_len);
    off += ct_len; /* ctext already ends with CRLF */
    memcpy(hdr + off, p2, sizeof(p2) - 1);
    off += sizeof(p2) - 1;
    off += u64_dec(hdr + off, len);
    memcpy(hdr + off, p3, sizeof(p3) - 1);
    off += sizeof(p3) - 1;

    if (http_write(fd, hdr, off) == 0)
        http_write(fd, body, len);
}

static void respond_text(int fd, const char *msg)
{
    respond(fd, CT_TEXT, msg, strlen(msg));
}

/* Web files are served by literal name from a directory handle opened
 * once - no request-controlled path strings are ever built. */
static void respond_file(int fd, const char *name, enum ctype ct)
{
    static DIR *dir;
    if (!dir) {
        dir = opendir(BUSICOM_WEB_DIR_PATH);
        if (!dir) {
            respond_text(fd, "web dir missing");
            return;
        }
    }
    int f = openat(dirfd(dir), name, O_RDONLY);
    if (f < 0) {
        respond_text(fd, "not found");
        return;
    }
    struct stat st;
    if (fstat(f, &st) != 0 || st.st_size > 4 * 1024 * 1024 ||
        !S_ISREG(st.st_mode)) {
        close(f);
        respond_text(fd, "not found");
        return;
    }
    char *body = malloc((size_t)st.st_size);
    if (!body) {
        close(f);
        respond_text(fd, "oom");
        return;
    }
    size_t off = 0;
    while (off < (size_t)st.st_size) {
        ssize_t n = read(f, body + off, (size_t)st.st_size - off);
        if (n <= 0)
            break;
        off += (size_t)n;
    }
    close(f);
    respond(fd, ct, body, off);
    free(body);
}

/* Surfer fetches the simulator's FST from its own browser origin. Stream the
 * file rather than buffering it: even a focused capture can exceed the web
 * panel's small static-file limit. The browser reloads it after a capture. */
static void respond_waveform(int fd, int head_only)
{
    int f = open(BUSICOM_FST_PATH, O_RDONLY);
    struct stat st;
    if (f < 0 || fstat(f, &st) != 0 || !S_ISREG(st.st_mode)) {
        if (f >= 0) close(f);
        static const char missing[] = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
        http_write(fd, missing, sizeof(missing) - 1);
        return;
    }
    char header[512];
    int n = snprintf(header, sizeof(header),
                     "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\n"
                     "Content-Length: %lld\r\nX-Waveform-Version: %lld.%09ld\r\n"
                     "Access-Control-Allow-Origin: *\r\n"
                     "Cache-Control: no-store\r\nConnection: close\r\n\r\n",
                     (long long)st.st_size, (long long)st.st_mtim.tv_sec,
                     st.st_mtim.tv_nsec);
    if (n > 0 && (size_t)n < sizeof(header) &&
        http_write(fd, header, (size_t)n) == 0) {
        if (head_only) { close(f); return; }
        char chunk[65536];
        off_t left = st.st_size;
        while (left > 0) {
            ssize_t got = read(f, chunk, left < (off_t)sizeof(chunk) ?
                               (size_t)left : sizeof(chunk));
            if (got <= 0 || http_write(fd, chunk, (size_t)got) != 0) break;
            left -= got;
        }
    }
    close(f);
}

/* state.json: paper rows are ["c0",..,"c17",red] arrays */
static void respond_state(int fd)
{
    char *body = malloc(STATE_JSON_MAX);
    if (!body) {
        respond_text(fd, "oom");
        return;
    }
    char *p = body;
    size_t left = STATE_JSON_MAX;

    pthread_mutex_lock(&g_lock);
    appendf(&p, &left,
            "{\"lamps\":{\"memory\":%d,\"overflow\":%d,\"negative\":%d},"
            "\"precision\":%d,\"rounding\":%d,\"busy\":%d,\"ready\":%d,"
            "\"drumTick\":%lu,\"drumPos\":%d,\"clockHz\":%u,\"paceLagTicks\":%lu,\"drumRow\":[",
            lamp_memory, lamp_overflow, lamp_negative, precision, rounding,
            busy || !ready, ready, drum_tick, drum_position, CLOCK_HZ, pace_lag_ticks);
    for (int c = 0; c < PAPER_COLS; c++)
        appendf(&p, &left, "%s\"%s\"", c ? "," : "", drum_row[c]);
    appendf(&p, &left, "],\"paper_sequence\":%lu,\"paper\":[", paper_sequence);
    for (int r = 0; r < PAPER_ROWS; r++) {
        appendf(&p, &left, "%s[", r ? "," : "");
        for (int c = 0; c < PAPER_COLS; c++)
            appendf(&p, &left, "%s\"%s\"", c ? "," : "", paper[r][c]);
        appendf(&p, &left, ",%d]", paper_red[r]);
    }
    appendf(&p, &left, "],\"strikes\":[");
    for (int c = 0; c < PAPER_COLS; c++)
        appendf(&p, &left, "%s{\"id\":%lu,\"red\":%d,\"char\":\"%s\"}",
                c ? "," : "", strike_ids[c], strike_red[c], strike_chars[c]);
    appendf(&p, &left, "]}");
    pthread_mutex_unlock(&g_lock);

    respond(fd, CT_JSON, body, (size_t)(p - body));
    free(body);
}

/* numeric JSON field lookup: finds "key":<number> */
static int json_int(const char *body, const char *key, int *out)
{
    char pat[64];
    snprintf(pat, sizeof(pat), "\"%s\"", key);
    const char *p = strstr(body, pat);
    if (!p)
        return 0;
    p = strchr(p + strlen(pat), ':');
    if (!p)
        return 0;
    p++;
    while (*p == ' ')
        p++;
    char *end = NULL;
    long v = strtol(p, &end, 10);
    if (end == p)
        return 0;
    *out = (int)v;
    return 1;
}

static void handle_client(int fd)
{
    char req[8192];
    size_t got = 0;
    ssize_t n;

    while (got < sizeof(req) - 1) {
        n = read(fd, req + got, sizeof(req) - 1 - got);
        if (n <= 0)
            return;
        got += (size_t)n;
        req[got] = '\0';
        if (strstr(req, "\r\n\r\n"))
            break;
    }

    /* headers and body can arrive in separate segments: drain up to
     * Content-Length more bytes so POST bodies are never truncated */
    const char *hdr_end = strstr(req, "\r\n\r\n");
    size_t want_body = 0;
    for (const char *p = req; hdr_end && p + 15 < hdr_end; p++) {
        if (strncasecmp(p, "content-length:", 15) == 0) {
            const char *d = p + 15;
            while (d < hdr_end && *d == ' ')
                d++;
            while (d < hdr_end && *d >= '0' && *d <= '9')
                want_body = want_body * 10 + (size_t)(*d++ - '0');
            break;
        }
    }
    if (want_body > 4096)
        want_body = 4096;
    while (hdr_end && got - (size_t)(hdr_end - req + 4) < want_body &&
           got < sizeof(req) - 1) {
        n = read(fd, req + got, sizeof(req) - 1 - got);
        if (n <= 0)
            break;
        got += (size_t)n;
        req[got] = '\0';
    }

    /* request line: METHOD SP TARGET SP VERSION CRLF (bounded copies) */
    char method[8] = "";
    char path[128] = "";
    const char *sp = strchr(req, ' ');
    if (!sp || (size_t)(sp - req) >= sizeof(method))
        return;
    memcpy(method, req, (size_t)(sp - req));
    method[sp - req] = '\0';
    const char *target = sp + 1;
    const char *sp2 = strchr(target, ' ');
    if (!sp2 || (size_t)(sp2 - target) >= sizeof(path))
        return;
    memcpy(path, target, (size_t)(sp2 - target));

    const char *body = strstr(req, "\r\n\r\n");
    body = body ? body + 4 : "";

    const char *q = strchr(path, '?');
    size_t plen = q ? (size_t)(q - path) : strlen(path);

    if (strcmp(method, "GET") == 0 ||
        (strcmp(method, "HEAD") == 0 && plen == 13 &&
         strncmp(path, "/waveform.fst", plen) == 0)) {
        if (plen == 1 && path[0] == '/') {
            respond_file(fd, "index.html", CT_HTML);
        } else if (plen == 14 && strncmp(path, "/tutorial.html", plen) == 0) {
            respond_file(fd, "tutorial.html", CT_HTML);
        } else if (plen == 11 && strncmp(path, "/state.json", plen) == 0) {
            respond_state(fd);
        } else if (plen == 13 && strncmp(path, "/waveform.fst", plen) == 0) {
            respond_waveform(fd, strcmp(method, "HEAD") == 0);
        } else if (plen == 7 && strncmp(path, "/app.js", plen) == 0) {
            respond_file(fd, "app.js", CT_JS);
        } else if (plen == 10 && strncmp(path, "/replay.js", plen) == 0) {
            respond_file(fd, "replay.js", CT_JS);
        } else if (plen == 12 && strncmp(path, "/waveform.js", plen) == 0) {
            respond_file(fd, "waveform.js", CT_JS);
        } else if (plen == 8 && strncmp(path, "/view.js", plen) == 0) {
            respond_file(fd, "view.js", CT_JS);
        } else if (plen == 21 && strncmp(path, "/manual-examples.json", plen) == 0) {
            respond_file(fd, "../../spec/reference/Unicom_141P_examples.json", CT_JSON);
        } else if (plen == 10 && strncmp(path, "/style.css", plen) == 0) {
            respond_file(fd, "style.css", CT_CSS);
        } else {
            respond_text(fd, "not found");
        }
        return;
    }

    if (strcmp(method, "POST") == 0) {
        if (plen == 6 && strncmp(path, "/press", plen) == 0) {
            int code = 0;
            int accepted = 0;
            json_int(body, "code", &code);
            pthread_mutex_lock(&g_lock);
            if (code >= KEY_BASE && code < KEY_BASE + KEY_COUNT &&
                press_count < QUEUE_CAP) {
                press_queue[(press_head + press_count) % QUEUE_CAP] = code;
                press_count++;
                accepted = 1;
                fprintf(stderr, "[press] code=%d count=%d\n", code,
                        press_count);
                /* start a transaction for the UI busy indicator */
                busy = 1;
                atomic_store_explicit(&trace_active, 1, memory_order_relaxed);
                quiet_ticks = 0;
                /* wake a parked simulator thread */
                pthread_cond_signal(&work_cond);
            }
            pthread_mutex_unlock(&g_lock);
            const char *reply = accepted ? "{\"ok\":true}" : "{\"ok\":false}";
            respond(fd, CT_JSON, reply, strlen(reply));
        } else if (plen == 8 && strncmp(path, "/advance", plen) == 0) {
            pthread_mutex_lock(&g_lock);
            advance_ticks = ADVANCE_TICKS;
            busy = 1;
            atomic_store_explicit(&trace_active, 1, memory_order_relaxed);
            quiet_ticks = 0;
            /* wake a parked simulator thread */
            pthread_cond_signal(&work_cond);
            pthread_mutex_unlock(&g_lock);
            respond(fd, CT_JSON, "{\"ok\":true}", 11);
        } else if (plen == 9 && strncmp(path, "/switches", plen) == 0) {
            int v;
            pthread_mutex_lock(&g_lock);
            if (json_int(body, "precision", &v)) {
                int ok = valid_precision(v);
                if (ok >= 0)
                    precision = ok;
            }
            if (json_int(body, "rounding", &v))
                rounding = (v == 0 || v == 1 || v == 8) ? v : rounding;
            pthread_mutex_unlock(&g_lock);
            respond(fd, CT_JSON, "{\"ok\":true}", 11);
        } else {
            respond_text(fd, "not found");
        }
        return;
    }
    respond_text(fd, "bad request");
}

static void *http_thread(void *arg)
{
    (void)arg;
    int port = BUSICOM_PORT;

    int srv = socket(AF_INET, SOCK_STREAM, 0);
    if (srv < 0) {
        perror("socket");
        return NULL;
    }
    int one = 1;
    setsockopt(srv, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    struct sockaddr_in addr = { 0 };
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_ANY);
    addr.sin_port = htons((uint16_t)port);
    if (bind(srv, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        perror("bind (web panel port busy?)");
        exit(EXIT_FAILURE);
    }
    listen(srv, 8);
    /* Operational note: the listener covers every local interface and the
     * responses are readable from any browser origin - the intended setup
     * for the containerized panel (the published port is the boundary).
     * When running directly on a shared host, keep the port firewalled. */
    fprintf(stderr, "[panel-bridge] web front panel on http://0.0.0.0:%d/\n",
            port);
    for (;;) {
        int fd = accept(srv, NULL, NULL);
        if (fd < 0)
            continue;
        handle_client(fd);
        close(fd);
    }
    return NULL;
}

__attribute__((constructor)) static void panel_bridge_init(void)
{
    for (int r = 0; r < PAPER_ROWS; r++)
        clear_paper_row(r);
    render_drum_row_at(0);
    pthread_t t;
    if (pthread_create(&t, NULL, http_thread, NULL) != 0)
        fprintf(stderr, "[panel-bridge] failed to start HTTP server\n");
    else
        pthread_detach(t);
}
