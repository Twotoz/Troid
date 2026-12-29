"""Troid: FPGA bitstream for the GW1N-LV9LQ100C6/I5 with the open tools.

    pip install yowasp-yosys yowasp-nextpnr-himbaechel-gowin apycula
    python fpga/build.py [--pins troid.cst] [--seed 1,2,3] [--out fpga/build]

Without --pins the I/O sits on arbitrary pins (boards/fit_only.cst): that proves
fit and timing; no bitstream is made, because it could not work on a board."""
import argparse, os, re, shutil, subprocess, sys, time
from pathlib import Path
F = Path(__file__).resolve().parent
DEV = 'GW1N-LV9LQ100C6/I5'


def tool(*names):
    for n in names:
        p = shutil.which(n)
        if p: return p
    sys.exit(f'not found: {" / ".join(names)}')


def fmax(log):
    r = {}                                                        # the last figure per clock is the one after routing
    for c, f in re.findall(r"Max frequency for clock +'(\S+)': ([\d.]+) MHz", log.read_text()): r[c] = float(f)
    return r


def main():
    ap = argparse.ArgumentParser(); ap.add_argument('--pins', type=Path); ap.add_argument('--seed', default=','.join(map(str, range(1, 25))))
    ap.add_argument('--jobs', type=int, default=os.cpu_count() or 2); ap.add_argument('--timeout', type=int, default=900)
    ap.add_argument('--out', type=Path, default=F / 'build'); ap.add_argument('--synth-only', action='store_true')
    ap.add_argument('--short', default='9', help='carry chains up to this width become LUTs: the placer needs few chains')
    ap.add_argument('--effort', default='400', help='placer attempts per cell = cells^2 / this: give up early, the next seed is cheaper')
    a = ap.parse_args()
    out = a.out.resolve(); out.mkdir(parents=True, exist_ok=True)
    src = sorted((F / 'rtl').rglob('*.v')); inc = sorted({p.parent for p in (F / 'rtl').rglob('*.v*')})
    rel = lambda p: str(p.relative_to(F))
    ys = (F / 'synth/synth.ys.in').read_text()
    for k, v in {'INC': ' '.join(f'-I{rel(p)}' for p in inc), 'SRC': ' '.join(map(rel, src)), 'OUT': str(out), 'SYNTH': 'synth', 'SHORT': a.short,
                 'G': 'synth_gowin -family gw1n -nodsp -nowidelut -top troid_top'}.items():
        ys = ys.replace(f'@{k}@', v)
    (out / 'synth.ys').write_text(ys)
    subprocess.run([tool('yosys', 'yowasp-yosys'), '-q', '-l', str(out / 'synth.log'), '-s', str(out / 'synth.ys')], cwd=F, check=True)
    if a.synth_only: return   # noqa: E701
    cst = (a.pins or F / 'boards/fit_only.cst').resolve()
    # Near this fill a placement either legalises within minutes or not at all,
    # by seed: several run side by side and the first good one is kept.
    npr = tool('nextpnr-himbaechel', 'yowasp-nextpnr-himbaechel-gowin')
    todo, run, best = a.seed.split(','), {}, None
    while best is None and (todo or run):
        while todo and len(run) < a.jobs:
            k = todo.pop(0)
            run[k] = (time.time(), subprocess.Popen([npr, '-q', '-l', str(out / f'pnr_{k}.log'), '--json', str(out / 'troid.json'),
                      '--write', str(out / f'pnr_{k}.json'), '--device', DEV, '--vopt', 'family=GW1N-9', '--vopt', f'cst={cst}',
                      '--freq', '40', '--timing-allow-fail', '--seed', k, '--placer-heap-cell-placement-timeout', a.effort], cwd=F, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
        time.sleep(1)
        for k, (t0, p) in list(run.items()):
            if p.poll() is None and time.time() - t0 < a.timeout: continue
            if p.poll() is None: p.kill()
            del run[k]
            f = fmax(out / f'pnr_{k}.log') if p.wait() == 0 else {}
            print(f'seed {k}:', f or 'no placement', flush=True)
            if f and min(f.values()) >= 40: best = k; break
    for _, p in run.values(): p.kill()
    if best is None: sys.exit('no seed placed and met 40 MHz')
    for l in re.findall(r'(?:LUT4|DFF|BSRAM|MULT\w+|ALU): +\d+/ +\d+ +\d+%', (out / f'pnr_{best}.log').read_text()): print(l)
    shutil.copy(out / f'pnr_{best}.json', out / 'troid_pnr.json')
    if a.pins:
        subprocess.run([tool('gowin_pack'), '-d', 'GW1N-9', '-o', str(out / 'troid.fs'), str(out / 'troid_pnr.json')], check=True)
        print(out / 'troid.fs')


if __name__ == '__main__':
    main()
