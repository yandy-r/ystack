#!/usr/bin/env python3
"""Regressions for the agents-target text transforms' quoted-home rewrite."""

from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import generate_agents_skills as skills  # noqa: E402
from generate_agents_common import apply_agents_text_transforms, transform_skill_markdown  # noqa: E402


class QuotedHomeSuffixTestCase(unittest.TestCase):
    def test_quoted_helper_prefix_matches_command(self) -> None:
        command = 'bash "${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/run.sh"'
        raw = f"---\nname: demo\ndescription: Demo\nallowed-tools:\n  - 'Bash({command}:*)'\n---\n{command}\n"
        output = transform_skill_markdown(raw)
        self.assertEqual(output.count('bash "${HOME}/.agents/ycc-shared/scripts/run.sh"'), 2)

    def test_python_output_keeps_quoted_tilde(self) -> None:
        # Python (or JSON/YAML/...) must keep the literal "~/" string:
        # os.path.expanduser would not expand "${HOME}".
        # The input reaches the gate: the agents pass only rewrites "~/.agents/".
        raw = 'location = os.path.expanduser("~/.agents/state.json")\n'
        transformed = apply_agents_text_transforms(raw, output_suffix=".py")
        self.assertIn('os.path.expanduser("~/.agents/state.json")', transformed)
        self.assertNotIn("${HOME}", transformed)

    def test_shell_output_expands_quoted_home(self) -> None:
        raw = '[[ -f "$LIB" ]] || LIB="~/.agents/ycc-shared/scripts/lib/forge.sh"\n'
        transformed = apply_agents_text_transforms(raw, output_suffix=".sh")
        self.assertIn('"${HOME}/.agents/ycc-shared/scripts/lib/forge.sh"', transformed)
        self.assertNotIn('"~/.agents/', transformed)


class BundleAuthorSourcePathTestCase(unittest.TestCase):
    def test_source_authoring_examples_keep_claude_plugin_root(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            skills.write_tree(root, dry_run=False)

            surface_map = (root / "skills/bundle-author/references/surface-map.md").read_text(encoding="utf-8")
            self.assertIn("${CLAUDE_PLUGIN_ROOT}/skills/<kebab-name>/scripts/<name>.sh", surface_map)
            self.assertIn("${CLAUDE_PLUGIN_ROOT}/skills/<kebab-name>/references/<name>.md", surface_map)
            self.assertIn("${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/<name>.sh", surface_map)
            self.assertNotIn("~/.agents/", surface_map)

            when_not = (root / "skills/bundle-author/references/when-not-to-scaffold.md").read_text(encoding="utf-8")
            self.assertIn("${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/<name>.sh", when_not)
            self.assertNotIn("~/.agents/", when_not)

            template = (root / "skills/bundle-author/references/templates/skill-template.md").read_text(
                encoding="utf-8"
            )
            self.assertIn("${CLAUDE_PLUGIN_ROOT}/skills/{{NAME}}/scripts/<name>.sh", template)
            self.assertNotIn("~/.agents/", template)

            skill = (root / "skills/bundle-author/SKILL.md").read_text(encoding="utf-8")
            self.assertIn("~/.agents/skills/bundle-author/scripts/scaffold-skill.sh", skill)
            self.assertNotIn("CLAUDE_PLUGIN_ROOT", skill)


if __name__ == "__main__":
    unittest.main()
