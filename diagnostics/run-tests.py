#!/usr/bin/env python3
"""Run isolated VMD checks with checked-in fixtures and archive diagnostic logs."""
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
             'load-topology', 'load-views', 'save-safety']
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--test', choices=tests, help='run only the selected check')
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
