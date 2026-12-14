"""Exercise the signed test launcher's arguments and failure propagation."""

import pathlib
import subprocess
import sys
import tempfile
import unittest


RUNNER = pathlib.Path(sys.argv[1]).resolve()
ARCH = sys.argv[2]
del sys.argv[1:]


class MacOSTestRunnerTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="Confution runner ")
        self.addCleanup(self.directory.cleanup)
        self.root = pathlib.Path(self.directory.name)

    def bundle(self, source):
        code = self.root / "fixture.c"
        binary = self.root / "test bundle"
        code.write_text(source)
        subprocess.run(
            ["xcrun", "--sdk", "macosx", "clang", "-bundle", "-target",
             f"{ARCH}-apple-macosx15.0", str(code), "-o", str(binary)],
            check=True, capture_output=True,
        )
        return binary

    def launch(self, bundle):
        return subprocess.run(
            [str(RUNNER), "--test-bundle-path", str(bundle),
             "--testing-library", "swift-testing", "--no-parallel"],
            capture_output=True, text=True, timeout=30,
        )

    def test_forwards_arguments_and_preserves_test_failure(self):
        binary = self.bundle('''
            #include <string.h>
            int main(int argc, char **argv) {
                if (argc != 6 || strcmp(argv[3], "--testing-library") ||
                    strcmp(argv[4], "swift-testing") ||
                    strcmp(argv[5], "--no-parallel")) return 24;
                return 23;
            }
        ''')
        self.assertEqual(self.launch(binary).returncode, 23)

    def test_missing_bundle_fails_instead_of_reporting_success(self):
        result = self.launch(self.root / "missing")
        self.assertEqual(result.returncode, 70)
        self.assertIn("Unable to load test bundle", result.stderr)

    def test_missing_entry_point_fails_instead_of_reporting_success(self):
        binary = self.bundle("int fixture(void) { return 0; }")
        result = self.launch(binary)
        self.assertEqual(result.returncode, 70)
        self.assertIn("Unable to find test entry point", result.stderr)


if __name__ == "__main__":
    unittest.main()
