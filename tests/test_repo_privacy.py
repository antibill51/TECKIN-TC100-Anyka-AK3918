"""Nothing about the owner's home or computers in the public files (owner, 2026-12-30). Name the cameras IPCAM1 / IPCAM2, use
the made-up 192.168.77.0/24 or 192.0.2.0/24, "the owner's computer", "a NAS"; no local path, no name of a private machine."""
import re
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RULES = {
    'local path of a person': r'/Users/[A-Za-z]|/home/(?!runner\b|ci\b|user\b|me\b|claude\b)[a-z]+/|~/Downloads/',
    'last number of a real address': r'(?:\b(?:la|the|sur|on|de)\s+`?|`|\()\.(?:24|11)(?![\w.])',
    'private infrastructure': r'(?i)\bproxmox\b|\blxc\b',
}


class Privacy(unittest.TestCase):
    def test_public_files(self):
        out = subprocess.run(['git', 'ls-files'], cwd=ROOT, capture_output=True, text=True, check=True).stdout.splitlines()
        bad = []
        for f in out:
            if not (f.startswith(('docs/', '.github/', 'tests/camera/')) or f.endswith('.md')) or f.endswith(('.png', '.jpg')):
                continue
            s = (ROOT / f).read_text(encoding='utf-8', errors='replace')
            for name, rx in RULES.items():
                bad += ['%s: %s: %r' % (f, name, m.group(0)) for m in re.finditer(rx, s)]
        self.assertEqual(bad, [])


if __name__ == '__main__':
    unittest.main()
