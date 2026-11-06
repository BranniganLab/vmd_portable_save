"""Regression checks for launchers that hide crashes behind exit status zero."""
import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location('runner', Path(__file__).with_name('run-tests.py'))
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)


class ResultTests(unittest.TestCase):
    """Check crash precedence over assertions and launcher success."""

    def test_masked_crashes(self):
        """Crash messages must win over PASS and zero status, including shutdown."""
        for message in ['Segmentation fault (core dumped)', 'vmd > Segmentation fault',
                        'Aborted', 'Bus error',
                        'max size for a Tcl value (2147483647 bytes) exceeded']:
            with self.subTest(message=message):
                self.assertTrue(runner.classify_result(0, 'PASS: checks\n' + message)
                                .startswith('CRASH (after assertions passed'))
                self.assertTrue(runner.classify_result(0, message)
                                .startswith('CRASH (before completion'))

    def test_exit_and_markers(self):
        """Require clean exit and PASS; preserve unsupported and ordinary failures."""
        self.assertEqual(runner.classify_result(0, 'PASS: checks\n'), 'PASS')
        for status in [-11, 139]:
            self.assertTrue(runner.classify_result(status, 'PASS: checks').startswith('CRASH'))
        for status, output in [(1, 'PASS: checks'), (0, 'no marker'),
                               (0, 'PASS: checks\nFAIL: cleanup')]:
            self.assertTrue(runner.classify_result(status, output).startswith('FAIL'))
        self.assertTrue(runner.classify_result(2, 'UNSUPPORTED: Tcl').startswith('UNSUPPORTED'))


if __name__ == '__main__':
    unittest.main()
