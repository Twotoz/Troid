"""Troid: FPGA bitstream for the GW1N-LV9LQ100C6/I5 with the open tools.

    pip install yowasp-yosys yowasp-nextpnr-himbaechel-gowin apycula
    python fpga/build.py [--pins troid.cst] [--seed 1] [--out fpga/build]

Without --pins the I/O sits on arbitrary pins (boards/fit_only.cst): that proves
fit and timing; no bitstream is made, because it could not work on a board."""
import argparse, re, shutil, subprocess, sys
from pathlib import Path
F = Path(__file__).resolve().parent
DEV = 'GW1N-LV9LQ100C6/I5'


def tool(*names):
    for n in names:
        p = shutil.which(n)
        if p: return p
    sys.exit(f'not found: {" / ".join(names)}')


def main():
    ap = argparse.ArgumentParser(); ap.add_argument('--pins', type=Path); ap.add_argument('--seed', default='1')
    ap.add_argument('--out', type=Path, default=F / 'build'); ap.add_argument('--synth-only', action='store_true')
    ap.add_argument('--short', default='8', help='carry chains up to this width become LUTs: the placer needs few chains')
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
    log = out / 'pnr.log'
    subprocess.run([tool('nextpnr-himbaechel', 'yowasp-nextpnr-himbaechel-gowin'), '-q', '-l', str(log), '--json', str(out / 'troid.json'),
                    '--write', str(out / 'troid_pnr.json'), '--device', DEV, '--vopt', 'family=GW1N-9', '--vopt', f'cst={cst}',
                    '--freq', '40', '--timing-allow-fail', '--seed', a.seed], cwd=F, check=True)
    t = log.read_text()
    for l in re.findall(r'(?:LUT4|DFF|BSRAM|MULT\w+|ALU): +\d+/ +\d+ +\d+%', t): print(l)
    fmax = {}
    for c, f in re.findall(r"Max frequency for clock +'(\S+)': ([\d.]+) MHz", t): fmax[c] = float(f)    # the last one is after routing
    print(fmax)
    if any(f < 40 for f in fmax.values()): sys.exit('timing not met (40 MHz)')
    if a.pins:
        subprocess.run([tool('gowin_pack'), '-d', 'GW1N-9', '-o', str(out / 'troid.fs'), str(out / 'troid_pnr.json')], check=True)
        print(out / 'troid.fs')


if __name__ == '__main__':
    main()
