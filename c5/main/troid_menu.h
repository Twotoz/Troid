/* Troid: the on-screen menu (pure logic, host test test/test_troid.c). The
 * menu C5 feeds keys, time and the FPGA's status; it draws 66 x 20 cells and
 * holds the settings that go to the FPGA and the three C5s. */
#pragma once
#include <stdbool.h>
#include <stdint.h>
#include "troid_proto.h"

#define MENU_COLS 66u
#define MENU_ROWS 20u
#define MENU_CELLS (MENU_COLS * MENU_ROWS)
#define MENU_CHANNELS 48u
enum { KEY_NONE, KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_PRESS, KEY_LONG };
enum { MENU_GAIN_LEVEL, MENU_GAIN_ULTRA, MENU_GAIN_RSSI, MENU_GAINS };

typedef struct {                /* kept in NVS */
    uint8_t version, channel, mode, gain, afc, keep_lock, adapt, overlay, demod;
} menu_cfg_t;
#define MENU_CFG_VERSION 2u

/* The 5-way joystick (up, down, left, right, press): one resistor ladder on
 * one ADC input. The levels depend on the board's resistors and are learned on
 * screen, by itself the first time (kept in NVS). */
#define NAV_VERSION 1u
typedef struct { uint8_t version, pad; uint16_t idle, level[5]; } nav_t;   /* UP DOWN LEFT RIGHT PRESS */

typedef struct {
    menu_cfg_t cfg;
    troid_status_t st;
    bool st_ok;                 /* the FPGA answers */
    bool open, edit, scanning;
    uint8_t page, cursor;
    uint8_t cal_seq, full_seq;
    uint8_t scan_ch, scan_best, scan_from, scan_q;
    uint32_t now, scan_at, toast_until, cal_until, full_arm_until;
    /* the menu C5's own receiver, for the receivers page */
    int cn_x10; bool cn_ok, busy;
    /* joystick learning: step 0 off, 1 the rest level, 2..6 the five positions */
    nav_t nav;
    uint8_t learn, learn_held; bool learn_release, learn_same;
    uint16_t learn_last; uint32_t learn_at;
    uint16_t cell[MENU_CELLS];
} menu_t;

void menu_init(menu_t *m, const menu_cfg_t *saved);   /* NULL: defaults */
void menu_key(menu_t *m, int key);
void menu_tick(menu_t *m, uint32_t now_ms);           /* scan and timeouts */
void menu_draw(menu_t *m);
uint8_t menu_settings(const menu_t *m);               /* TROID_SET_* for the FPGA */
/* The link frames that keep the C5s in step, repeated all the time. */
unsigned menu_frames(const menu_t *m, uint8_t out[20]);
/* Learning: feed the ADC level every 10 ms while m->learn. True once, when all
 * five positions are in m->nav. Gives up after 30 s without progress; any key
 * (console) cancels. */
void menu_learn_start(menu_t *m);
bool menu_learn(menu_t *m, uint32_t raw);
/* The joystick position: the learned level nearest to raw (KEY_NONE: idle). */
int menu_nav_key(uint32_t raw, uint16_t idle, const uint16_t level[5]);
