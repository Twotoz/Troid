/* Troid: this C5's side of the FPGA wires (troid_proto.h).
 *   - LINK_RX: channel, gain model, AFC and calibration requests, queued to the
 *     control task, and the FPGA's status.
 *   - CTRL_TX: only the C5 whose CTRL_TX reaches the FPGA becomes the menu C5
 *     (it sees its own number in a status). It reads the joystick, draws the
 *     menu, and repeats the settings to all three C5s, itself included.
 *   - The boot window and the busy state of a calibration. */
#include "receiver.h"
#include "troid_menu.h"
#include "cn_estimate.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "driver/gpio.h"
#include "driver/uart.h"
#include "esp_adc/adc_oneshot.h"
#include "esp_random.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"

#define LINK_UART      UART_NUM_1
#define LINK_RX_GPIO   10
#define CTRL_TX_GPIO   26
#define NAV_CHANNEL    ADC_CHANNEL_5     /* NAV_ADC, GPIO6 */
#define TICK_MS        10u
#define LONG_MS        600u
#define REPEAT_MS      180u

/* ---- boot window and busy state -------------------------------------- */
static volatile int64_t s_boot_until;
static volatile bool s_busy;
void boot_window_begin(uint32_t ms) { s_boot_until = esp_timer_get_time() + (int64_t)ms * 1000; }
void boot_window_end(void) { s_boot_until = 0; }
bool boot_window_active(void) { return s_boot_until && esp_timer_get_time() < s_boot_until; }
bool status_busy(void) { return s_busy; }
void status_note(const char *title, const char *line1, const char *line2, int percent)
{
    s_busy = true;
    if (percent >= 0) printf("STATUS_NOTE %s | %s | %s | %d%%\n", title, line1, line2, percent);
    else printf("STATUS_NOTE %s | %s | %s\n", title, line1, line2);
}
void status_note_end(void) { s_busy = false; }

/* ---- link frames ----------------------------------------------------- */
static bool s_link_ok;
static uint32_t s_frames, s_statuses;
static uint8_t s_seq_f = 0xff, s_seq_b = 0xff;   /* the first frame only arms */
static int64_t s_last_channel_cmd, s_last_gain_cmd, s_last_afc_cmd;
static void queue(int command) { if (s_commands) (void)xQueueSend(s_commands, &command, 0); }

static void link_frame(const fpga_link_frame_t *f)
{
    ++s_frames;
    const int64_t now = esp_timer_get_time();
    switch (f->tag) {
    case 'C':
        if (f->value < FPV_CHANNELS && f->value != rf_channel_index() && now - s_last_channel_cmd > 300000) {
            s_last_channel_cmd = now;
            queue(CMD_SET_CHANNEL + f->value);
        }
        break;
    case 'G': {
        static const uint8_t modes[6] = {GAIN_MODE_LEVEL, GAIN_MODE_LEVEL, GAIN_MODE_RSSI, 0, 0, GAIN_MODE_ULTRA};
        if (now - s_last_gain_cmd < 300000) break;
        s_last_gain_cmd = now;
        switch (fpga_link_gain_action(f->value, rf_native_agc())) {
        case FPGA_GAIN_TO_NATIVE: queue(CMD_AGC_OWNER + 1); break;
        case FPGA_GAIN_TO_DIRECT: queue(CMD_AGC_OWNER); break;
        case FPGA_GAIN_POLICY:
            if (receiver_gain_mode() != modes[f->value]) queue(CMD_GAIN_MODE + modes[f->value]);
            break;
        default: break;
        }
        break;
    }
    case 'A':
        if (f->value < 2u && (bool)f->value != s_afc_enabled && now - s_last_afc_cmd > 300000) {
            s_last_afc_cmd = now;
            queue(CMD_AFC + f->value);
        }
        break;
    case 'F':
        if (s_seq_f != 0xff && f->value != s_seq_f) queue(CMD_CAL_QUICK);
        s_seq_f = f->value;
        break;
    case 'B':
        if (s_seq_b != 0xff && f->value != s_seq_b) queue(CMD_CAL_FULL);
        s_seq_b = f->value;
        break;
    default: break;
    }
}

