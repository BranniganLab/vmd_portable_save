#!/usr/bin/env python3
"""Run isolated VMD checks with generated fixtures and archive diagnostic logs."""
import argparse
import datetime
import os
from pathlib import Path
import platform
import re
import shutil
import signal
import subprocess
import tarfile
import tempfile


def write_topology(path):
    """Write a synthetic three-atom AMBER topology for reader/round-trip checks."""
    pointers = [3, 1, 0, 2, 0, 0, 0, 0, 0, 0, 3, 1, 2, 0, 0, 1, 0, 0,
                1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 0, 0]
    sections = [
        ('TITLE', '20a4', ['TEST']), ('POINTERS', '10I8', pointers),
        ('ATOM_NAME', '20a4', ['C1', 'C2', 'C3']),
        ('CHARGE', '5E16.8', [0., 0., 0.]), ('MASS', '5E16.8', [12., 12., 12.]),
        ('ATOM_TYPE_INDEX', '10I8', [1, 1, 1]),
        ('NUMBER_EXCLUDED_ATOMS', '10I8', [1, 1, 1]),
        ('NONBONDED_PARM_INDEX', '10I8', [1]),
        ('RESIDUE_LABEL', '20a4', ['MOL']), ('RESIDUE_POINTER', '10I8', [1]),
        ('BOND_FORCE_CONSTANT', '5E16.8', [100.]),
        ('BOND_EQUIL_VALUE', '5E16.8', [1.5]),
        ('LENNARD_JONES_ACOEF', '5E16.8', [1.]),
        ('LENNARD_JONES_BCOEF', '5E16.8', [1.]),
        ('BONDS_INC_HYDROGEN', '10I8', []),
        ('BONDS_WITHOUT_HYDROGEN', '10I8', [0, 3, 1, 3, 6, 1]),
        ('ANGLES_INC_HYDROGEN', '10I8', []), ('ANGLES_WITHOUT_HYDROGEN', '10I8', []),
        ('DIHEDRALS_INC_HYDROGEN', '10I8', []), ('DIHEDRALS_WITHOUT_HYDROGEN', '10I8', []),
        ('EXCLUDED_ATOMS_LIST', '10I8', [0, 0, 0]),
        ('AMBER_ATOM_TYPE', '20a4', ['CT', 'CT', 'CT']),
        ('TREE_CHAIN_CLASSIFICATION', '20a4', ['M', 'M', 'M']),
        ('JOIN_ARRAY', '10I8', [0, 0, 0]), ('IROTAT', '10I8', [0, 0, 0]),
    ]
    with path.open('w') as stream:
        stream.write('%VERSION  VERSION_STAMP = V0001.000\n')
        for name, fmt, values in sections:
            stream.write(f'%FLAG {name}\n%FORMAT({fmt})\n')
            width = 10 if fmt == '10I8' else 5 if fmt == '5E16.8' else 20
            for start in range(0, len(values), width):
                chunk = values[start:start + width]
                stream.write(''.join(f'{v:8d}' if fmt == '10I8' else
                                     f'{v:16.8E}' if fmt == '5E16.8' else
                                     f'{v:<4}' for v in chunk) + '\n')
            if not values:
                stream.write('\n')


def run_check(command, env, root, log, timeout):
    """Capture a test process; kill its entire process group after timeout."""
    with log.open('w') as output:
        try:
            process = subprocess.Popen(command, cwd=root, env=env, stdout=output,
                                       stderr=subprocess.STDOUT, start_new_session=True)
        except OSError as error:
            output.write(str(error) + '\n')
            return 'FAIL (could not launch VMD)'
        try:
            code = process.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGKILL)
            process.wait()
            return 'TIMEOUT'
    return classify_result(code, log.read_text(errors='replace'))


def classify_result(code, output):
    """Reject crash text even when a launcher masks the child process exit status."""
    lines = output.splitlines()
    passed = any(line.startswith('PASS: ') for line in lines)
    crash = re.search(r'segmentation fault|core dumped|bus error|\baborted\b|'
                      r'max size for a Tcl value.*exceeded', output, re.IGNORECASE)
    if crash or code < 0 or code in (134, 135, 139):
        phase = 'after assertions passed' if passed else 'before completion'
        return f'CRASH ({phase}; exit {code}; see log)'
    if any(line.startswith('FAIL: ') for line in lines):
        return f'FAIL (exit {code}; see log)'
    if code == 0 and passed:
        return 'PASS'
    if any(line.startswith('UNSUPPORTED: ') for line in lines):
        return 'UNSUPPORTED (see log)'
    return f'FAIL (exit {code}; see log)'


def main():
    """Discover VMD, run every check, and retain logs in a timestamped archive."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--vmd', default=os.environ.get('VMD', 'vmd'),
                        help='VMD executable (default: VMD environment variable or vmd on PATH)')
    parser.add_argument('--timeout', type=int, default=180,
                        help='maximum seconds per test (default: 180)')
    args = parser.parse_args()
    if args.timeout < 1:
        parser.error('--timeout must be positive')
    root = Path(__file__).resolve().parents[1]
    stamp = datetime.datetime.now().strftime('%Y%m%d-%H%M%S')
    results = Path(tempfile.mkdtemp(prefix=f'vmd-diagnostics-{stamp}-', dir=Path.cwd()))
    executable = shutil.which(args.vmd)
    summary = [f'Platform: {platform.platform()}', f'VMD executable: {executable or args.vmd}']
    revision = 'unknown'
    if shutil.which('git'):
        revision = subprocess.run(['git', 'rev-parse', 'HEAD'], cwd=root,
                                  capture_output=True, text=True).stdout.strip() or 'unknown'
    summary.append(f'Revision: {revision}')
    failed = False
    with tempfile.TemporaryDirectory(prefix='vmd-test-fixtures-') as temporary:
        fixture = Path(temporary) / 'synthetic.parm7'
        write_topology(fixture)
        env = os.environ.copy()
        env['VMD_TEST_TOPOLOGY'] = str(fixture)
        env['PORTABLE_PROBE_ROOT'] = temporary
        for test in ['probe-empty-shutdown', 'probe-native-delete', 'probe-native-shutdown',
                     'probe-save-delete', 'probe-save-shutdown', 'probe-psf-dcd-delete',
                     'capture-current', 'export-molecules', 'load-single',
                     'load-topology', 'load-views', 'save-safety']:
            env['PORTABLE_TEST'] = test
            driver = 'crash-probe.tcl' if test.startswith('probe-') else 'test-driver.tcl'
            status = run_check([executable or args.vmd, '-dispdev', 'text', '-startup',
                                '/dev/null', '-e', str(root / 'diagnostics' / driver)],
                               env, root, results / f'{test}.log', args.timeout)
            line = f'{test}: {status}'
            print(line, flush=True)
            summary.append(line)
            failed |= status != 'PASS'
    (results / 'summary.txt').write_text('\n'.join(summary) + '\n')
    archive = results.with_suffix('.tar.gz')
    with tarfile.open(archive, 'w:gz') as output:
        output.add(results, arcname=results.name)
    print(f'Send this file back: {archive}', flush=True)
    return int(failed)


if __name__ == '__main__':
    raise SystemExit(main())
