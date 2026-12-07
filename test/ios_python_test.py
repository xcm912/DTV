"""Regression coverage for arm64-only optional charset-normalizer binaries."""
import importlib.util
from pathlib import Path
import shutil
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
from prepare_ios_python import ARCHITECTURES, prepare, verify


class IOSPythonTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        for arch in ARCHITECTURES:
            package = self.root / arch / 'charset_normalizer'
            package.mkdir(parents=True)
            (package / 'md.py').write_text('# Python detector\n')
            # Other Python extensions are required and must remain untouched.
            (self.root / arch / 'required.so').write_bytes(b'required')

    def test_arm64_only_accelerators_are_removed_and_other_extensions_remain(self):
        for arch in ARCHITECTURES[:2]:
            package = self.root / arch / 'charset_normalizer'
            (package / 'md.cpython-313-ios.so').write_bytes(b'arm64-only')
            (package / 'md__mypyc.cpython-313-ios.so').write_bytes(b'arm64-only')
        self.assertEqual(len(prepare(self.root)), 4)
        for arch in ARCHITECTURES:
            self.assertTrue((self.root / arch / 'required.so').exists())
            self.assertTrue((self.root / arch / 'charset_normalizer/md.py').exists())
        self.assertEqual(prepare(self.root), [])

    def test_missing_python_fallback_fails_before_removing_any_binary(self):
        binary = self.root / ARCHITECTURES[0] / 'charset_normalizer/md.ios.so'
        binary.write_bytes(b'arm64-only')
        (self.root / ARCHITECTURES[-1] / 'charset_normalizer/md.py').unlink()
        with self.assertRaisesRegex(RuntimeError, 'Python implementation missing'):
            prepare(self.root)
        self.assertTrue(binary.exists())

    @unittest.skipUnless(importlib.util.find_spec('charset_normalizer'), 'installed detector needed for import verification')
    def test_real_detector_still_imports_and_detects_chinese_without_accelerators(self):
        import charset_normalizer
        source = Path(charset_normalizer.__file__).parent
        for arch in ARCHITECTURES:
            shutil.copytree(source, self.root / arch / 'charset_normalizer', dirs_exist_ok=True)
        prepare(self.root)
        verify(self.root)


if __name__ == '__main__':
    unittest.main()
