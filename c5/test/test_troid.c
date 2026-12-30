/* Host test: Troid's link protocol (troid_proto.h, fpga_link.h) and menu (troid_menu.c). */
#include "../main/troid_menu.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static menu_t m;
static bool shows(const char *s)
{
    char all[MENU_CELLS + 1];
    menu_draw(&m);
    for (unsigned k = 0; k < MENU_CELLS; ++k) { assert(m.cell[k] < 4096u && (m.cell[k] & 0x7fu) >= 32u); all[k] = (char)(m.cell[k] & 0x7fu); }
    all[MENU_CELLS] = 0;
    return strstr(all, s) != NULL;
}
static void keys(const char *s)
{
    for (; *s; ++s) menu_key(&m, *s == 'u' ? KEY_UP : *s == 'n' ? KEY_DOWN : *s == 'l' ? KEY_LEFT : *s == 'r' ? KEY_RIGHT : *s == 'P' ? KEY_LONG : KEY_PRESS);
}
static void dump(void) { menu_draw(&m); for (unsigned r = 0; r < MENU_ROWS; ++r) { for (unsigned c = 0; c < MENU_COLS; ++c) putchar(m.cell[r * MENU_COLS + c] & 0x7f); putchar('\n'); } }

/* the menu's frequency table against rf.c's */
static void channels(void)
{
    FILE *f = fopen("../main/rf.c", "r");
    assert(f);
    char line[256];
    unsigned found = 0;
    while (fgets(line, sizeof line, f))
        for (char *p = line; (p = strstr(p, "{\"")); ++p) {
            char name[4] = {p[2], p[3], 0, 0};
            unsigned mhz;
            if (p[4] != '"' || sscanf(p + 5, ", %u}", &mhz) != 1) continue;
            const char *b = strchr("RABEFL", name[0]);
            assert(b);
            menu_init(&m, NULL);
            m.cfg.channel = (uint8_t)((b - "RABEFL") * 8 + name[1] - '1');
            char want[16];
            snprintf(want, sizeof want, " %s %u ", name, mhz);
            assert(shows(want));
            ++found;
        }
    fclose(f);
    assert(found == MENU_CHANNELS);
}

