/* Troid: the two UART wires between the C5s and the FPGA (pure logic, host
 * test test/test_troid.c; FPGA side fpga/rtl/top/host_link.v).
 *
 * Menu C5 -> FPGA (CTRL_TX, 460800 8N2), two-byte words:
 *     00000aaa aaaaaaaa   OSD write address
 *     01xxcccc cccccccc   OSD cell {bg 2, fg 3, glyph 7}, address + 1
 *     10xxxxxx ssssssss   settings (TROID_SET_*)
 *     110000xx xnnnnnnn   the next n bytes go to all C5s
 *     111xxxxx nnnnnnnn   send the status with this number
 * FPGA -> all three C5s (LINK_RX, 460800 8N1): the relayed link frames
 * (fpga_link.h, 'C' 'G' 'A' 'F' 'B') and the status
 *     C6, number, flags, {version 2, sync quality 6}, weight A, B, C, xor of the six
 * version: TROID_PROTO, one up (modulo 4) in both sources whenever the wires'
 * meaning changes; the menu warns when the FPGA's differs.
 *
 * One firmware for all three: each C5 asks for the status with its own random
 * number. Only the one wired to the FPGA sees that number come back; it runs
 * the menu, the others follow the link frames. */
#pragma once
#include <stdint.h>
#include "fpga_link.h"

#define TROID_LINK_BAUD 460800
#define TROID_STATUS_SYNC 0xC6u
#define TROID_PROTO 1u             /* = PROTO in host_link.v */
enum { TROID_F_LOCKED = 1, TROID_F_PAL = 2, TROID_F_ALIVE_B = 4, TROID_F_ALIVE_C = 8, TROID_F_EN_B = 16, TROID_F_EN_C = 32,
       TROID_F_REF_LOST = 64, TROID_F_SHARP = 128 };
enum { TROID_SET_KEEP_LOCK = 4, TROID_SET_ADAPT = 8, TROID_SET_OSD = 16, TROID_SET_DEMOD = 32 };   /* bits 1..0: 0 A, 1 A+B, 2 A+B+C; 6..5: demodulator 0 auto, 1 sharp, 2 rescue */
typedef struct { uint8_t number, flags, sync_q, w[3], proto; } troid_status_t;
typedef struct { fpga_link_t link; uint8_t n, buf[7]; } troid_rx_t;
enum { TROID_RX_NONE, TROID_RX_FRAME, TROID_RX_STATUS };

static inline int troid_rx_feed(troid_rx_t *p, uint8_t b, fpga_link_frame_t *f, troid_status_t *s)
{
    if (p->n) {
        p->buf[p->n - 1u] = b;
        if (++p->n < 8u) return TROID_RX_NONE;
        p->n = 0;
        uint8_t x = 0;
        for (unsigned k = 0; k < 6u; ++k) x ^= p->buf[k];
        if (x != p->buf[6]) return TROID_RX_NONE;
        *s = (troid_status_t){p->buf[0], p->buf[1], p->buf[2] & 0x3fu, {p->buf[3], p->buf[4], p->buf[5]}, p->buf[2] >> 6};
        return TROID_RX_STATUS;
    }
    if (p->link.state == 0u && b == TROID_STATUS_SYNC) { p->n = 1; return TROID_RX_NONE; }
    return fpga_link_feed(&p->link, b, f) ? TROID_RX_FRAME : TROID_RX_NONE;
}

static inline unsigned troid_put_frame(uint8_t *o, uint8_t tag, uint8_t value)
{
    o[0] = FPGA_LINK_SYNC; o[1] = tag; o[2] = value; o[3] = fpga_link_check(tag, value);
    return 4u;
}
