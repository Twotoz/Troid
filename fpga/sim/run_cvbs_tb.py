"""Troid: the composite output against its input. Colour bars and a ramp (NTSC or
PAL, interlaced) as the demodulator delivers them go through sync_sep.v and
cvbs_out.v; the DAC samples are checked for sync timing, levels, burst and the
OSD, and decoded to a picture.

    python fpga/sim/run_cvbs_tb.py [NTSC|PAL] [--png out.png] [--noise 6] [--drop]
--drop: the signal is lost for 40 lines in the last field; the syncs must not be."""
import argparse, subprocess, sys, tempfile
from pathlib import Path
import numpy as np
HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import rtl as rtl_  # noqa: E402
FS = 40e6
BARS = np.array([(1, 1, 1), (1, 1, 0), (0, 1, 1), (0, 1, 0), (1, 0, 1), (1, 0, 0), (0, 0, 1), (0, 0, 0)]) * 0.75


def composite(std, fields):
    """IRE at 40 MS/s, starting at a field's first broad pulse."""
    ntsc = std == 'NTSC'
    lines, fsc = (525, 315e6 / 88) if ntsc else (625, 4433618.75)
    h = FS * (1001 / 15.75e6 if ntsc else 64e-6)           # samples a line
    n = int(h * lines / 2 * fields)
    t = np.arange(n)
    half = np.floor(t / (h / 2)).astype(np.int64)          # half lines since the start
    fh = half % lines; ph = (t / (h / 2)) % 1 * h / 2 / FS  # half line in the field, seconds into it
    nb = 6 if ntsc else 5
    ire = np.zeros(n)
    broad = fh < nb
    eq = ((fh >= nb) & (fh < 2 * nb)) | (fh >= lines - nb)
    ire[broad & (ph < h / 2 / FS - 4.7e-6)] = -40
    ire[eq & (ph < 2.35e-6)] = -40
    norm = ~broad & ~eq
    ln = (t / h); x = ln % 1 * h / FS; ln = np.floor(ln).astype(np.int64)
    ire[norm & (x < 4.7e-6)] = -40
    w = 2 * np.pi * fsc * t / FS
    sw = np.where(ln % 2 == 0, 1, -1) if not ntsc else np.ones(n)
    row = fh // 2 - (20 if ntsc else 24)
    burst = norm & (x > 5.4e-6) & (x < 7.8e-6) & (fh > 18)
    ire[burst] = (20 * -np.sin(w) if ntsc else 21.5 * np.sin(w + sw * np.deg2rad(135)))[burst]
    act = norm & (row >= 0) & (x > 10.2e-6) & (x < 61.2e-6)
    col = np.clip((x - 10.2e-6) / 51e-6, 0, 0.9999)
    rgb = BARS[(col * 8).astype(int)]
    ramp = row > 180
    rgb = np.where(ramp[:, None], col[:, None], rgb)
    y = rgb @ [0.299, 0.587, 0.114]; u = 0.493 * (rgb[:, 2] - y); v = 0.877 * (rgb[:, 0] - y)
    ire[act] = (100 * (y + u * np.sin(w) + v * sw * np.cos(w)))[act]
    return ire, h


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('std', nargs='?', default='NTSC'); ap.add_argument('--png'); ap.add_argument('--noise', type=float, default=6)
    ap.add_argument('--drop', action='store_true'); a = ap.parse_args()
    fields = 4 if a.std == 'NTSC' else 6               # PAL: recognised after three PAL-length fields
    ire, h = composite(a.std, fields)
    rng = np.random.default_rng(1)
    f = -1.0e6 + 0.7 * ire / 140 * 6.7e6
    fine = np.round(f * 4096 / 80e6 + rng.normal(size=len(f)) * a.noise)
    start = int(h * (262.5 if a.std == 'NTSC' else 312.5) * (fields - 1))
    drop = slice(start + int(120.3 * h), start + int(160.3 * h))
    if a.drop:
        fine[drop] = rng.integers(-500, 500, drop.stop - drop.start)
    fine = np.clip(fine, -512, 511).astype(np.int64)
    skip = int(h * (262.5 if a.std == 'NTSC' else 312.5) * (fields - 2))      # only the last two fields are logged
    code = np.clip((105 * fine + 32896) // 1280, 0, 63)
    cells = np.zeros(2048, np.int64) + 32
    def put(r, c, s, bg=1, fg=0):
        for k, ch in enumerate(s): cells[r * 66 + c + k] = bg << 10 | fg << 7 | ord(ch)
    put(1, 2, ' R1 5658 '); put(8, 20, ' TROID           '); put(9, 20, ' Channel     R1  ', 2); put(10, 20, ' Mode    Trifusion')
    put(18, 50, ' 1  2  3 ')
    with tempfile.TemporaryDirectory() as t:
        t = Path(t)
        (t / 'in.hex').write_text('\n'.join(f'{c << 10 | (v & 1023):04x}' for c, v in zip(code.tolist(), fine.tolist())) + '\n')
        (t / 'cells.hex').write_text('\n'.join(f'{c:03x}' for c in cells) + '\n')
        subprocess.run(['iverilog', '-g2012', *rtl_.inc(), '-o', str(t / 'tb'), str(HERE / 'tb_cvbs.v'),
                        *rtl_.src('sync_sep.v', 'cvbs_out.v', 'mul_dsp.v')], check=True)
        subprocess.run(['vvp', '-n', str(t / 'tb'), f'+n={len(fine)}', f'+from={skip}'], cwd=t, check=True, stdout=subprocess.DEVNULL)
        raw = np.frombuffer((t / 'out.bin').read_bytes(), np.uint8).reshape(-1, 2)
    out, flags = np.r_[np.zeros(skip), raw[:, 0]], raw[:, 1]
    assert flags[-1] & 1, 'not locked'
    assert bool(flags[-1] & 2) == (a.std == 'PAL'), 'wrong standard'
    # the delay from input to output, from the sync edges of the last field
    o = out[start:]; low = o < 30
    want = ire[start:] < -20
    lag = max(range(0, 120), key=lambda d: np.count_nonzero(low[d:200000 + d] & want[:200000]))
    edges = np.flatnonzero(low[1:] & ~low[:-1])
    x0 = (np.ceil(start / h) * h - start) + np.arange(24, 235) * h + lag
    err = np.array([np.min(abs(edges - x)) for x in x0])
    print(f'{a.std}: latency {lag} clocks ({lag / 40:.2f} us), line sync error rms {np.sqrt(np.mean(err ** 2)) * 25:.0f} ns, max {err.max() * 25:.0f} ns')
    assert np.sum(err > 24) <= 1, 'line sync missing or displaced'   # the first lost line may miss its sync
    ok = np.ones(len(o), bool)
    if a.drop: ok[120 * int(h):164 * int(h)] = False
    s = np.arange(len(o) - 200); X = ((s + start) / h % 1) * h / FS; L = (s + start) // h - start // h
    m = lambda lo, hi, r: np.median(o[s[(X > lo) & (X < hi) & (L > r[0]) & (L < r[1]) & ok[s]] + lag])
    tip, blank, white = m(1e-6, 3.5e-6, (40, 110)), m(8.6e-6, 9.4e-6, (40, 110)), m(11.5e-6, 15e-6, (60, 75))
    if a.png:
        from PIL import Image
        half = 262.5 if a.std == 'NTSC' else 312.5
        rows, off = (480, 20) if a.std == 'NTSC' else (576, 24)
        img = np.zeros((rows, 760), np.uint8)
        for fi in (fields - 2, fields - 1):
            for r in range(rows // 2):
                L0 = np.ceil(fi * half) if fi % 2 else fi * half
                at = int((L0 + off + r) * h) + lag + int(9.6e-6 * FS)
                seg = out[at:at + 2100]
                if len(seg) < 2100: continue
                q = np.convolve(seg, np.ones(5) / 5, 'same')[(np.arange(760) * 2100 / 760).astype(int)]
                img[2 * r + (fi % 2)] = np.clip((q - 60) / 143.4 * 255, 0, 255)
        Image.fromarray(img).resize((960, 720)).save(a.png)
    print(f'levels: sync {tip:.0f}, blanking {blank:.0f}, 75 % white {white:.0f} (3, 60, {60 + 0.75 * 143.4:.0f} expected)')
    assert abs(tip - 3) < 3 and abs(blank - 60) < 5 and abs(white - 167.6) < 9
    b = o[s[(X > 5.8e-6) & (X < 7.4e-6) & (L > 40) & (L < 110)] + lag]
    print(f'burst: {np.sqrt(2) * np.std(b) / 1.434:.0f} IRE peak (20 nominal)')
    assert 12 < np.sqrt(2) * np.std(b) / 1.434 < 28
    print('PASS')


if __name__ == '__main__':
    main()
