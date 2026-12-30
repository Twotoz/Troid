#include "troid_menu.h"
#include <stdio.h>
#include <string.h>

/* The channel table of rf.c (test_troid.c compares them). */
static const uint16_t FREQ[MENU_CHANNELS] = {
    5658, 5695, 5732, 5769, 5806, 5843, 5880, 5917,
    5865, 5845, 5825, 5805, 5785, 5765, 5745, 5725,
    5733, 5752, 5771, 5790, 5809, 5828, 5847, 5866,
    5705, 5685, 5665, 5645, 5885, 5905, 5925, 5945,
    5740, 5760, 5780, 5800, 5820, 5840, 5860, 5880,
    5362, 5399, 5436, 5473, 5510, 5547, 5584, 5621,
};
static const char BANDS[7] = "RABEFL";
enum { BG_VIDEO, BG_DIM, BG_BAR, BG_BLACK };
enum { FG_WHITE, FG_GREY, FG_LIGHT, FG_DARK = 7 };
enum { PAGE_MAIN, PAGE_RECEIVERS, PAGE_SETTINGS };
enum { IT_CHANNEL, IT_BAND, IT_MODE, IT_SCAN, IT_RECEIVERS, IT_SETTINGS, IT_EXIT, MAIN_ITEMS };
enum { IT_DEMOD, IT_GAIN, IT_AFC, IT_KEEP, IT_ADAPT, IT_OVERLAY, IT_JOYSTICK, IT_CAL, IT_FULL, IT_BACK, SET_ITEMS };
#define SCAN_STEP_MS 500u          /* the C5s take a channel command every 300 ms */
#define SCAN_MIN_Q 16u             /* of 49: a third of the line syncs */

void menu_init(menu_t *m, const menu_cfg_t *saved)
{
    memset(m, 0, sizeof *m);
    m->cfg = (menu_cfg_t){MENU_CFG_VERSION, 8, 2, MENU_GAIN_LEVEL, 1, 1, 1, 1, 0};
    if (saved && saved->version == MENU_CFG_VERSION && saved->channel < MENU_CHANNELS && saved->mode < 3u && saved->gain < MENU_GAINS && saved->demod < 3u)
        m->cfg = *saved;
}

static void set_channel(menu_t *m, unsigned ch)
{
    m->cfg.channel = (uint8_t)(ch % MENU_CHANNELS);
    m->toast_until = m->now + 2000u;
}
static void scan_stop(menu_t *m, uint8_t ch) { m->scanning = false; set_channel(m, ch); }
static uint8_t step(uint8_t v, unsigned n, int d) { return (uint8_t)((v + n + (unsigned)d) % n); }

static void change(menu_t *m, int d)   /* the selected value one up or down */
{
    menu_cfg_t *c = &m->cfg;
    if (m->page == PAGE_MAIN) switch (m->cursor) {
        case IT_CHANNEL: if (!m->scanning) set_channel(m, (c->channel & 0x38u) | step(c->channel & 7u, 8, d)); break;
        case IT_BAND: if (!m->scanning) set_channel(m, (unsigned)step(c->channel >> 3, 6, d) << 3 | (c->channel & 7u)); break;
        case IT_MODE: c->mode = step(c->mode, 3, d); break;
        default: break;
    } else if (m->page == PAGE_SETTINGS) switch (m->cursor) {
        case IT_DEMOD: c->demod = step(c->demod, 3, d); break;
        case IT_GAIN: c->gain = step(c->gain, MENU_GAINS, d); break;
        case IT_AFC: c->afc ^= 1u; break;
        case IT_KEEP: c->keep_lock ^= 1u; break;
        case IT_ADAPT: c->adapt ^= 1u; break;
        case IT_OVERLAY: c->overlay ^= 1u; break;
        default: break;
    }
}

static void go(menu_t *m, uint8_t page, uint8_t cursor) { m->page = page; m->cursor = cursor; m->full_arm_until = 0; }

