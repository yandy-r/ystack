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
from generate_tree_common import should_transform_text, write_skill_tree  # noqa: E402


class SharedTreeTestCase(unittest.TestCase):
    def test_text_policy(self) -> None:
        self.assertTrue(should_transform_text(Path("example.PY")))
        self.assertFalse(should_transform_text(Path("example.PY"), python=False))
        self.assertTrue(should_transform_text(Path("Makefile"), python=False))
        self.assertFalse(should_transform_text(Path("image.png")))

    def test_skill_writer_preserves_modes_and_exclusions(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            src, dest = Path(tmp) / "src", Path(tmp) / "dest"
            src.mkdir()
            (src / "run.sh").write_bytes(b"input")
            (src / "run.sh").chmod(0o751)
            (src / "raw.md").write_bytes(b"\xff")
            (src / "skip.md").touch()
            (dest / "skills").mkdir(parents=True)
            sidecar = Path("skills/policy.yaml")
            (dest / sidecar).touch()
            (dest / "skills/stale").touch()

            def render(source: Path, rel: Path, out: Path) -> None:
                out.write_bytes(source.read_bytes().upper())

            files = write_skill_tree(
                src,
                dest,
                False,
                [Path("skills")],
                lambda rel: Path("skills") / rel,
                render,
                verbatim={"raw.md"},
                omitted={"skip.md"},
                additional=[sidecar],
            )
            self.assertEqual(files, {sidecar, Path("skills/run.sh"), Path("skills/raw.md")})
            self.assertEqual(set((dest / "skills").iterdir()), {dest / path for path in files})
            self.assertEqual((dest / "skills/raw.md").read_bytes(), b"\xff")
            self.assertEqual((dest / "skills/run.sh").read_bytes(), b"INPUT")
            self.assertEqual((dest / "skills/run.sh").stat().st_mode & 0o777, 0o751)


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
