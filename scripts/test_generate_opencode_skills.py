#!/usr/bin/env python3
"""Regressions for the opencode file-copy skill generator's home-path rewrite."""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import generate_opencode_skills as skills  # noqa: E402
from generate_codex_common import expand_quoted_home  # noqa: E402
from generate_opencode_common import apply_opencode_text_transforms  # noqa: E402

FORGE_PRIMARY = 'FORGE_LIB="${SCRIPT_DIR}/../../../shared/scripts/lib/forge.sh"'
FORGE_FALLBACK = '[[ -f "$FORGE_LIB" ]] || FORGE_LIB="${HOME}/.config/opencode/shared/scripts/lib/forge.sh"'


class HomePathTestCase(unittest.TestCase):
    temp: tempfile.TemporaryDirectory[str]
    root: Path
    written: set[Path]

    @classmethod
    def setUpClass(cls) -> None:
        cls.temp = tempfile.TemporaryDirectory()
        cls.root = Path(cls.temp.name)
        cls.written = skills.write_tree(cls.root, dry_run=False)

    @classmethod
    def tearDownClass(cls) -> None:
        cls.temp.cleanup()

    def read(self, rel: str) -> str:
        return (self.root / rel).read_text(encoding="utf-8")

    def test_double_quoted_home_paths_use_an_expandable_home(self) -> None:
        # A quoted `~` is never expanded by bash, in scripts or in Markdown snippets.
        script = self.read("skills/research-to-issues/scripts/validate-prerequisites.sh")
        self.assertIn(FORGE_PRIMARY + "\n" + FORGE_FALLBACK + "\n", script)
        self.assertIn(
            '\nbash "${HOME}/.config/opencode/skills/backport/scripts/find-pending.sh" --repo .',
            self.read("skills/backport/SKILL.md"),
        )
        for rel in sorted(self.written):
            if rel.suffix in {".sh", ".bash", ".md"}:
                with self.subTest(path=rel):
                    self.assertNotIn('"~/.config/opencode/', self.read(rel.as_posix()))

    def test_unquoted_references_keep_the_home_shorthand(self) -> None:
        skill = self.read("skills/research-to-issues/SKILL.md")
        self.assertIn("\n~/.config/opencode/skills/research-to-issues/scripts/validate-prerequisites.sh ", skill)
        script = self.read("shared/scripts/pr-guard.sh")
        self.assertIn("#   ~/.config/opencode/shared/references/branching-model.md#rules", script)

    def test_python_and_other_non_shell_output_keeps_quoted_tilde(self) -> None:
        # The ${HOME} rewrite is shell/Markdown-only: a generated Python file
        # must keep expanduser("~/.claude/x") semantics (a literal "~/" string),
        # never "${HOME}" — Python would not expand that.
        raw = 'location = os.path.expanduser("~/.claude/state.json")\npath = "~/.claude/hooks"\n'
        transformed = apply_opencode_text_transforms(raw, {}, output_suffix=".py")
        self.assertIn('os.path.expanduser("~/.config/opencode/state.json")', transformed)
        self.assertIn('"~/.config/opencode/hooks"', transformed)
        self.assertNotIn("${HOME}", transformed)

    def test_repo_relative_shared_paths_map_to_the_shared_layout(self) -> None:
        raw = "Run `ycc/skills/_shared/scripts/x.sh` then `ycc/skills/foo/scripts/y.sh`.\n"
        transformed = apply_opencode_text_transforms(raw, {})
        self.assertIn("`.opencode-plugin/shared/scripts/x.sh`", transformed)
        self.assertIn("`.opencode-plugin/skills/foo/scripts/y.sh`", transformed)
        self.assertNotIn("skills/_shared/", transformed)

    def test_shell_output_still_expands_quoted_home(self) -> None:
        raw = '[[ -f "$LIB" ]] || LIB="~/.claude/shared/scripts/lib/forge.sh"\n'
        transformed = apply_opencode_text_transforms(raw, {}, output_suffix=".sh")
        self.assertIn('"${HOME}/.config/opencode/shared/scripts/lib/forge.sh"', transformed)

    def test_expand_quoted_home_gates_on_suffix(self) -> None:
        self.assertEqual(
            expand_quoted_home('x = "~/.codex/y"', ".codex/", ".py"),
            'x = "~/.codex/y"',
        )
        self.assertEqual(
            expand_quoted_home('x = "~/.codex/y"', ".codex/", ".json"),
            'x = "~/.codex/y"',
        )
        self.assertEqual(
            expand_quoted_home('x = "~/.codex/y"', ".codex/", ".sh"),
            'x = "${HOME}/.codex/y"',
        )
        self.assertEqual(
            expand_quoted_home('x = "~/.codex/y"', ".codex/", ".bash"),
            'x = "${HOME}/.codex/y"',
        )
        self.assertEqual(
            expand_quoted_home('x = "~/.codex/y"', ".codex/", ".md"),
            'x = "${HOME}/.codex/y"',
        )
        self.assertEqual(expand_quoted_home('x = "~/.codex/y"', ".codex/", ""), 'x = "~/.codex/y"')