void menu_key(menu_t *m, int key)
{
    if (key == KEY_NONE) return;
    if (m->learn) { m->learn = 0; return; }
    if (!m->open) {
        if (key == KEY_PRESS || key == KEY_LONG) { m->open = true; go(m, PAGE_MAIN, IT_CHANNEL); }
        else if (m->scanning) scan_stop(m, m->scan_from);
        else if (key == KEY_UP || key == KEY_RIGHT) set_channel(m, m->cfg.channel + 1u);
        else set_channel(m, m->cfg.channel + MENU_CHANNELS - 1u);
        return;
    }
    const uint8_t items = m->page == PAGE_MAIN ? MAIN_ITEMS : m->page == PAGE_SETTINGS ? SET_ITEMS : 1;
    switch (key) {
    case KEY_LONG: m->open = false; break;
    case KEY_UP: m->cursor = step(m->cursor, items, -1); break;
    case KEY_DOWN: m->cursor = step(m->cursor, items, 1); break;
    case KEY_LEFT: change(m, -1); break;
    case KEY_RIGHT: change(m, 1); break;
    default:   /* press */
        if (m->page == PAGE_RECEIVERS) go(m, PAGE_MAIN, IT_RECEIVERS);
        else if (m->page == PAGE_MAIN) switch (m->cursor) {
            case IT_SCAN:
                if (m->scanning) scan_stop(m, m->scan_from);
                else {
                    m->scanning = true; m->scan_from = m->scan_best = m->cfg.channel; m->scan_q = 0;
                    m->scan_ch = 0; m->cfg.channel = 0; m->scan_at = m->now;
                }
                break;
            case IT_RECEIVERS: go(m, PAGE_RECEIVERS, 0); break;
            case IT_SETTINGS: go(m, PAGE_SETTINGS, 0); break;
            case IT_EXIT: m->open = false; break;
            default: change(m, 1); break;
        } else switch (m->cursor) {
            case IT_JOYSTICK: menu_learn_start(m); break;
            case IT_CAL: ++m->cal_seq; m->cal_until = m->now + 3000u; break;
            case IT_FULL:   /* takes minutes: press twice */
                if (m->full_arm_until && m->now < m->full_arm_until) { ++m->full_seq; m->full_arm_until = 0; m->cal_until = m->now + 3000u; }
                else m->full_arm_until = m->now + 4000u;
                break;
            case IT_BACK: go(m, PAGE_MAIN, IT_SETTINGS); break;
            default: change(m, 1); break;
        }
    }
}

void menu_tick(menu_t *m, uint32_t now_ms)
{
    m->now = now_ms;
    if (!m->scanning || now_ms - m->scan_at < SCAN_STEP_MS) return;
    m->scan_at = now_ms;
    if (m->st_ok && m->st.sync_q > m->scan_q) { m->scan_q = m->st.sync_q; m->scan_best = m->scan_ch; }
    if (++m->scan_ch < MENU_CHANNELS) m->cfg.channel = m->scan_ch;
    else scan_stop(m, m->scan_q >= SCAN_MIN_Q ? m->scan_best : m->scan_from);
}

uint8_t menu_settings(const menu_t *m)
{
    const menu_cfg_t *c = &m->cfg;
    return (uint8_t)(m->cfg.mode | (m->cfg.keep_lock ? TROID_SET_KEEP_LOCK : 0) | (m->cfg.adapt ? TROID_SET_ADAPT : 0) | TROID_SET_OSD |
                     c->demod * TROID_SET_DEMOD);
}

unsigned menu_frames(const menu_t *m, uint8_t out[20])
{
    static const uint8_t gain[MENU_GAINS] = {0, FPGA_GAIN_ULTRA, 2};
    unsigned n = troid_put_frame(out, 'C', m->cfg.channel);
    n += troid_put_frame(out + n, 'G', gain[m->cfg.gain]);
    n += troid_put_frame(out + n, 'A', m->cfg.afc);
    n += troid_put_frame(out + n, 'F', m->cal_seq & 0x7fu);
    n += troid_put_frame(out + n, 'B', m->full_seq & 0x7fu);
    return n;
}

/* ---- drawing --------------------------------------------------------- */
static void text(menu_t *m, unsigned row, unsigned col, unsigned width, unsigned bg, unsigned fg, const char *s)
{
    for (unsigned k = 0; k < width && col + k < MENU_COLS; ++k) {
        const char c = *s ? *s++ : ' ';
        m->cell[row * MENU_COLS + col + k] = (uint16_t)(bg << 10 | fg << 7 | (unsigned)(c & 0x7f));
    }
}

