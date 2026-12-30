/* The menu's screens as cell RAM contents, for fpga/sim/screenshots.py:
 *   cc -I../main screens.c ../main/troid_menu.c -o screens && ./screens receivers > cells.hex */
#include "../main/troid_menu.h"
#include <stdio.h>
#include <string.h>

static menu_t m;
static void keys(const char *s)
{
    for (; *s; ++s) menu_key(&m, *s == 'n' ? KEY_DOWN : *s == 'u' ? KEY_UP : *s == 'r' ? KEY_RIGHT : KEY_PRESS);
}

int main(int argc, char **argv)
{
    const char *s = argc > 1 ? argv[1] : "live";
    menu_init(&m, NULL);
    m.st = (troid_status_t){0, TROID_F_LOCKED | TROID_F_ALIVE_B | TROID_F_ALIVE_C | TROID_F_EN_B | TROID_F_EN_C | TROID_F_SHARP, 48, {39, 53, 39}, TROID_PROTO};
    m.st_ok = m.cn_ok = true; m.cn_x10 = 142;
    menu_tick(&m, 10000);
    if (!strcmp(s, "main")) keys("pnn");
    else if (!strcmp(s, "receivers")) keys("pnnnnp");
    else if (!strcmp(s, "settings")) keys("pnnnnnp");
    else if (!strcmp(s, "scan")) { keys("pnnnp"); for (unsigned k = 0; k < 17u; ++k) menu_tick(&m, 10000 + 500u * (k + 1u)); }
    else if (!strcmp(s, "joystick")) {
        menu_learn_start(&m);
        for (unsigned k = 0; k < 220u; ++k) { menu_tick(&m, m.now + 10u); (void)menu_learn(&m, k >= 110u && k < 160u ? 500u : 3200u); }
    } else if (strcmp(s, "live")) return 1;
    menu_draw(&m);
    for (unsigned k = 0; k < 2048u; ++k) printf("%03x\n", k < MENU_CELLS ? m.cell[k] : ' ');
    return 0;
}
