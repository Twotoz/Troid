"""Troid: what the goggles show. The menu firmware draws the cells
(c5/test/screens.c), the FPGA's sync separation and video output (RTL
simulation) mix them into an NTSC signal with a drawn scene, and the DAC's
samples are decoded to colour again.

    python fpga/sim/screenshots.py <out dir> [screen ...]     # without screens: only the sheet"""
import subprocess, sys, tempfile
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFilter
from scipy import signal as sg
HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE)]
import rtl as rtl_  # noqa: E402
FS, FSC = 40e6, 315e6 / 88
H = FS * 1001 / 15.75e6
SCREENS = ['live', 'main', 'receivers', 'settings', 'scan', 'joystick']


def scene():
    """A drawn flight scene, 1020 x 480."""
    W, R = 1020, 480
    y = np.linspace(0, 1, R)[:, None, None]
    im = Image.fromarray(np.uint8(np.broadcast_to((1 - y) * [92, 150, 214] + y * [214, 226, 236], (R, W, 3))))
    d = ImageDraw.Draw(im); rng = np.random.default_rng(4); x = np.arange(W)
    for base, amp, c in ((232, 34, (128, 150, 176)), (262, 22, (92, 122, 112))):
        e = base + amp * (np.sin(x / 97 + base) + .5 * np.sin(x / 41 + 2 * base)) * .6
        d.polygon([(0, R), *zip(x.tolist(), e.tolist()), (W, R)], fill=c)
    d.rectangle((0, 285, W, R), fill=(98, 138, 66))
    for k in range(9): d.polygon([(510 + (k - 4.5) * 34, 285), (510 + (k - 4) * 34, 285), (510 + (k - 4) * 330, R), (510 + (k - 4.5) * 330, R)], fill=(88, 126, 58))
    for _ in range(46):
        cx, s = rng.uniform(0, W), rng.uniform(14, 34); g = int(rng.uniform(62, 96))
        d.rectangle((cx - 2, 282, cx + 2, 292), fill=(84, 64, 46)); d.ellipse((cx - s * .7, 288 - 1.7 * s, cx + s * .7, 288), fill=(g // 2, g, g // 2))
    for cx, w, c in ((705, 74, (222, 92, 36)), (330, 40, (36, 92, 200))):             # gates
        b = 285 + w * 1.05; t = b - 2 * w; e = w * .2
        for r in ((cx - w, t, cx + w, t + e), (cx - w, t, cx - w + e, b), (cx + w - e, t, cx + w, b)): d.rectangle(r, fill=c)
    im = im.filter(ImageFilter.GaussianBlur(1.0))
    a = np.asarray(im, float) + rng.normal(size=(R, W, 1)) * 3
    return np.clip(a / 255, 0, 1)


def source(rgb, fields):
    """run_cvbs_tb.py's composite with the picture in place of its bars."""
    from run_cvbs_tb import composite
    ire, h = composite('NTSC', fields)
    n = len(ire); t = np.arange(n); lines = np.floor(t / h).astype(np.int64); x = t / h % 1 * h / FS
    fh = np.floor(t / (h / 2)).astype(np.int64); field = fh // 525; row = fh % 525 // 2 - 20
    act = (row >= 0) & (row < 240) & (x > 10.2e-6) & (x < 61.2e-6) & (fh % 525 < 519)
    px = rgb[np.clip(2 * row + field % 2, 0, 479)[act], np.clip((x[act] - 10.2e-6) / 51e-6 * rgb.shape[1], 0, rgb.shape[1] - 1).astype(int)]
    y = px @ [0.299, 0.587, 0.114]; u, v = 0.493 * (px[:, 2] - y), 0.877 * (px[:, 0] - y)
    yy, uu, vv = np.zeros(n), np.zeros(n), np.zeros(n); yy[act], uu[act], vv[act] = y, u, v
    lp = sg.butter(3, 1.0e6, fs=FS, output='sos'); uu, vv = sg.sosfiltfilt(lp, uu), sg.sosfiltfilt(lp, vv)
    yy = sg.sosfiltfilt(sg.butter(2, [3.1e6, 4.1e6], 'bandstop', fs=FS, output='sos'), yy)
    w = 2 * np.pi * FSC * t / FS
    return np.where(act, 100 * (yy + uu * np.sin(w) + vv * np.cos(w)), ire), h


def shoot(name, rgb, fields=4):
    ire, h = source(rgb, fields)
    fine = np.clip(np.round((-1.0e6 + 0.7 * ire / 140 * 6.7e6) * 4096 / 80e6 + np.random.default_rng(1).normal(size=len(ire)) * 3), -512, 511).astype(np.int64)
    code = np.clip((105 * fine + 32896) // 1280, 0, 63); skip = int(h * 262.5 * (fields - 2))
    with tempfile.TemporaryDirectory() as t:
        t = Path(t); c5 = HERE.parents[1] / 'c5'
        subprocess.run(['cc', '-O2', '-I', str(c5 / 'main'), str(c5 / 'test/screens.c'), str(c5 / 'main/troid_menu.c'), '-o', str(t / 'screens')], check=True)
        (t / 'cells.hex').write_text(subprocess.run([str(t / 'screens'), name], check=True, capture_output=True, text=True).stdout)
        (t / 'in.hex').write_text('\n'.join(f'{c << 10 | (v & 1023):04x}' for c, v in zip(code.tolist(), fine.tolist())) + '\n')
        subprocess.run(['iverilog', '-g2012', *rtl_.inc(), '-o', str(t / 'tb'), str(HERE / 'tb_cvbs.v'), *rtl_.src('sync_sep.v', 'cvbs_out.v', 'mul_dsp.v')], check=True)
        subprocess.run(['vvp', '-n', str(t / 'tb'), f'+n={len(fine)}', f'+from={skip}'], cwd=t, check=True, stdout=subprocess.DEVNULL)
        raw = np.frombuffer((t / 'out.bin').read_bytes(), np.uint8).reshape(-1, 2)
    assert raw[-1, 1] & 1, 'not locked'
    o = np.r_[np.zeros(skip), raw[:, 0]]
    want = ire[skip:skip + 200000] < -20
    lag = max(range(0, 120), key=lambda d: np.count_nonzero((o[skip + d:skip + d + 200000] < 30) & want))
    s = np.r_[o[lag:], np.full(lag, 60.0)]; s = (s - 60) / 143.4
    w = 2 * np.pi * FSC * np.arange(len(s)) / FS
    lp = sg.butter(3, 0.7e6, fs=FS, output='sos')
    u, v = 2 * sg.sosfiltfilt(lp, s * np.sin(w)), 2 * sg.sosfiltfilt(lp, s * np.cos(w))
    y = sg.sosfiltfilt(sg.butter(2, [3.2e6, 4.0e6], 'bandstop', fs=FS, output='sos'), s)
    y = sg.sosfiltfilt(sg.butter(3, 6e6, fs=FS, output='sos'), y)
    px = np.stack([y + v / 0.877, y - 0.395 * u - 0.581 * v, y + u / 0.493], 1)
    img = np.zeros((480, 960, 3))
    for f in (fields - 2, fields - 1):
        first = np.ceil(f * 262.5)
        for r in range(240):
            at = (first + 20 + r) * h + 10.2e-6 * FS + np.arange(960) * 51e-6 * FS / 960
            img[2 * r + f % 2] = px[np.minimum(at.astype(int), len(px) - 1)]
    return Image.fromarray(np.uint8(np.clip(img, 0, 1) * 255)).resize((960, 720), Image.LANCZOS)


def main():
    out = Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
    rgb = scene()
    for name in sys.argv[2:]: shoot(name, rgb).save(out / f'{name}.png'); print(name)
    if len(sys.argv) > 2: return
    sheet = Image.new('RGB', (3 * 960 + 4 * 24, 2 * 720 + 3 * 24), (24, 26, 30))
    for k, name in enumerate(SCREENS): sheet.paste(Image.open(out / f'{name}.png'), (24 + k % 3 * 984, 24 + k // 3 * 744))
    sheet.resize((sheet.width // 2, sheet.height // 2), Image.LANCZOS).save(out / 'menu.png', optimize=True)


if __name__ == '__main__':
    main()