#define COL 16u
#define WIDTH 34u
static void item(menu_t *m, unsigned k, const char *name, const char *value)
{
    char b[WIDTH + 1];
    const bool sel = m->cursor == k;
    snprintf(b, sizeof b, " %-15s%16s  ", name, value);
    text(m, 5u + k, COL, WIDTH, sel ? BG_BAR : BG_DIM, FG_WHITE, b);
}
static void head(menu_t *m, const char *title) { char b[WIDTH + 1]; snprintf(b, sizeof b, " %-32s", title); text(m, 3, COL, WIDTH, BG_BLACK, FG_LIGHT, b); text(m, 4, COL, WIDTH, BG_DIM, FG_WHITE, ""); }
static const char *onoff(bool v) { return v ? "On" : "Off"; }

static void receiver_row(menu_t *m, unsigned k, const char *name, bool alive, bool used, unsigned weight, unsigned total)
{
    char b[WIDTH + 1], bar[11] = "..........";
    const unsigned share = total ? weight * 100u / total : 0;
    for (unsigned i = 0; i < share / 10u; ++i) bar[i] = '=';
    if (!alive) snprintf(b, sizeof b, " %s  no IQ", name);
    else if (!used) snprintf(b, sizeof b, " %s  not used", name);
    else snprintf(b, sizeof b, " %s  %s %3u %%", name, bar, share);
    text(m, 5u + k, COL, WIDTH, BG_DIM, FG_WHITE, b);
}

static void draw_learn(menu_t *m)
{
    static const char *const names[5] = {"UP", "DOWN", "LEFT", "RIGHT", "PRESS (push it in)"};
    char b[WIDTH + 1];
    head(m, "JOYSTICK");
    if (m->learn == 1u || m->learn_release) snprintf(b, sizeof b, " Let go of the joystick");
    else snprintf(b, sizeof b, " Hold %s", names[m->learn - 2u]);
    text(m, 5, COL, WIDTH, BG_BAR, FG_WHITE, b);
    if (m->learn_same) snprintf(b, sizeof b, " Already used, try again");
    else snprintf(b, sizeof b, " %u of 5 learned", m->learn < 2u ? 0u : m->learn - 2u);
    text(m, 6, COL, WIDTH, BG_DIM, FG_GREY, b);
}

void menu_draw(menu_t *m)
{
    static const char *const modes[3] = {"Single", "Diversity", "Trifusion"};
    static const char *const gains[MENU_GAINS] = {"Level", "Ultra", "RSSI"};
    char b[MENU_COLS + 1], ch[8];
    const menu_cfg_t *c = &m->cfg;
    const uint8_t f = m->st.flags;
    for (unsigned k = 0; k < MENU_CELLS; ++k) m->cell[k] = ' ';
    snprintf(ch, sizeof ch, "%c%u", BANDS[c->channel >> 3 & 7u], (c->channel & 7u) + 1u);
    const bool locked = m->st_ok && (f & TROID_F_LOCKED);
    if (c->overlay || m->open || m->scanning || m->now < m->toast_until) {
        snprintf(b, sizeof b, " %s %u ", ch, FREQ[c->channel]);
        text(m, 1, 3, 9, BG_DIM, FG_WHITE, b);
    }
    if (m->scanning) { snprintf(b, sizeof b, " Scan %2u/48 ", m->scan_ch + 1u); text(m, 1, 27, 12, BG_DIM, FG_WHITE, b); }
    else if (m->st_ok && !locked) text(m, 1, 27, 11, BG_DIM, FG_WHITE, " NO SIGNAL ");
    if (m->st_ok && m->st.proto != TROID_PROTO) text(m, 2, 21, 24, BG_BLACK, FG_WHITE, " UPDATE FPGA + ALL C5S ");
    if (m->busy) text(m, 18, 25, 15, BG_DIM, FG_WHITE, " Calibrating.. ");
    if (m->learn) { draw_learn(m); return; }
    if (!m->open) return;
    if (m->page == PAGE_MAIN) {
        head(m, "TROID");
        item(m, IT_CHANNEL, "Channel", ch);
        snprintf(b, sizeof b, "%c", BANDS[c->channel >> 3 & 7u]); item(m, IT_BAND, "Band", b);
        item(m, IT_MODE, "Mode", modes[c->mode]);
        item(m, IT_SCAN, "Scan", m->scanning ? "Stop" : "Start");
        item(m, IT_RECEIVERS, "Receivers", ">");
        item(m, IT_SETTINGS, "Settings", ">");
        item(m, IT_EXIT, "Exit", "");
    } else if (m->page == PAGE_SETTINGS) {
        head(m, "SETTINGS");
        static const char *const demods[3] = {"Auto", "Sharp", "Rescue"};
        item(m, IT_DEMOD, "Demodulator", demods[c->demod]);
        item(m, IT_GAIN, "Gain", gains[c->gain]);
        item(m, IT_AFC, "AFC", onoff(c->afc));
        item(m, IT_KEEP, "Keep lock", onoff(c->keep_lock));
        item(m, IT_ADAPT, "Adaptive sync", onoff(c->adapt));
        item(m, IT_OVERLAY, "Channel label", onoff(c->overlay));
        item(m, IT_JOYSTICK, "Joystick", "Learn");
        item(m, IT_CAL, "Calibrate", m->now < m->cal_until ? "Sent" : "Start");
        item(m, IT_FULL, "Full calibr.", m->full_arm_until && m->now < m->full_arm_until ? "Press again" : "Start");
        item(m, IT_BACK, "Back", "");
    } else {
        const unsigned total = (unsigned)m->st.w[0] + m->st.w[1] + m->st.w[2];
        head(m, "RECEIVERS");
        receiver_row(m, 0, "1", m->st_ok, true, m->st.w[0], total);
        receiver_row(m, 1, "2", f & TROID_F_ALIVE_B, f & TROID_F_EN_B && c->mode >= 1, m->st.w[1], total);
        receiver_row(m, 2, "3", f & TROID_F_ALIVE_C, f & TROID_F_EN_C && c->mode >= 2, m->st.w[2], total);
        if (locked) snprintf(b, sizeof b, " Video %s, %s", f & TROID_F_PAL ? "PAL" : "NTSC", f & TROID_F_SHARP ? "sharp" : "rescue"); else snprintf(b, sizeof b, " No video");
        text(m, 8, COL, WIDTH, BG_DIM, FG_GREY, b);
        if (m->cn_ok) snprintf(b, sizeof b, " C/N receiver 1  %d.%d dB", m->cn_x10 / 10, (m->cn_x10 < 0 ? -m->cn_x10 : m->cn_x10) % 10);
        else snprintf(b, sizeof b, " C/N receiver 1  --");
        text(m, 9, COL, WIDTH, BG_DIM, FG_GREY, b);
        text(m, 10, COL, WIDTH, BG_BAR, FG_WHITE, " Back");
    }
}

