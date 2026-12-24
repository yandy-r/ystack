#!/usr/bin/env python3
"""Per-entry selection and install coverage for install_slices.py."""

from __future__ import annotations

import contextlib
import io
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import install_slices


class InstallCoverageTest(unittest.TestCase):
    def test_shared_reference_requires_a_shipped_entry(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bundle = root / ".agents-plugin"
            (bundle / "skills/demo").mkdir(parents=True)
            (bundle / "skills/demo/SKILL.md").write_text("~/.agents/ycc-shared/helper.sh", encoding="utf-8")
            (bundle / "ycc-shared").mkdir()
            (bundle / "ycc-shared/helper.sh").touch()

            scripts = root / "scripts"
            scripts.mkdir()
            source = Path(__file__).resolve().parent
            validator = scripts / "validate-agents-install-coverage.sh"
            for name in (validator.name, "install_slices.py", "slice_deps.py", "slice_selection.py"):
                shutil.copy(source / name, scripts)

            # Change only the slice filter, keeping the backing file and reference intact.
            spec = scripts / "install_slices.py"
            with spec.open("a", encoding="utf-8") as f:
                f.write(
                    "\nfrom dataclasses import replace\n"
                    'skills, shared = SPECS["agents", "skills"]\n'
                    'SPECS["agents", "skills"] = (skills, replace(shared, only=("unshipped",)))\n'
                )
            result = subprocess.run([validator], capture_output=True, text=True)
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertIn("~/.agents/ycc-shared/", result.stderr)

            shutil.copy(source / spec.name, spec)
            result = subprocess.run([validator], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)


class SelectionTest(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.state_file = self.home / "state" / "installed-units.json"
        env = {"HOME": str(self.home), "YCC_MANAGED_CONFIG_STATE": str(self.state_file.parent / "managed.json")}
        patcher = patch.dict(os.environ, env)
        patcher.start()
        self.addCleanup(patcher.stop)

    def run_cli(self, *args: str) -> tuple[int, str, str]:
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            rc = install_slices.main(list(args))
        return rc, out.getvalue(), err.getvalue()

    def units(self) -> dict[str, list[str]]:
        if not self.state_file.is_file():
            return {}
        units: dict[str, list[str]] = json.loads(self.state_file.read_text(encoding="utf-8"))["units"]
        return units

    def listed(self, target: str, slice_name: str) -> list[str]:
        rc, out, _ = self.run_cli("list", "--target", target, "--slice", slice_name)
        self.assertEqual(rc, 0)
        return out.splitlines()

    def test_list_hides_helpers_and_maps_stems(self) -> None:
        codex_agents = self.listed("codex", "agents")
        self.assertIn("implementor", codex_agents)
        self.assertFalse(any(name.endswith((".toml", ".md")) for name in codex_agents))
        self.assertEqual(codex_agents, sorted(codex_agents))
        skills = self.listed("agents", "skills")
        self.assertIn("code-review", skills)
        self.assertEqual(skills, sorted(skills))
        self.assertFalse({"_shared", "shared", "ycc-shared"} & set(skills))
        self.assertEqual(self.listed("agents", "agents"), [])
        self.assertEqual(self.listed("codex", "skills"), [])
        self.assertFalse(self.home.joinpath(".codex").exists())

    def test_only_the_remaining_slices_are_accepted(self) -> None:
        for args in (
            ("install", "--target", "claude", "--slice", "skills"),
            ("install", "--target", "cursor", "--slice", "agents"),
            ("install", "--target", "agents", "--slice", "commands"),
            ("remove", "--target", "codex", "--slice", "hooks"),
            ("install", "--target", "agents", "--slice", "skills", "--skills-dir", str(self.home)),
        ):
            with self.subTest(args=args), self.assertRaises(SystemExit) as caught:
                self.run_cli(*args)
            self.assertEqual(caught.exception.code, 2)
        rc, _, err = self.run_cli("install", "--target", "codex", "--slice", "skills")
        self.assertEqual(rc, 1)
        self.assertIn("[err] target 'codex' has no 'skills' slice", err)
        self.assertEqual(sorted(p.name for p in self.home.iterdir()), [])

    def test_selective_install_keeps_owned_entries_and_state(self) -> None:
        skills = self.home / ".agents/skills"
        self.assertEqual(self.run_cli("install", "--target", "agents", "--slice", "skills")[0], 0)
        before = self.units()
        listing = sorted(p.name for p in skills.iterdir())
        rc, _, _ = self.run_cli("install", "--target", "agents", "--slice", "skills", "--entries", "code-review")
        self.assertEqual(rc, 0)
        self.assertEqual(self.units(), before)
        self.assertEqual(sorted(p.name for p in skills.iterdir()), listing)
        rc, out, _ = self.run_cli("install", "--target", "agents", "--slice", "skills")
        self.assertEqual(rc, 0)
        self.assertNotIn("removed", out)
        self.assertEqual(self.units(), before)

    def test_selective_install_ships_helpers_and_merges_state(self) -> None:
        rc, _, _ = self.run_cli("install", "--target", "agents", "--slice", "skills", "--entries", "code-review")
        self.assertEqual(rc, 0)
        skills = self.home / ".agents/skills"
        self.assertEqual(sorted(p.name for p in skills.iterdir()), ["code-review"])
        self.assertTrue((self.home / ".agents/ycc-shared").is_dir())
        rc, _, _ = self.run_cli("install", "--target", "agents", "--slice", "skills", "--entries", "quick-review")
        self.assertEqual(rc, 0)
        self.assertEqual(self.units()[str(skills)], ["code-review", "quick-review"])

    def test_codex_agents_stem_mapping(self) -> None:
        args = ("--target", "codex", "--slice", "agents", "--entries", "implementor,code-reviewer")
        self.assertEqual(self.run_cli("install", *args)[0], 0)
        agents = self.home / ".codex/agents"
        self.assertEqual(sorted(p.name for p in agents.iterdir()), ["code-reviewer.toml", "implementor.toml"])
        rc, _, _ = self.run_cli("remove", "--target", "codex", "--slice", "agents", "--entries", "implementor")
        self.assertEqual(rc, 0)
        self.assertEqual(self.units()[str(agents)], ["code-reviewer.toml"])
        self.assertEqual([p.name for p in agents.iterdir()], ["code-reviewer.toml"])

    def test_codex_agents_remove_dry_run_preserves_selected_entries_and_state(self) -> None:
        args = ("--target", "codex", "--slice", "agents")
        self.assertEqual(self.run_cli("install", *args, "--entries", "implementor,code-reviewer")[0], 0)
        agents = self.home / ".codex/agents"
        before = {path: path.read_bytes() for path in self.home.rglob("*") if path.is_file()}
        paths = set(self.home.rglob("*"))
        rc, out, err = self.run_cli("remove", *args, "--entries", "implementor", "--dry-run")
        self.assertEqual(rc, 0, err)
        self.assertIn(f"[dry-run] would remove {agents / 'implementor.toml'}", out)
        self.assertNotIn(f"would remove {agents / 'code-reviewer.toml'}", out)
        self.assertNotIn("would remove empty directory", out)
        self.assertEqual({path: path.read_bytes() for path in self.home.rglob("*") if path.is_file()}, before)
        self.assertEqual(set(self.home.rglob("*")), paths)
        rc, out, err = self.run_cli("remove", *args, "--dry-run")
        self.assertEqual(rc, 0, err)
        self.assertIn(f"would remove empty directory {agents}", out)
        self.assertEqual({path: path.read_bytes() for path in self.home.rglob("*") if path.is_file()}, before)

    def test_codex_agents_remove_dry_run_matches_untracked_base_and_retains_foreign(self) -> None:
        agents = self.home / ".codex/agents"
        agents.mkdir(parents=True)
        source = install_slices.REPO_ROOT / ".codex-plugin/agents/implementor.toml"
        shutil.copy2(source, agents / source.name)
        foreign = agents / "code-reviewer.toml"
        foreign.write_text("user agent\n", encoding="utf-8")
        before = {path: path.read_bytes() for path in agents.iterdir()}
        rc, out, err = self.run_cli("remove", "--target", "codex", "--slice", "agents", "--dry-run")
        self.assertEqual(rc, 0, err)
        self.assertIn(f"would remove {agents / source.name}", out)
        self.assertIn(f"kept {foreign}: not installed by ycc", out)
        self.assertNotIn(f"would remove {foreign}", out)
        self.assertEqual({path: path.read_bytes() for path in agents.iterdir()}, before)
        self.assertFalse(self.state_file.exists())

    def test_agents_remove_dry_run_lists_every_empty_directory_the_real_run_removes(self) -> None:
        args = ("--target", "agents", "--slice", "skills")
        self.assertEqual(self.run_cli("install", *args, "--entries", "code-review")[0], 0)
        root = self.home / ".agents"
        paths = set(self.home.rglob("*"))
        rc, out, err = self.run_cli("remove", *args, "--dry-run")
        self.assertEqual(rc, 0, err)
        previewed = {line.rsplit(" ", 1)[1] for line in out.splitlines() if "would remove empty directory" in line}
        self.assertEqual(previewed, {str(root / "skills"), str(root)})
        self.assertEqual(set(self.home.rglob("*")), paths)
        rc, out, err = self.run_cli("remove", *args)
        self.assertEqual(rc, 0, err)
        removed = {line.rsplit(" ", 1)[1] for line in out.splitlines() if "removed empty directory" in line}
        self.assertEqual(removed, previewed)
        self.assertFalse(root.exists())

    def test_agents_remove_dry_run_keeps_agents_root_with_foreign_entries(self) -> None:
        args = ("--target", "agents", "--slice", "skills")
        self.assertEqual(self.run_cli("install", *args, "--entries", "code-review")[0], 0)
        root = self.home / ".agents"
        (root / "plugins").mkdir()
        rc, out, err = self.run_cli("remove", *args, "--dry-run")
        self.assertEqual(rc, 0, err)
        self.assertIn(f"would remove empty directory {root / 'skills'}", out)
        self.assertNotIn(f"would remove empty directory {root}\n", out)
        rc, out, err = self.run_cli("remove", *args)
        self.assertEqual(rc, 0, err)
        self.assertEqual([p.name for p in root.iterdir()], ["plugins"])

    def test_remove_dry_run_preserves_context_with_missing_destination(self) -> None:
        unit = install_slices.SPECS[("codex", "agents")][0]
        key = str(self.home / unit.dest)
        ctx = install_slices.Context(self.home, False, [], None, {key: ["implementor.toml"]}, dry_run=True)
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(install_slices.remove_unit(unit, ctx), 0)
        self.assertEqual(ctx.state, {key: ["implementor.toml"]})
        self.assertFalse((self.home / unit.dest).exists())

    def test_install_dry_run_lists_writes_without_touching_home(self) -> None:
        for target, slice_name, entry in (
            ("codex", "agents", ".codex/agents/implementor.toml"),
            ("agents", "skills", ".agents/skills/git-workflow"),
        ):
            with self.subTest(target=target):
                code, out, err = self.run_cli("install", "--target", target, "--slice", slice_name, "--dry-run")
                self.assertEqual(code, 0, err)
                self.assertIn(f"[dry-run] would write {self.home / entry}", out)
                self.assertIn("would be up to date in", out)
        self.assertEqual(sorted(p.name for p in self.home.iterdir()), [])

    def test_install_dry_run_reports_replacements_and_stale_entries(self) -> None:
        self.assertEqual(self.run_cli("install", "--target", "codex", "--slice", "agents")[0], 0)
        unit = install_slices.SPECS[("codex", "agents")][0]
        dest = self.home / unit.dest
        (dest / "implementor.toml").write_text("edited\n", encoding="utf-8")
        (dest / "retired.toml").write_text("old\n", encoding="utf-8")
        state = json.loads(self.state_file.read_text(encoding="utf-8"))
        state["units"][str(dest)].append("retired.toml")
        self.state_file.write_text(json.dumps(state), encoding="utf-8")
        before = {path: path.read_bytes() for path in self.home.rglob("*") if path.is_file()}
        code, out, err = self.run_cli("install", "--target", "codex", "--slice", "agents", "--dry-run")
        self.assertEqual(code, 0, err)
        self.assertIn(f"[dry-run] would replace {dest / 'implementor.toml'}", out)
        self.assertIn(f"[dry-run] would remove {dest / 'retired.toml'} (no longer shipped)", out)
        self.assertNotIn("would write", out)
        self.assertEqual({path: path.read_bytes() for path in self.home.rglob("*") if path.is_file()}, before)

    def test_remove_helper_unit_with_last_owned_entry(self) -> None:
        base = ("--target", "agents", "--slice", "skills", "--entries")
        self.assertEqual(self.run_cli("install", *base, "code-review,quick-review")[0], 0)
        skills, shared = self.home / ".agents/skills", self.home / ".agents/ycc-shared"
        self.assertTrue(shared.is_dir())
        self.assertEqual(self.run_cli("remove", *base, "code-review")[0], 0)
        self.assertTrue(shared.is_dir())
        self.assertEqual(sorted(p.name for p in skills.iterdir()), ["quick-review"])
        self.assertEqual(self.units(), {str(skills): ["quick-review"], str(shared.parent): ["ycc-shared"]})
        self.assertEqual(self.run_cli("remove", *base, "quick-review")[0], 0)
        self.assertFalse(shared.exists())
        self.assertFalse(skills.exists())
        self.assertEqual(self.units(), {})

    def test_remove_keeps_helpers_beside_untracked_base_mirror(self) -> None:
        # 'base' mirrors the whole bundle; nothing recorded in state here.
        source = install_slices.REPO_ROOT / ".agents-plugin"
        shutil.copytree(source / "skills", self.home / ".agents/skills", symlinks=True)
        shutil.copytree(source / "ycc-shared", self.home / ".agents/ycc-shared", symlinks=True)
        args = ("remove", "--target", "agents", "--slice", "skills", "--entries", "go-patterns")
        self.assertEqual(self.run_cli(*args)[0], 0)
        self.assertFalse((self.home / ".agents/skills/go-patterns").exists())
        self.assertTrue((self.home / ".agents/ycc-shared").is_dir(), "helpers stay while skills remain")
        self.assertTrue((self.home / ".agents/skills/code-review").is_dir())

    def test_unknown_name_writes_nothing(self) -> None:
        args = ("--target", "agents", "--slice", "skills", "--entries", "code-review,nope")
        rc, out, err = self.run_cli("install", *args)
        self.assertEqual(rc, 1)
        self.assertIn("[err] unknown skills entry for agents: nope (valid: ", err)
        self.assertIn("code-review", err)
        self.assertEqual(out, "")
        self.assertFalse((self.home / ".agents").exists())
        self.assertFalse(self.state_file.exists())

    def test_dependency_warning_fires_and_clears(self) -> None:
        args = ("install", "--target", "agents", "--slice", "skills", "--entries", "code-review")
        rc, out, _ = self.run_cli(*args)
        self.assertEqual(rc, 0)
        self.assertIn(
            "[!!]  agents: skill 'review-fix' is referenced by code-review but not installed"
            " — add it: ycc sync --target agents --intent skills --skills review-fix",
            out,
        )
        self.assertNotIn("code-reviewer", out, "the agents target has no agents slice to warn about")
        rc, _, _ = self.run_cli("install", "--target", "agents", "--slice", "skills")
        self.assertEqual(rc, 0)
        rc, out, _ = self.run_cli(*args)
        self.assertEqual(rc, 0)
        self.assertNotIn("[!!]", out)

    def test_dry_run_dependency_warnings_match_the_real_run(self) -> None:
        base = ("install", "--target", "agents", "--slice", "skills", "--dry-run", "--entries")
        rc, out, _ = self.run_cli(*base, "code-review")
        self.assertEqual(rc, 0)
        self.assertIn("skill 'review-fix' is referenced by code-review but not installed", out)
        # Entries the same run would install count as installed, as in a real run.
        rc, out, _ = self.run_cli(*base, "code-review,review-fix")
        self.assertEqual(rc, 0)
        self.assertNotIn("'review-fix' is referenced", out)
        self.assertFalse(self.state_file.exists())

    def test_codex_agents_selection_prints_no_dependency_warning(self) -> None:
        args = ("install", "--target", "codex", "--slice", "agents", "--entries", "release-fix-applier")
        rc, out, _ = self.run_cli(*args)
        self.assertEqual(rc, 0)
        self.assertNotIn("[!!]", out)

    def closure(self, *skills: str) -> list[str]:
        rc, out, _ = self.run_cli("closure", "--target", "agents", "--skills", ",".join(skills))
        self.assertEqual(rc, 0)
        return [n for n in out.strip().split(",") if n]

    def test_closure_adds_missing_dependencies_only(self) -> None:
        added = self.closure("code-review")
        self.assertIn("review-fix", added)
        self.assertNotIn("code-review", added)
        self.assertEqual(added, sorted(added))
        self.assertFalse(self.state_file.exists(), "closure is read-only")

    def test_closure_takes_only_agents_skills(self) -> None:
        for args in (
            ("closure", "--target", "codex", "--skills", "code-review"),
            ("closure", "--target", "agents"),
            ("closure", "--target", "agents", "--skills", "code-review", "--agents", "implementor"),
        ):
            with self.subTest(args=args), self.assertRaises(SystemExit) as caught:
                self.run_cli(*args)
            self.assertEqual(caught.exception.code, 2)

    def test_closure_skips_foreign_entries_keeps_owned(self) -> None:
        releaser = self.home / ".agents/skills/releaser"
        releaser.mkdir(parents=True)
        added = self.closure("backport")
        self.assertNotIn("releaser", added)
        # Skipped, but still walked: bundle-release is reachable only through releaser.
        self.assertIn("bundle-release", added)
        self.state_file.parent.mkdir(parents=True)
        units = {"units": {str(releaser.parent): ["releaser"]}}
        self.state_file.write_text(json.dumps(units), encoding="utf-8")
        self.assertIn("releaser", self.closure("backport"))


if __name__ == "__main__":
    unittest.main()
