/* Troid: the link frames all three C5s follow (pure logic, from Triversity's
 * fpga_link.h; test/test_troid.c). Four bytes: 0xC5, tag, value,
 * 0x79 ^ value ^ tag ^ 'C'. The menu C5 repeats absolute settings all the time;
 * a C5 acts when the value differs from its own. One-shot requests carry a
 * sequence number and act when it changes.
 *     'C' channel index (band * 8 + channel)                    absolute
 *     'G' gain model 0 LEVEL, 2 RSSI, 3 Native AGC, 5 ULTRA     absolute
 *     'A' AFC 0 off, 1 on                                       absolute
 *     'F' calibrate the current filter                          sequence number
 *     'B' full RF optimisation                                  sequence number */
#pragma once
#include <stdint.h>

enum { FPGA_GAIN_NATIVE = 3, FPGA_GAIN_DIRECT_RESTORE = 4, FPGA_GAIN_ULTRA = 5 };

/* Interpret a gain frame against the current owner. Keep the old 0..2
 * firmware-policy selections, while 4 rolls back without altering prefs. */
enum { FPGA_GAIN_IGNORE, FPGA_GAIN_POLICY, FPGA_GAIN_TO_NATIVE, FPGA_GAIN_TO_DIRECT };
static inline unsigned fpga_link_gain_action(uint8_t value, int native_active)
{
    if (value == FPGA_GAIN_NATIVE) return native_active ? FPGA_GAIN_IGNORE : FPGA_GAIN_TO_NATIVE;
    if (value > FPGA_GAIN_ULTRA) return FPGA_GAIN_IGNORE;
    if (native_active) return FPGA_GAIN_TO_DIRECT;
    return value < FPGA_GAIN_NATIVE || value == FPGA_GAIN_ULTRA ? FPGA_GAIN_POLICY : FPGA_GAIN_IGNORE;
}

#define FPGA_LINK_SYNC 0xC5u
#define FPGA_LINK_KEY  0x79u
#define FPGA_LINK_BASE 0x43u   /* 'C' */

typedef struct { uint8_t state, tag, value; } fpga_link_t;
typedef struct { uint8_t tag, value; } fpga_link_frame_t;

static inline uint8_t fpga_link_check(uint8_t tag, uint8_t value)
{
    return (uint8_t)(FPGA_LINK_KEY ^ value ^ tag ^ FPGA_LINK_BASE);
}

static inline int fpga_link_known(uint8_t tag)
{
    return tag == 'C' || tag == 'G' || tag == 'A' || tag == 'F' || tag == 'B';
}

/* Feed one byte; returns 1 and fills *out on a complete valid frame, else 0.
 * Resynchronises on any error. */
static inline int fpga_link_feed(fpga_link_t *p, uint8_t b, fpga_link_frame_t *out)
{
    switch (p->state) {
    case 0: p->state = b == FPGA_LINK_SYNC ? 1u : 0u; return 0;
    case 1:
        if (fpga_link_known(b)) { p->tag = b; p->state = 2u; }
        else p->state = b == FPGA_LINK_SYNC ? 1u : 0u;
        return 0;
    case 2: p->value = b; p->state = 3u; return 0;
    default:
        p->state = b == FPGA_LINK_SYNC ? 1u : 0u;
        if (b != fpga_link_check(p->tag, p->value)) return 0;
        p->state = 0u;
        out->tag = p->tag;
        out->value = p->value;
        return 1;
    }
}