static void link_start(void)
{
    const uart_config_t cfg = {
        .baud_rate = TROID_LINK_BAUD, .data_bits = UART_DATA_8_BITS, .parity = UART_PARITY_DISABLE,
        .stop_bits = UART_STOP_BITS_2, .flow_ctrl = UART_HW_FLOWCTRL_DISABLE, .source_clk = UART_SCLK_XTAL,
    };
    s_link_ok = uart_driver_install(LINK_UART, 512, 4096, 0, NULL, 0) == ESP_OK &&
                uart_param_config(LINK_UART, &cfg) == ESP_OK &&
                uart_set_pin(LINK_UART, CTRL_TX_GPIO, LINK_RX_GPIO, UART_PIN_NO_CHANGE, UART_PIN_NO_CHANGE) == ESP_OK;
    gpio_set_pull_mode(LINK_RX_GPIO, GPIO_PULLUP_ONLY);   /* an unconnected line must not read as data */
    printf("TROID_LINK rx_gpio=%d tx_gpio=%d baud=%d %s\n", LINK_RX_GPIO, CTRL_TX_GPIO, TROID_LINK_BAUD, s_link_ok ? "ready" : "FAILED");
}

/* ---- joystick: one resistor ladder on NAV_ADC ------------------------ */
/* The levels depend on the board's resistors: J learns them (stored). */
#define NAV_VERSION 1u
typedef struct { uint8_t version, pad; uint16_t idle, level[5]; } nav_t;   /* UP DOWN LEFT RIGHT PRESS */
static nav_t s_nav;
static adc_oneshot_unit_handle_t s_adc;
static volatile uint32_t s_nav_raw;
static volatile bool s_nav_learning;
static volatile char s_console_key;

static void nav_start(void)
{
    const adc_oneshot_unit_init_cfg_t u = {.unit_id = ADC_UNIT_1};
    const adc_oneshot_chan_cfg_t c = {.atten = ADC_ATTEN_DB_12, .bitwidth = ADC_BITWIDTH_12};
    if (adc_oneshot_new_unit(&u, &s_adc) != ESP_OK || adc_oneshot_config_channel(s_adc, NAV_CHANNEL, &c) != ESP_OK) s_adc = NULL;
    nav_t n;
    if (blob_load("nav", &n, sizeof n) && n.version == NAV_VERSION) s_nav = n;
}

static bool nav_read(void)
{
    int sum = 0;
    for (unsigned k = 0; k < 4u; ++k) {
        int v;
        if (!s_adc || adc_oneshot_read(s_adc, NAV_CHANNEL, &v) != ESP_OK) return false;
        sum += v;
    }
    s_nav_raw = (uint32_t)sum / 4u;
    return true;
}

static int nav_poll(uint32_t now)
{
    static int candidate, stable;
    static unsigned count;
    static uint32_t since, next;
    static bool long_sent;
    if (s_console_key) {
        const char c = s_console_key;
        s_console_key = 0;
        return c == 'u' ? KEY_UP : c == 'n' ? KEY_DOWN : c == 'l' ? KEY_LEFT : c == 'r' ? KEY_RIGHT : c == 'P' ? KEY_LONG : KEY_PRESS;
    }
    if (s_nav.version != NAV_VERSION || s_nav_learning || !nav_read()) return KEY_NONE;
    int key = menu_nav_key(s_nav_raw, s_nav.idle, s_nav.level);
    if (key != candidate) { candidate = key; count = 0; return KEY_NONE; }
    if (count < 3u) { ++count; return KEY_NONE; }
    if (key != stable) {
        const int was = stable;
        stable = key; since = now; next = now + 500u;
        const bool done = long_sent;
        long_sent = false;
        if (was == KEY_PRESS && !done) return KEY_PRESS;       /* short press: on release */
        return key == KEY_PRESS ? KEY_NONE : key;
    }
    if (key == KEY_PRESS && !long_sent && now - since >= LONG_MS) { long_sent = true; return KEY_LONG; }
    if (key != KEY_NONE && key != KEY_PRESS && (int32_t)(now - next) >= 0) { next = now + REPEAT_MS; return key; }
    return KEY_NONE;
}