class BundleAuthorSourcePathTestCase(unittest.TestCase):
    """YAN-3533: the packaged scaffold must write ycc/ source, never the bundle."""

    SOURCE = Path(__file__).resolve().parent.parent / "ycc/skills/bundle-author"
    temp: tempfile.TemporaryDirectory[str]
    root: Path
    written: set[Path]

    @classmethod
    def setUpClass(cls) -> None:
        cls.temp = tempfile.TemporaryDirectory()
        cls.root = Path(cls.temp.name)
        cls.written = skills.write_tree(cls.root, dry_run=False)

    @classmethod
    def tearDownClass(cls) -> None:
        cls.temp.cleanup()

    def read(self, rel: str) -> str:
        return (self.root / rel).read_text(encoding="utf-8")

    def test_scaffold_script_is_byte_identical_to_source(self) -> None:
        rel = "skills/bundle-author/scripts/scaffold-skill.sh"
        self.assertEqual(self.read(rel), (self.SOURCE / "scripts/scaffold-skill.sh").read_text(encoding="utf-8"))

    def test_docs_name_source_paths(self) -> None:
        for rel in sorted(self.written):
            if rel.parts[:2] == ("skills", "bundle-author"):
                with self.subTest(path=rel):
                    content = self.read(rel.as_posix())
                    for bundle_path in (
                        ".opencode-plugin/skills/",
                        ".opencode-plugin/agents/",
                        ".opencode-plugin/shared/",
                    ):
                        self.assertNotIn(bundle_path, content)
                    self.assertNotIn("ycc/.opencode-plugin/plugin.json", content)

    def test_generated_scaffold_writes_into_ycc_skills(self) -> None:
        script = self.root / "skills/bundle-author/scripts/scaffold-skill.sh"
        with tempfile.TemporaryDirectory() as tmp:
            checkout = Path(tmp)
            (checkout / "ycc/.claude-plugin").mkdir(parents=True)
            (checkout / "ycc/.claude-plugin/plugin.json").write_text("{}\n", encoding="utf-8")
            (checkout / "ycc/agents").mkdir()
            shutil.copytree(
                self.SOURCE / "references/templates", checkout / "ycc/skills/bundle-author/references/templates"
            )
            # Drop hook-exported GIT_* so the fixture repo never touches the real one.
            env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
            env.update(GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull)
            subprocess.run(["git", "init", "-q", str(checkout)], check=True, env=env)
            result = subprocess.run(
                ["bash", str(script), "demo-skill", "--with-agent"],
                cwd=checkout,
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue((checkout / "ycc/skills/demo-skill/SKILL.md").is_file())
            self.assertTrue((checkout / "ycc/agents/demo-skill.md").is_file())
            self.assertFalse((checkout / ".opencode-plugin").exists())

    def test_source_authoring_examples_keep_claude_plugin_root(self) -> None:
        surface_map = self.read("skills/bundle-author/references/surface-map.md")
        self.assertIn("${CLAUDE_PLUGIN_ROOT}/skills/<kebab-name>/scripts/<name>.sh", surface_map)
        self.assertIn("${CLAUDE_PLUGIN_ROOT}/skills/<kebab-name>/references/<name>.md", surface_map)
        self.assertIn("${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/<name>.sh", surface_map)
        self.assertNotIn("~/.config/opencode/", surface_map)

        when_not = self.read("skills/bundle-author/references/when-not-to-scaffold.md")
        self.assertIn("${CLAUDE_PLUGIN_ROOT}/skills/_shared/scripts/<name>.sh", when_not)
        self.assertNotIn("~/.config/opencode/", when_not)

        template = self.read("skills/bundle-author/references/templates/skill-template.md")
        self.assertIn("${CLAUDE_PLUGIN_ROOT}/skills/{{NAME}}/scripts/<name>.sh", template)
        self.assertNotIn("~/.config/opencode/", template)

        skill = self.read("skills/bundle-author/SKILL.md")
        self.assertIn("~/.config/opencode/skills/bundle-author/scripts/scaffold-skill.sh", skill)
        self.assertNotIn("CLAUDE_PLUGIN_ROOT", skill)


if __name__ == "__main__":
    unittest.main()
