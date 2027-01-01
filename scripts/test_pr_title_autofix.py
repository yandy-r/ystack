"""Exercise the init workflow's placeholder substitution with GNU sed."""

import subprocess
import unittest
from pathlib import Path

import yaml

TEMPLATE = Path(__file__).resolve().parents[1] / "ycc/skills/init/templates/github/workflows/pr-title-autofix.yml.tmpl"


class WorkflowTests(unittest.TestCase):
    def test_validation_waits_for_autofix(self) -> None:
        workflow = yaml.load(TEMPLATE.with_name("pr-title.yml.tmpl").read_text(), Loader=yaml.BaseLoader)
        autofix = yaml.load(TEMPLATE.read_text(), Loader=yaml.BaseLoader)
        self.assertEqual(set(autofix["on"]), {"workflow_call"})
        jobs = workflow["jobs"]
        self.assertEqual(jobs["autofix"]["uses"], "./.github/workflows/pr-title-autofix.yml")
        self.assertEqual(jobs["autofix"]["if"], "github.event.action != 'synchronize'")
        self.assertEqual(jobs["lint"]["needs"], "autofix")
        # A skipped or failed repair must never skip the required check.
        self.assertEqual(jobs["lint"]["if"], "!cancelled()")
        self.assertEqual(workflow["permissions"], {"pull-requests": "read"})
        self.assertNotIn("permissions", jobs["lint"])
        self.assertTrue(jobs["lint"]["steps"][0]["uses"].startswith("amannn/action-semantic-pull-request@"))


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