void troid_key(char c) { s_console_key = c; }
void troid_nav_print(void)
{
    (void)nav_read();
    printf("NAV raw=%lu learned=%u idle=%u up=%u down=%u left=%u right=%u press=%u\n", (unsigned long)s_nav_raw,
           s_nav.version == NAV_VERSION, s_nav.idle, s_nav.level[0], s_nav.level[1], s_nav.level[2], s_nav.level[3], s_nav.level[4]);
}

/* Runs in the console task: hold each direction when asked. */
void troid_nav_learn(void)
{
    static const char *const names[5] = {"UP", "DOWN", "LEFT", "RIGHT", "PRESS"};
    if (!s_adc || s_nav_learning) return;
    s_nav_learning = true;
    nav_t n = {.version = NAV_VERSION};
    printf("NAV learn: leave the joystick alone\n");
    vTaskDelay(pdMS_TO_TICKS(1500));
    bool ok = nav_read();
    n.idle = (uint16_t)s_nav_raw;
    for (unsigned k = 0; ok && k < 5u; ++k) {
        printf("NAV learn: hold %s\n", names[k]);
        ok = false;
        uint32_t last = 0;
        unsigned held = 0;
        for (unsigned t = 0; t < 1000u && !ok; ++t) {          /* 10 s */
            vTaskDelay(pdMS_TO_TICKS(10));
            if (!nav_read()) break;
            const uint32_t v = s_nav_raw;
            const bool away = abs((int)v - (int)n.idle) > 100, same = abs((int)v - (int)last) < 40;
            held = away && same ? held + 1u : 0u;
            last = v;
            if (held >= 30u) { n.level[k] = (uint16_t)v; ok = true; }
        }
        for (unsigned j = 0; ok && j < k; ++j) if (abs((int)n.level[j] - (int)n.level[k]) < 60) ok = false;
        if (!ok) { printf("NAV learn: no clear level for %s, nothing changed\n", names[k]); break; }
        printf("NAV learn: %s = %u, let go\n", names[k], n.level[k]);
        for (unsigned t = 0; t < 1000u && nav_read() && abs((int)s_nav_raw - (int)n.idle) > 100; ++t) vTaskDelay(pdMS_TO_TICKS(10));
        vTaskDelay(pdMS_TO_TICKS(200));
    }
    if (ok) { s_nav = n; printf("NAV learn: %s\n", blob_store("nav", &n, sizeof n) ? "stored" : "NOT stored"); }
    s_nav_learning = false;
}

/* ---- the menu C5 ------------------------------------------------------ */
static menu_t *s_menu;
static uint16_t *s_shown;                 /* what the FPGA's cell RAM holds */
static uint8_t s_number;
static int64_t s_mine_at;                 /* last status with our number */
static uint32_t s_cells_sent;

static void ctrl_send(const uint8_t *b, size_t n) { (void)uart_write_bytes(LINK_UART, b, n); }

/* Changed cells, a bounded number a round; the whole picture is repeated
 * slowly, so a lost byte or a restarted FPGA heals. */
static void push_cells(void)
{
    static unsigned refresh;
    for (unsigned k = 0; k < 12u; ++k) { s_shown[refresh] = 0xffffu; refresh = (refresh + 1u) % MENU_CELLS; }
    uint8_t out[256];
    size_t n = 0;
    unsigned at = MENU_CELLS;                                   /* the FPGA's write address */
    for (unsigned k = 0; k < MENU_CELLS && n + 4u <= sizeof out; ++k) {
        if (s_shown[k] == s_menu->cell[k]) continue;
        if (at != k) { out[n++] = (uint8_t)(k >> 8); out[n++] = (uint8_t)k; }
        out[n++] = (uint8_t)(0x40u | (s_menu->cell[k] >> 8 & 15u)); out[n++] = (uint8_t)s_menu->cell[k];
        s_shown[k] = s_menu->cell[k];
        at = k + 1u;
        ++s_cells_sent;
    }
    if (n) ctrl_send(out, n);
}

static void menu_save(uint32_t now)
{
    static menu_cfg_t saved, seen;
    static uint32_t since;
    static bool first = true;
    if (first) { saved = seen = s_menu->cfg; first = false; }
    if (memcmp(&seen, &s_menu->cfg, sizeof seen)) { seen = s_menu->cfg; since = now; }
    if (!s_menu->scanning && memcmp(&saved, &seen, sizeof seen) && now - since > 2000u && blob_store("troid_menu", &seen, sizeof seen)) saved = seen;
}

