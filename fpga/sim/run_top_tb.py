"""Troid: composite video, FM, three noisy receivers with their own oscillator and
delay, their pads into the whole FPGA (troid_top.v), and the DAC against the
source: alignment, fusion, sync lock, levels and the status reply together.

    C5VRX_RESEARCH=<C5VRX>/research python fpga/sim/run_top_tb.py [NTSC|PAL] [C/N dB] [ms] [trace file]"""
import subprocess, sys, tempfile
from pathlib import Path
import numpy as np
from scipy import signal as sg
HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / 'model')]
import rtl as rtl_  # noqa: E402
import mrc3_model  # noqa: E402
from run_cvbs_tb import composite  # noqa: E402
FS = 40e6


def main():
    std = sys.argv.pop(1) if len(sys.argv) > 1 and sys.argv[1] in ('NTSC', 'PAL') else 'NTSC'
    fsc = 3.58e6 if std == 'NTSC' else 4.43e6
    cn = float(sys.argv[1]) if len(sys.argv) > 1 else 14.0
    n = int((float(sys.argv[2]) if len(sys.argv) > 2 else 14) * 1e-3 * FS)
    ire, h = composite(std, 5)
    ire = ire[int(30 * h):][:n]
    rng = np.random.default_rng(5)
    # a natural picture (random detail, falling spectrum) with some colour: on saturated
    # bars the colour carrier is so periodic that the aligner (as Triversity's) wavers
    x = (np.arange(n) + int(30 * h)) / h % 1 * h / FS
    t = sg.lfilter([.12], [1, -.88], rng.normal(size=n)); t = t / np.std(t) * 22 + 45 + 12 * np.sin(2 * np.pi * fsc * np.arange(n) / FS)
    ire = np.where((ire > -39) & (x > 10.2e-6) & (x < 61.2e-6), np.clip(t, 0, 110), ire)
    phase = 2 * np.pi * np.cumsum(-1.0e6 + 0.7 * ire / 140 * 6.7e6) / FS
    chan = sg.butter(5, 10e6, fs=FS, output='sos')                  # the C5's channel: 20 MHz
    w = np.zeros(n, np.int64)
    for k, (delay, cfo) in enumerate([(9, 0), (0, 3000), (14, -5000)]):
        s = np.exp(1j * (np.roll(phase, delay) + k + 2 * np.pi * cfo * np.arange(n) / FS))
        no = sg.sosfilt(chan, rng.normal(size=n) + 1j * rng.normal(size=n)); no *= 10 ** (-cn / 20) / np.sqrt(np.mean(abs(no) ** 2))
        y = s + no
        w |= np.asarray(mrc3_model.to_raw3(6.0 * y / np.sqrt(np.mean(abs(y) ** 2))), np.int64) << (6 * k)
    with tempfile.TemporaryDirectory() as t:
        t = Path(t)
        (t / 'in.hex').write_text('\n'.join(f'{v:05x}' for v in w.tolist()) + '\n')
        subprocess.run(['iverilog', '-g2012', '-DTROID_NO_MARKERS', *rtl_.inc(), '-s', 'tb_top', '-o', str(t / 'tb'), str(HERE / 'tb_top.v'),
                        *map(str, sorted(rtl_.RTL.rglob('*.v')))], check=True)
        log = subprocess.run(['vvp', '-n', str(t / 'tb'), f'+n={n}', *(['+pal'] if std == 'PAL' else []), *(['+trace'] if len(sys.argv) > 3 else [])], cwd=t, check=True, capture_output=True, text=True).stdout
        tr = (t / 'trace.txt').read_text() if len(sys.argv) > 3 else ''
        out = np.frombuffer((t / 'out.bin').read_bytes(), np.uint8).astype(float)
    print(log.strip())
    if len(sys.argv) > 3: Path(sys.argv[3]).write_text(tr)
    st = [int(x, 16) for x in next(l for l in log.splitlines() if l.startswith('STATUS')).split()[2:]]
    assert st[0] == 0xC6 and st[1] == 0x5a and st[7] == np.bitwise_xor.reduce(st[1:7]), 'status'
    assert st[2] & 0x3d == 0x3d, 'not locked, or a receiver missing'
    assert (st[2] >> 1 & 1) == (std == 'PAL'), 'video standard'
    a, b = int(n * 0.8), len(out) - 400
    want = ire[a:b]; best = max(range(20, 200), key=lambda d: np.corrcoef(out[a + d:b + d], want)[0, 1])
    got = out[a + best:b + best]
    slow = sg.butter(4, 5.5e6, fs=FS, output='sos')
    g, w_ = sg.sosfiltfilt(slow, got), sg.sosfiltfilt(slow, np.clip(want, -40, 136))
    m = want > -35                                                 # the generated syncs are not the source's
    p = np.polyfit(w_[m], g[m], 1); err = g[m] - np.polyval(p, w_[m])
    print(f'latency {best / 40:.2f} us, {p[0]:.3f} DAC steps an IRE (1.434), blanking {p[1]:.1f} (60), error {np.std(err) / p[0]:.1f} IRE rms at C/N {cn:.0f} dB')
    x, y = want, got
    f, pxy = sg.csd(x, y, fs=FS, nperseg=2048); _, pxx = sg.welch(x, fs=FS, nperseg=2048)
    c = np.argmin(abs(f - fsc)); chroma = abs(pxy[c - 2:c + 3].sum() / pxx[c - 2:c + 3].sum()) / 1.434
    sharp = st[2] >> 7
    print(f'demodulator: {"plain" if sharp else "PLL"}, colour carrier at {chroma * 100:.0f} %')
    assert sharp == (cn > 8) and (not sharp or chroma > 0.85)
    if not sharp: print('PASS (weak signal: locked on the PLL)'); return
    assert abs(p[0] - 1.434) < 0.12 and abs(p[1] - 60) < 6 and np.std(err) / p[0] < 14
    print('PASS')


if __name__ == '__main__':
    main()
