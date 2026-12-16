"""Tests for upload_screenshots.py. No network: file listing and the dry run only.

    python3 -m unittest discover -s scripts/ci -p 'test_*.py' -v
"""
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import upload_screenshots as us  # noqa: E402

PNG = b"\x89PNG\r\n\x1a\n" + b"\0" * 20


def make_dir(names, content=PNG):
    root = tempfile.mkdtemp()
    folder = os.path.join(root, "screenshots", "iphone-6.3")
    os.makedirs(folder)
    for name in names:
        with open(os.path.join(folder, name), "wb") as handle:
            handle.write(content)
    return root


class ListingTests(unittest.TestCase):
    def test_png_files_in_name_order(self):
        root = make_dir(["02-track.png", "01-buddy.png", "notes.txt"])
        files = us.png_files(os.path.join(root, "screenshots", "iphone-6.3"))
        self.assertEqual([os.path.basename(f) for f in files], ["01-buddy.png", "02-track.png"])

    def test_missing_folder_is_empty(self):
        self.assertEqual(us.png_files("/nonexistent"), [])

    def test_dry_run_lists_without_network(self):
        root = make_dir(["01-buddy.png", "02-track.png"])
        lines = us.upload("2026.12.1", root, True)
        self.assertEqual(len(lines), 1)
        self.assertIn("01-buddy.png, 02-track.png", lines[0])

    def test_no_screenshots_is_an_error(self):
        with self.assertRaises(RuntimeError):
            us.upload("2026.12.1", tempfile.mkdtemp(), True)

    def test_not_a_png_is_an_error(self):
        root = make_dir(["01-buddy.png"], content=b"jpeg")
        with self.assertRaises(ValueError):
            us.upload("2026.12.1", root, True)


if __name__ == "__main__":
    unittest.main()
