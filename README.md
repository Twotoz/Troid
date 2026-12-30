# Troid

Firmware for **Vitroid's three-receiver analog FPV module**: three ESP32-C5s receive the same 5 GHz video signal, a Gowin GW1N-9 FPGA combines them into one picture, and composite video (CVBS) goes to the goggles. Based on [Triversity](https://github.com/Twotoz/triversity) and [C5VRX](https://github.com/Twotoz/C5VRX).

> **Status: not tested on hardware yet.** Everything below comes from simulation and host tests. There is no FPGA bitstream yet, because the board's FPGA pins are not known here.

![The menu: live view, main menu, receivers, settings, scan and joystick learning](docs/menu.png)

*Simulated: the real menu code and the real FPGA video output, sent as NTSC and decoded back to colour. The scene is drawn and the receiver values are examples.*

## Features

- **Trifusion:** the three receivers are aligned and combined on the raw radio signal, before demodulation. Colour stays in the picture.
- **Three modes:** Trifusion, Diversity (receivers 1 and 2) and Single.
- **NTSC and PAL,** detected automatically.
- **Two demodulators,** chosen automatically: `Sharp` for full detail and colour, `Rescue` for weak signals.
- **Steady picture in fades:** missing line syncs are regenerated.
- **48 channels** on bands R, A, B, E, F and L, with a scan.
- **One firmware for all three C5s.** They find out themselves which one runs the menu.

## Menu

![The receivers page](docs/receivers.png)

| 5-way joystick | Menu closed | Menu open |
|---|---|---|
| Up / down | next / previous channel | move |
| Left / right | previous / next channel | change the value |
| Short press | open the menu | select |
| Long press | open the menu | close the menu |

The first time, the screen asks you to hold each of the five positions in turn, and remembers them. To do it again: **Settings > Joystick**.

| Setting | Meaning |
|---|---|
| Demodulator | Auto, Sharp or Rescue |
| Gain | how the receivers set their gain: Level, Ultra or RSSI |
| AFC | follow the transmitter's frequency |
| Keep lock | hold the picture through short dropouts |
| Adaptive sync | steadier line syncs once the picture is locked |
| Channel label | show the channel in the live view |
| Calibrate / Full calibr. | calibrate the receivers; the full one takes minutes and needs a second press |

`UPDATE FPGA + ALL C5S` on the screen means that the FPGA and the menu C5 run versions that do not belong together.

## FPGA

GW1N-LV9LQ100C6/I5, complete design placed and routed:

| | Used |
|---|---|
| LUT4 | 78 % |
| Block RAM | 25 of 26 |
| Clock | 43 to 48 MHz, depending on the placement (40 needed) |

```
pip install Apycula==0.32 yowasp-nextpnr-himbaechel-gowin==0.11.1.0.post826 yowasp-yosys==0.72.0.0.post1310
python fpga/build.py                     # fit and timing only
python fpga/build.py --pins board.cst    # with the board's pins: also the bitstream
```

The three `RX_CLK` lines and the oscillator belong on clock pins: 6, 17, 39, 41, 57 or 70. The code assumes a 27 MHz oscillator.

## C5 firmware

Every build on GitHub has the files under **Actions > C5 firmware > troid-c5-firmware**. To build it yourself, with ESP-IDF 6.0.2:

```
cd c5
idf.py set-target esp32c5 build
```

Flash each of the three C5s over its own USB port, all with the same files:

```
esptool --chip esp32c5 --port PORT write_flash 0x2000 bootloader.bin 0x8000 partition-table.bin 0x10000 troid_c5.bin 0x3d0000 ota_data_initial.bin
```

## Tests

```
cd c5/test && ./run_tests.sh             # menu, link protocol, receiver logic
python fpga/sim/run_top_tb.py PAL 14     # three receivers into the whole FPGA, 14 dB C/N
python fpga/sim/screenshots.py out live main receivers settings scan joystick
python fpga/sim/screenshots.py out       # the sheet above, from those screens
```

The FPGA simulations need Icarus Verilog, and Python with numpy, scipy, numba and pillow. `run_top_tb.py` and most others also need a C5VRX checkout, with `C5VRX_RESEARCH` set to its `research` folder.

## Still open

- the board's FPGA pins, and the first bitstream
- a first test on real hardware
- flashing the FPGA from a C5, and a web flasher
- saturated colour bars make receivers 2 and 3 drop out of the fusion now and then

## Licence

GPLv3, see [LICENSE](LICENSE). The menu font is JetBrains Mono (SIL Open Font License 1.1).