int main(int argc, char **argv)
{
    (void)argv;
    /* protocol: frames and status interleaved, noise and a broken status between */
    uint8_t s[64];
    unsigned n = 0;
    s[n++] = 0x00; s[n++] = 0xC6;                                  /* a status cut short: swallows at most seven bytes */
    n += troid_put_frame(s + n, 'C', 12); n += troid_put_frame(s + n, 'A', 1); n += troid_put_frame(s + n, 'G', 5);
    const uint8_t st[8] = {0xC6, 0x42, 0xC5, 0x40 | 30, 10, 20, 0xC6, 0x42 ^ 0xC5 ^ (0x40 | 30) ^ 10 ^ 20 ^ 0xC6};
    memcpy(s + n, st, 8); n += 8;
    n += troid_put_frame(s + n, 'B', 3);
    troid_rx_t rx = {0};
    unsigned frames = 0, statuses = 0;
    for (unsigned k = 0; k < n; ++k) {
        fpga_link_frame_t f; troid_status_t t;
        const int r = troid_rx_feed(&rx, s[k], &f, &t);
        if (r == TROID_RX_FRAME) { ++frames; assert(f.tag == (frames == 1 ? 'G' : 'B')); }
        if (r == TROID_RX_STATUS) { ++statuses; assert(t.number == 0x42 && t.flags == 0xC5 && t.sync_q == 30 && t.proto == 1 && t.w[0] == 10 && t.w[1] == 20 && t.w[2] == 0xC6); }
    }
    assert(frames == 2 && statuses == 1);
    channels();
    /* live view: up/down change the channel, long press opens and closes */
    menu_init(&m, NULL); m.st_ok = true; m.st.flags = TROID_F_LOCKED;
    assert(shows("UPDATE FPGA")); m.st.proto = TROID_PROTO; assert(!shows("UPDATE FPGA"));
    assert(shows("A1 5865") && !shows("NO SIGNAL"));
    keys("u"); assert(m.cfg.channel == 9); keys("nnnnnnnnnn"); assert(m.cfg.channel == 47);
    m.st.flags = 0; assert(shows("NO SIGNAL"));
    /* menu: channel and band wrap in place, mode, settings */
    m.cfg.channel = 7; keys("p"); assert(m.open && shows("TROID")); keys("r"); assert(m.cfg.channel == 0); keys("l"); assert(m.cfg.channel == 7);
    keys("nl"); assert(m.cfg.channel == 47); keys("r"); assert(m.cfg.channel == 7);
    keys("nr"); assert(m.cfg.mode == 0 && shows("Single")); assert((menu_settings(&m) & 3) == 0); keys("p"); assert(m.cfg.mode == 1 && shows("Diversity"));
    keys("nnnp"); assert(shows("SETTINGS")); keys("r"); assert((menu_settings(&m) & 0x60) == TROID_SET_DEMOD && shows("Sharp")); keys("r"); assert(shows("Rescue") && (menu_settings(&m) & 0x60) == 0x40); keys("nr"); assert(m.cfg.gain == MENU_GAIN_ULTRA);
    uint8_t f[20]; assert(menu_frames(&m, f) == 20 && f[5] == 'G' && f[6] == 5);
    keys("nnr"); assert(!(menu_settings(&m) & TROID_SET_KEEP_LOCK));
    keys("nnnnp"); assert(m.cal_seq == 1 && shows("Sent"));
    keys("np"); assert(m.full_seq == 0 && shows("Press again")); keys("p"); assert(m.full_seq == 1);
    keys("np"); assert(shows("Receivers")); keys("up"); assert(shows("RECEIVERS"));
    m.st = (troid_status_t){0, 0x7f, 40, {60, 30, 10}, TROID_PROTO}; m.cfg.mode = 2; m.cn_ok = true; m.cn_x10 = 123;
    assert(shows("60 %") && shows("30 %") && shows("10 %") && shows("PAL") && shows("12.3 dB"));
    if (argc > 1) dump();
    keys("P"); assert(!m.open);
    /* scan: finds the channel with the most syncs, or goes back */
    for (int hit = 0; hit < 2; ++hit) {
        menu_init(&m, NULL); m.st_ok = true; m.cfg.channel = 20; keys("pnnnp"); assert(m.scanning);
        uint32_t t = 0;
        for (; m.scanning && t < 60000; t += 10) { m.st.sync_q = m.cfg.channel == 33 && hit ? 45 : 3; menu_tick(&m, t); }
        assert(!m.scanning && t < 25000 && m.cfg.channel == (hit ? 33 : 20));
    }
    /* saved settings: taken when valid */
    menu_cfg_t c = m.cfg; c.channel = 5; c.mode = 1; menu_init(&m, &c); assert(m.cfg.channel == 5 && m.cfg.mode == 1);
    c.channel = 48; menu_init(&m, &c); assert(m.cfg.channel == 8);
    /* joystick ladder */
    const uint16_t lv[5] = {500, 1100, 1700, 2300, 0};
    assert(menu_nav_key(3300, 3200, lv) == KEY_NONE && menu_nav_key(520, 3200, lv) == KEY_UP && menu_nav_key(1500, 3200, lv) == KEY_LEFT
           && menu_nav_key(10, 3200, lv) == KEY_PRESS && menu_nav_key(2250, 3200, lv) == KEY_RIGHT);
    /* learning it on screen: rest, the five positions in turn, one of them first wrong */
    menu_init(&m, NULL); menu_learn_start(&m);
    uint32_t t = 0; bool done = false;
#define HOLD(v, ticks) for (unsigned i_ = 0; i_ < (ticks); ++i_) { menu_tick(&m, t += 10); done |= menu_learn(&m, (v) + (i_ & 7u)); }
    assert(shows("Let go")); HOLD(3200u, 120);
    assert(shows("Hold UP")); HOLD(500u, 20); assert(shows("Hold UP"));      /* too short */
    HOLD(3200u, 20); HOLD(500u, 60); assert(shows("Let go")); HOLD(3200u, 60);
    assert(shows("Hold DOWN") && shows("1 of 5")); HOLD(510u, 60); assert(shows("Already used")); HOLD(3200u, 60); assert(shows("Hold DOWN"));
    for (int k = 1; k < 5; ++k) { assert(!done); HOLD(lv[k], 60); HOLD(3200u, 60); }
    assert(done && !m.learn && !shows("JOYSTICK"));
    for (int k = 0; k < 5; ++k) assert(menu_nav_key(lv[k], m.nav.idle, m.nav.level) == KEY_UP + k);
    assert(menu_nav_key(3200, m.nav.idle, m.nav.level) == KEY_NONE);
    done = false; menu_learn_start(&m); HOLD(3200u, 3300); assert(!done && !m.learn);   /* no joystick: goes away */
    menu_learn_start(&m); keys("p"); assert(!m.learn && !m.open);
    keys("pnnnnnpuuuup"); assert(m.learn == 1);                                          /* settings page */
    puts("test_troid PASS");
    return 0;
}
