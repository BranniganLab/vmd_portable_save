#!/usr/bin/env python3
"""Run isolated VMD checks with checked-in fixtures and archive diagnostic logs."""
import argparse
from array import array
import datetime
import os
from pathlib import Path
import platform
import re
import shutil
import signal
import struct
import subprocess
import sys
import tarfile
import tempfile


# 2,160,000,000 coordinate bytes before the DCD record markers and header.
LARGE_ATOMS, LARGE_FRAMES, LARGE_MINIMUM = 200_000, 900, 2**31 - 1


def write_large_dcd(path, fixture, atoms, frames):
    """Write an opt-in DCD fixture with a distinct first coordinate in each frame."""
    # Source DCD, staged DCD, float32 reference, user channels, and metadata.
    required = atoms * frames * 52 + 512 * 1024**2
    if shutil.disk_usage(path.parent).free < required:
        raise OSError(f'Large check requires {required:,} free bytes in {path.parent}')
    # Reuse the checked-in little-endian, cell-free DCD header and patch its counts.
    with fixture.open('rb') as source:
        header = bytearray(source.read(196))
    struct.pack_into('<i', header, 8, frames)
    struct.pack_into('<i', header, 188, atoms)
    axes = [array('f', (3 * ((atom // stride) % 64) for atom in range(atoms)))
            for stride in (1, 64, 4096)]
    if sys.byteorder != 'little':
        for axis in axes:
            axis.byteswap()
    marker = struct.pack('<i', 4 * atoms)
    x, y, z = (axis.tobytes() for axis in axes)
    with path.open('wb') as output:
        output.write(header)
        for frame in range(frames):
            output.write(marker)
            output.write(struct.pack('<f', frame / 8))
            output.write(memoryview(x)[4:])
            output.write(marker)
            for axis in (y, z):
                output.write(marker)
                output.write(axis)
                output.write(marker)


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
    tests = ['probe-empty-shutdown', 'probe-native-delete', 'probe-native-shutdown',
             'probe-save-delete', 'probe-save-shutdown', 'probe-psf-dcd-delete',
             'capture-current', 'export-molecules', 'export-trajectory', 'load-single',
             'load-topology', 'load-views', 'save-safety', 'load-channels', 'save-current-frame', 'load-timing', 'load-validation']
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--test', choices=[*tests, 'load-large'],
                        help='run one check (load-large is opt-in)')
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
    with tempfile.TemporaryDirectory(prefix='vmd-test-probes-') as temporary:
        env = os.environ.copy()
        env.pop('VMD_TEST_TOPOLOGY', None)
        env.pop('VMD_TEST_COORDINATES', None)
        env['PORTABLE_PROBE_ROOT'] = temporary
        for test in [args.test] if args.test else tests:
            env['PORTABLE_TEST'] = test
            driver = 'crash-probe.tcl' if test.startswith('probe-') else 'test-driver.tcl'
            log = results / f'{test}.log'
            try:
                if test == 'load-large' and executable:
                    print('Preparing the large DCD fixture...', flush=True)
                    write_large_dcd(Path(temporary) / 'large.dcd',
                                    root / 'tests' / 'fixtures' / 'three-atom.dcd',
                                    LARGE_ATOMS, LARGE_FRAMES)
                    env['PORTABLE_LARGE_ATOMS'] = str(LARGE_ATOMS)
                    env['PORTABLE_LARGE_FRAMES'] = str(LARGE_FRAMES)
                    env['PORTABLE_LARGE_MINIMUM'] = str(LARGE_MINIMUM)
            except OSError as error:
                log.write_text(f'Could not prepare the large DCD fixture: {error}\n')
                status = 'FAIL (could not prepare fixture; see log)'
            else:
                status = run_check([executable or args.vmd, '-dispdev', 'text', '-startup',
                                    '/dev/null', '-e', str(root / 'diagnostics' / driver)],
                                   env, root, log, args.timeout)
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