static void menu_round(uint32_t now)
{
    static unsigned tick;
    menu_key(s_menu, nav_poll(now));
    menu_tick(s_menu, now);
    menu_save(now);
    if (++tick % 5u) return;                                    /* every 50 ms */
    const int cn = receiver_obs_cn_x10();
    s_menu->cn_ok = cn != CN_UNKNOWN_X10;
    s_menu->cn_x10 = cn;
    s_menu->busy = s_busy || calibration_in_startup();
    menu_draw(s_menu);
    size_t room = 0;
    (void)uart_get_tx_buffer_free_size(LINK_UART, &room);
    if (room < 512u) return;
    uint8_t out[32] = {0x80u, menu_settings(s_menu)};
    if (tick % 10u == 0u) {                                     /* every 100 ms */
        const unsigned n = menu_frames(s_menu, out + 4);
        out[2] = 0xc0u; out[3] = (uint8_t)n;
        ctrl_send(out, 4u + n);
    } else ctrl_send(out, 2u);
    push_cells();
}

static void ask_status(void)
{
    const uint8_t ask[2] = {0xe0u, s_number};
    ctrl_send(ask, 2);
}

static void link_task(void *arg)
{
    (void)arg;
    troid_rx_t rx = {0};
    unsigned tick = 0;
    for (;;) {
        vTaskDelay(pdMS_TO_TICKS(TICK_MS));
        const int64_t now_us = esp_timer_get_time();
        const uint32_t now = (uint32_t)(now_us / 1000);
        uint8_t buf[64];
        const int n = s_link_ok ? uart_read_bytes(LINK_UART, buf, sizeof buf, 0) : 0;
        for (int k = 0; k < n; ++k) {
            fpga_link_frame_t f;
            troid_status_t st;
            const int got = troid_rx_feed(&rx, buf[k], &f, &st);
            if (got == TROID_RX_FRAME) link_frame(&f);
            else if (got == TROID_RX_STATUS && st.number == s_number) {
                ++s_statuses;
                if (!s_menu) {
                    menu_cfg_t cfg;
                    const bool have = blob_load("troid_menu", &cfg, sizeof cfg);
                    menu_t *m = calloc(1, sizeof *m);
                    s_shown = malloc(MENU_CELLS * sizeof *s_shown);
                    if (m && s_shown) {
                        menu_init(m, have ? &cfg : NULL);
                        if (!have) m->cfg.channel = (uint8_t)rf_channel_index();
                        memset(s_shown, 0xff, MENU_CELLS * sizeof *s_shown);
                        nav_start();
                        s_menu = m;
                        printf("TROID_MENU this C5 runs the menu\n");
                    } else { free(m); free(s_shown); s_shown = NULL; }
                }
                s_mine_at = now_us;
                if (s_menu) s_menu->st = st;
            }
        }
        if (s_menu) {
            s_menu->st_ok = now_us - s_mine_at < 1000000;
            menu_round(now);
        }
        if (++tick % (s_menu ? 10u : 50u) == 0u && s_link_ok) ask_status();   /* until one answers: twice a second */
    }
}

void troid_link_start(void)
{
    s_number = (uint8_t)esp_random();
    link_start();
    xTaskCreate(link_task, "troid_link", 4096, NULL, 2, NULL);
}

void troid_link_print(void)
{
    printf("TROID_LINK link=%u menu_c5=%u number=%u frames=%lu statuses=%lu cells=%lu\n", s_link_ok, s_menu != NULL, s_number,
           (unsigned long)s_frames, (unsigned long)s_statuses, (unsigned long)s_cells_sent);
    if (s_menu)
        printf("TROID_FPGA ok=%u flags=0x%02x sync_q=%u weights=%u,%u,%u mode=%u\n", s_menu->st_ok, s_menu->st.flags,
               s_menu->st.sync_q, s_menu->st.w[0], s_menu->st.w[1], s_menu->st.w[2], s_menu->cfg.mode);
}
