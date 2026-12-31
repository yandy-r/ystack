"""Exercise the init workflow's placeholder substitution with GNU sed."""

import subprocess
import unittest
from pathlib import Path

TEMPLATE = Path(__file__).resolve().parents[1] / "ycc/skills/init/templates/github/workflows/pr-title-autofix.yml.tmpl"


class PlaceholderTests(unittest.TestCase):
    def test_placeholder_boundaries(self) -> None:
        script = TEMPLATE.read_text(encoding="utf-8")
        expression = script.split("sed -E", 1)[1].split("'")[1]
        cases = {
            "wipe stale cache": "wipe stale cache",
            "Drafting release notes": "Drafting release notes",
            "WIP-cleanup": "WIP-cleanup",
            "Draft(scope): update": "Draft(scope): update",
            "WIP:fix": "fix",
            "  dRaFt\t: fix": "fix",
            "WIP": "",
            "Draft": "",
            "[WIP]fix": "fix",
            "[Draft] fix": "fix",
            "Initial plan for #42: fix": "fix",
        }
        for title, expected in cases.items():
            with self.subTest(title=title):
                result = subprocess.run(
                    ["sed", "-E", expression], input=title, text=True, capture_output=True, check=True
                )
                self.assertEqual(result.stdout, expected)


if __name__ == "__main__":
    unittest.main()