static unsigned apart(uint32_t a, uint32_t b) { return a > b ? a - b : b - a; }

void menu_learn_start(menu_t *m)
{
    m->nav = (nav_t){.version = NAV_VERSION};
    m->learn = 1; m->learn_held = 0; m->learn_release = m->learn_same = false; m->learn_at = m->now;
}

bool menu_learn(menu_t *m, uint32_t raw)
{
    if (!m->learn) return false;
    if (m->now - m->learn_at > 30000u) { m->learn = 0; return false; }
    const bool steady = apart(raw, m->learn_last) < 40u, away = apart(raw, m->nav.idle) > 100u;
    m->learn_last = (uint16_t)raw;
    const bool good = steady && (m->learn == 1u || away != m->learn_release);
    m->learn_held = good ? m->learn_held + 1u : 0u;
    if (m->learn_held < (m->learn == 1u ? 100u : 30u)) return false;   /* 1 s, 0.3 s */
    m->learn_held = 0;
    if (m->learn == 1u) m->nav.idle = (uint16_t)raw;
    else if (!m->learn_release) {
        const unsigned at = m->learn - 2u;
        m->learn_same = false;
        for (unsigned k = 0; k < at; ++k) if (apart(raw, m->nav.level[k]) < 60u) m->learn_same = true;
        if (!m->learn_same) m->nav.level[at] = (uint16_t)raw;
        m->learn_release = true;
        return false;
    } else {
        m->learn_release = false;
        if (m->learn_same) return false;               /* the same position again, still within the 30 s */
    }
    m->learn_at = m->now;
    if (++m->learn <= 6u) return false;
    m->learn = 0;
    return true;
}

int menu_nav_key(uint32_t raw, uint16_t idle, const uint16_t level[5])
{
    int best = KEY_NONE;
    uint32_t d = raw > idle ? raw - idle : idle - raw;
    for (int k = 0; k < 5; ++k) {
        const uint32_t e = raw > level[k] ? raw - level[k] : level[k] - raw;
        if (e < d) { d = e; best = KEY_UP + k; }
    }
    return best;
}
