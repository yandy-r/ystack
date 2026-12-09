#!/usr/bin/env python3
"""Regressions for scripts/muse_install.py (owned copies, muse CLI calls, ownership)."""

from __future__ import annotations

import io
import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from typing import Any
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))

import muse_install as helper  # noqa: E402
from owned_tree import place_copy  # noqa: E402

# A fake `muse plugins ...` that logs each call and keeps an installed-id list.
FAKE_MUSE = """#!/usr/bin/env bash
set -euo pipefail
echo "$*" >> "$HOME/muse.log"
db="$HOME/muse-installed.txt"; touch "$db"
case "$1 $2" in
  "plugins list")
    python3 -c 'import json,sys; ids=[l.strip() for l in open(sys.argv[1]) if l.strip()];
print(json.dumps({"plugins":[{"plugin":{"id":i},"record":{"id":i}} for i in ids]}))' "$db" ;;
  "plugins install")
    if [ -f "$HOME/fail-install-once" ]; then
      rm -f "$HOME/fail-install-once"; echo '{"error":{"code":"boom"}}'; exit 1
    fi
    name=$(python3 -c 'import json,os,sys
for m in (".claude-plugin/plugin.json",".muse-plugin/plugin.json"):
    p=os.path.join(sys.argv[1],m)
    if os.path.isfile(p): print(json.load(open(p))["name"]); break' "$3")
    grep -qx "$name" "$db" || echo "$name" >> "$db"; echo '{}' ;;
  "plugins approve") echo '{"decision":"approve"}' ;;
  "plugins remove")
    if grep -qx "$3" "$db"; then grep -vx "$3" "$db" > "$db.tmp" || true; mv "$db.tmp" "$db"; echo '{}';
    else echo '{"error":{"code":"unknown-plugin"}}'; exit 1; fi ;;
esac
"""


class InstallHelperTests(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.source = self.home / "src"
        for name, manifest in (("ycc", ".claude-plugin"), ("ycc-mcp", ".muse-plugin"), ("ycc-rules", ".muse-plugin")):
            root = self.source / name
            (root / manifest).mkdir(parents=True)
            (root / "skills/demo").mkdir(parents=True)
            (root / manifest / "plugin.json").write_text(json.dumps({"name": name}) + "\n", encoding="utf-8")
            (root / "skills/demo/SKILL.md").write_text(
                f"---\nname: demo\ndescription: {name}\n---\n"
                'Run "${HOME}/.local/share/ycc/muse/ycc/ycc-shared/run.sh".\n',
                encoding="utf-8",
            )
        fake = self.home / "bin/muse"
        fake.parent.mkdir()
        fake.write_text(FAKE_MUSE, encoding="utf-8")
        fake.chmod(fake.stat().st_mode | stat.S_IXUSR)
        env = {"HOME": str(self.home), "YCC_MUSE_BIN": str(fake)}
        patcher = mock.patch.dict(os.environ, env, clear=False)
        patcher.start()
        self.addCleanup(patcher.stop)
        for var in (
            "YCC_MUSE_PACKAGE_DIR",
            "YCC_MUSE_APPROVE",
            "YCC_MUSE_CONFIG_DIR",
            "XDG_CONFIG_HOME",
            "YCC_MUSE_TRUST_PROJECT",
        ):
            os.environ.pop(var, None)
        self.copies = self.home / ".local/share/ycc/muse"

    def run_helper(self, *args: str) -> tuple[int, str]:
        out = io.StringIO()
        with redirect_stdout(out), redirect_stderr(out):
            code = helper.main([*args, "--source", str(self.source)])
        return code, out.getvalue()

    def log(self) -> list[str]:
        path = self.home / "muse.log"
        return path.read_text(encoding="utf-8").splitlines() if path.exists() else []

    def test_install_places_copies_installs_and_approves(self) -> None:
        code, out = self.run_helper("install")
        self.assertEqual(code, 0, out)
        for name in helper.PACKAGES:
            self.assertTrue((self.copies / name / "skills/demo/SKILL.md").is_file())
            self.assertIn(f"plugins install {self.copies / name} --scope user --json", self.log())
            self.assertIn(f"plugins approve {name} --json", self.log())
        state = json.loads(helper.state_path().read_text(encoding="utf-8"))
        self.assertEqual(set(state["packages"]), set(helper.PACKAGES))

    def test_second_install_is_up_to_date(self) -> None:
        self.run_helper("install")
        calls = len(self.log())
        code, out = self.run_helper("install")
        self.assertEqual(code, 0, out)
        self.assertEqual(out.count("is up to date"), len(helper.PACKAGES))
        self.assertEqual(self.log()[calls:], ["plugins list --json"])

    def test_project_scope_reinstalls_at_that_scope(self) -> None:
        self.run_helper("install", "--packages", "ycc")
        self.run_helper("install", "--packages", "ycc", "--scope", "project")
        self.assertIn(f"plugins install {self.copies / 'ycc'} --scope project --json", self.log())
        state = json.loads(helper.state_path().read_text(encoding="utf-8"))
        self.assertEqual(state["packages"]["ycc"]["scope"], "project")

    def test_rerun_with_approval_approves_unchanged_packages(self) -> None:
        self.run_helper("install", "--no-approve")
        code, out = self.run_helper("install")
        self.assertEqual(code, 0, out)
        for name in helper.PACKAGES:
            self.assertIn(f"plugins approve {name} --json", self.log())
        state = json.loads(helper.state_path().read_text(encoding="utf-8"))
        self.assertTrue(all(record["approved"] for record in state["packages"].values()))

    def test_failed_upgrade_retries_without_force(self) -> None:
        self.run_helper("install", "--packages", "ycc")
        skill = self.source / "ycc/skills/demo/SKILL.md"
        skill.write_text(skill.read_text(encoding="utf-8") + "changed\n", encoding="utf-8")
        (self.home / "fail-install-once").write_text("", encoding="utf-8")
        code, out = self.run_helper("install", "--packages", "ycc")
        self.assertEqual(code, 1, out)
        calls = len(self.log())
        code, out = self.run_helper("install", "--packages", "ycc")
        self.assertEqual(code, 0, out)
        self.assertIn(f"plugins install {self.copies / 'ycc'} --scope user --json", self.log()[calls:])
        self.assertNotIn("edited since ycc placed it", out)
        self.assertIn("changed", (self.copies / "ycc/skills/demo/SKILL.md").read_text(encoding="utf-8"))

    def test_no_approve_skips_review_decision(self) -> None:
        self.run_helper("install", "--no-approve")
        self.assertFalse(any("approve" in line for line in self.log()))

    def test_edited_copy_is_kept_without_force(self) -> None:
        self.run_helper("install")
        target = self.copies / "ycc/skills/demo/SKILL.md"
        target.write_text("edited\n", encoding="utf-8")
        code, out = self.run_helper("install", "--packages", "ycc")
        self.assertEqual(code, 1)
        self.assertIn("edited since ycc placed it", out)
        code, out = self.run_helper("remove", "--packages", "ycc")
        self.assertIn("kept ycc", out)
        self.assertTrue(target.exists())
        code, _ = self.run_helper("install", "--packages", "ycc", "--force")
        self.assertEqual(code, 0)
        self.assertNotEqual(target.read_text(encoding="utf-8"), "edited\n")

    def test_foreign_folder_is_refused_and_identical_adopted(self) -> None:
        (self.copies / "ycc").mkdir(parents=True)
        (self.copies / "ycc/mine.txt").write_text("user\n", encoding="utf-8")
        code, out = self.run_helper("install", "--packages", "ycc")
        self.assertEqual(code, 1)
        self.assertIn("not placed by ycc", out)
        place_copy(self.source / "ycc-mcp", self.copies / "ycc-mcp")
        code, out = self.run_helper("install", "--packages", "ycc-mcp")
        self.assertEqual(code, 0, out)

    def test_remove_uninstalls_and_deletes_owned_copies(self) -> None:
        self.run_helper("install")
        code, out = self.run_helper("remove")
        self.assertEqual(code, 0, out)
        for name in helper.PACKAGES:
            self.assertFalse((self.copies / name).exists())
            self.assertIn(f"plugins remove {name} --json", self.log())
        code, out = self.run_helper("remove")
        self.assertIn("nothing to remove", out)

    def test_project_remove_keeps_a_user_install(self) -> None:
        self.run_helper("install")
        calls = len(self.log())
        code, out = self.run_helper("remove", "--scope", "project")
        self.assertEqual(code, 0, out)
        self.assertEqual(out.count("installed at user scope, not project; kept"), len(helper.PACKAGES))
        self.assertFalse(any("plugins remove" in line for line in self.log()[calls:]))
        for name in helper.PACKAGES:
            self.assertTrue((self.copies / name).is_dir())
        state = json.loads(helper.state_path().read_text(encoding="utf-8"))
        self.assertEqual(set(state["packages"]), set(helper.PACKAGES))

    def test_remove_matches_the_recorded_scope(self) -> None:
        # Muse keeps one install per id: a project install replaces the user one,
        # so only a project remove takes it back.
        self.run_helper("install", "--packages", "ycc")
        self.run_helper("install", "--packages", "ycc", "--scope", "project")
        code, out = self.run_helper("remove", "--packages", "ycc")
        self.assertEqual(code, 0, out)
        self.assertIn("installed at project scope, not user; kept (remove it with --project)", out)
        self.assertTrue((self.copies / "ycc").is_dir())
        code, out = self.run_helper("remove", "--packages", "ycc", "--scope", "project")
        self.assertEqual(code, 0, out)
        self.assertIn("plugins remove ycc --json", self.log())
        self.assertFalse((self.copies / "ycc").exists())

    def test_failed_project_install_keeps_the_user_scope(self) -> None:
        # The user install stays registered when a project install fails, so
        # remove must still treat it as user scope.
        self.run_helper("install", "--packages", "ycc")
        (self.home / "fail-install-once").write_text("", encoding="utf-8")
        code, out = self.run_helper("install", "--packages", "ycc", "--scope", "project")
        self.assertEqual(code, 1, out)
        state = json.loads(helper.state_path().read_text(encoding="utf-8"))
        self.assertEqual(state["packages"]["ycc"]["scope"], "user")
        code, out = self.run_helper("remove", "--packages", "ycc", "--scope", "project")
        self.assertEqual(code, 0, out)
        self.assertIn("installed at user scope, not project; kept", out)
        self.assertTrue((self.copies / "ycc").is_dir())
        # A second failure still keeps the active user scope.
        (self.home / "fail-install-once").write_text("", encoding="utf-8")
        code, out = self.run_helper("install", "--packages", "ycc", "--scope", "project")
        self.assertEqual(code, 1, out)
        state = json.loads(helper.state_path().read_text(encoding="utf-8"))
        self.assertEqual(state["packages"]["ycc"]["scope"], "user")
        code, out = self.run_helper("install", "--packages", "ycc", "--scope", "project")
        self.assertEqual(code, 0, out)
        state = json.loads(helper.state_path().read_text(encoding="utf-8"))
        self.assertEqual(state["packages"]["ycc"]["scope"], "project")

    def test_failed_install_drops_a_scope_muse_no_longer_lists(self) -> None:
        self.run_helper("install", "--packages", "ycc")
        (self.home / "muse-installed.txt").write_text("", encoding="utf-8")  # removed outside ycc
        (self.home / "fail-install-once").write_text("", encoding="utf-8")
        code, out = self.run_helper("install", "--packages", "ycc", "--scope", "project")
        self.assertEqual(code, 1, out)
        state = json.loads(helper.state_path().read_text(encoding="utf-8"))
        self.assertEqual(state["packages"]["ycc"]["scope"], "project")
        self.assertFalse(state["packages"]["ycc"]["registered"])

    def test_relocated_copies_rewrite_helper_paths(self) -> None:
        moved = self.home / "elsewhere"
        os.environ["YCC_MUSE_PACKAGE_DIR"] = str(moved)
        self.run_helper("install", "--packages", "ycc")
        text = (moved / "ycc/skills/demo/SKILL.md").read_text(encoding="utf-8")
        self.assertIn(f"{moved.resolve()}/ycc/ycc-shared/run.sh", text)
        self.assertNotIn(".local/share/ycc/muse", text)

    def trust_file(self) -> Path:
        return self.home / ".config/muse/trust.json"

    def test_project_install_without_consent_only_reports(self) -> None:
        project = self.home / "proj"
        project.mkdir()
        code, out = self.run_helper(
            "install", "--packages", "ycc", "--scope", "project", "--project-root", str(project)
        )
        self.assertEqual(code, 0, out)
        self.assertIn("is not trusted in Muse", out)
        self.assertIn("YCC_MUSE_TRUST_PROJECT=1", out)
        self.assertFalse(self.trust_file().exists())

    def test_failed_install_grants_no_trust(self) -> None:
        os.environ["YCC_MUSE_TRUST_PROJECT"] = "1"
        (self.home / "fail-install-once").touch()
        code, out = self.run_helper(
            "install", "--packages", "ycc", "--scope", "project", "--project-root", str(self.home)
        )
        self.assertEqual(code, 1, out)
        self.assertFalse(self.trust_file().exists())

    def test_project_install_trusts_the_project_root(self) -> None:
        os.environ["YCC_MUSE_TRUST_PROJECT"] = "1"
        project = self.home / "proj"
        project.mkdir()
        self.trust_file().parent.mkdir(parents=True)
        other = {"decision": "trusted"}
        self.trust_file().write_text(json.dumps({"schema_version": 1, "projects": {"/elsewhere": other}}))
        code, out = self.run_helper(
            "install", "--packages", "ycc", "--scope", "project", "--project-root", str(project)
        )
        self.assertEqual(code, 0, out)
        self.assertIn(f"trusted workspace {project.resolve()}", out)
        data = json.loads(self.trust_file().read_text(encoding="utf-8"))
        self.assertEqual(data["projects"][str(project.resolve())], {"decision": "trusted"})
        self.assertEqual(data["projects"]["/elsewhere"], other)
        self.assertIn(f"plugins install {self.copies / 'ycc'} --scope project --json", self.log())
        # A second run sees the decision and leaves the file alone.
        before = self.trust_file().read_text(encoding="utf-8")
        code, out = self.run_helper(
            "install", "--packages", "ycc", "--scope", "project", "--project-root", str(project)
        )
        self.assertEqual(code, 0, out)
        self.assertIn("is already trusted", out)
        self.assertEqual(self.trust_file().read_text(encoding="utf-8"), before)

    def test_project_install_keeps_an_existing_decision(self) -> None:
        os.environ["YCC_MUSE_TRUST_PROJECT"] = "1"
        project = self.home / "proj"
        project.mkdir()
        self.trust_file().parent.mkdir(parents=True)
        body = json.dumps({"schema_version": 1, "projects": {str(project.resolve()): {"decision": "untrusted"}}})
        self.trust_file().write_text(body)
        code, out = self.run_helper(
            "install", "--packages", "ycc", "--scope", "project", "--project-root", str(project)
        )
        self.assertEqual(code, 0, out)
        self.assertIn("is already untrusted", out)
        self.assertEqual(self.trust_file().read_text(encoding="utf-8"), body)

    def test_malformed_trust_file_is_left_unchanged(self) -> None:
        os.environ["YCC_MUSE_TRUST_PROJECT"] = "1"
        self.trust_file().parent.mkdir(parents=True)
        self.trust_file().write_text("{not json")
        code, out = self.run_helper(
            "install", "--packages", "ycc", "--scope", "project", "--project-root", str(self.home)
        )
        self.assertEqual(code, 1, out)
        self.assertIn("left unchanged", out)
        self.assertEqual(self.trust_file().read_text(encoding="utf-8"), "{not json")

    def test_user_install_and_dry_run_leave_trust_alone(self) -> None:
        os.environ["YCC_MUSE_TRUST_PROJECT"] = "1"
        self.run_helper("install", "--packages", "ycc")
        code, out = self.run_helper(
            "install", "--packages", "ycc", "--scope", "project", "--project-root", str(self.home), "--dry-run"
        )
        self.assertEqual(code, 0, out)
        self.assertIn("[dry-run] would trust workspace", out)
        self.assertFalse(self.trust_file().exists())

    def test_concurrent_trust_grants_keep_both_projects(self) -> None:
        roots = [self.home / f"proj{i}" for i in range(8)]
        for root in roots:
            root.mkdir()
        with redirect_stdout(io.StringIO()), ThreadPoolExecutor(max_workers=len(roots)) as pool:
            list(pool.map(lambda root: helper.trust_project(root, False, True), roots))
        data = json.loads(self.trust_file().read_text(encoding="utf-8"))
        self.assertEqual(set(data["projects"]), {str(root.resolve()) for root in roots})

    def test_remove_leaves_trust_alone(self) -> None:
        os.environ["YCC_MUSE_TRUST_PROJECT"] = "1"
        self.run_helper("install", "--packages", "ycc", "--scope", "project", "--project-root", str(self.home))
        before = self.trust_file().read_text(encoding="utf-8")
        code, out = self.run_helper(
            "remove", "--packages", "ycc", "--scope", "project", "--project-root", str(self.home)
        )
        self.assertEqual(code, 0, out)
        self.assertEqual(self.trust_file().read_text(encoding="utf-8"), before)

    def test_dry_run_changes_nothing(self) -> None:
        code, out = self.run_helper("install", "--dry-run")
        self.assertEqual(code, 0, out)
        self.assertIn("[dry-run] would run:", out)
        self.assertFalse(self.copies.exists())
        self.assertFalse(helper.state_path().exists())
        self.assertEqual(self.log(), [])

    def test_missing_muse_fails_closed(self) -> None:
        os.environ["YCC_MUSE_BIN"] = ""
        with mock.patch("shutil.which", return_value=None):
            code, out = self.run_helper("install")
        self.assertEqual(code, 1)
        self.assertIn("not on PATH", out)

    def test_unknown_package_is_a_usage_error(self) -> None:
        with self.assertRaises(SystemExit):
            helper.parse_packages("ycc,ycc-hooks")

    def test_plugin_id_reads_nested_rows(self) -> None:
        self.assertEqual(helper.plugin_id({"plugin": {"id": "a"}}), "a")
        self.assertEqual(helper.plugin_id({"record": {"id": "b"}, "plugin": {"id": "a"}}), "b")
        self.assertEqual(helper.plugin_id({}), "")


REPO_ROOT = Path(__file__).resolve().parent.parent


def real_muse() -> tuple[str | None, str]:
    """Return (path, "") for a real Muse CLI, or (None, skip reason) otherwise."""
    muse = os.environ.get("YCC_MUSE_BIN") or shutil.which("muse")
    if not muse:
        return None, "muse not on PATH (live --project check needs the real Muse CLI)"
    found = shutil.which(muse)
    if not found:
        return None, f"{muse} is not an executable (live --project check needs the real Muse CLI)"
    # Absolute, so the later runs from the project directory still find it.
    muse = os.path.abspath(found)
    try:
        result = subprocess.run(
            [muse, "--version"],
            capture_output=True,
            text=True,
            env={**os.environ, "MUSE_NO_AUTO_UPDATE": "1"},
            timeout=60,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired) as exc:
        return None, f"{muse} --version failed ({exc}); not a usable Muse CLI"
    if result.returncode != 0 or not result.stdout.startswith("Muse Code"):
        return None, f"{muse} is not the real Muse CLI (a test stub?); --version did not report 'Muse Code'"
    return muse, ""


class LiveProjectInstallTests(unittest.TestCase):
    """YAN-3373: `install --target muse --project` against the real Muse CLI.

    Decided Dec 9 2026 (Yandy): the plugin records stay `user-local`, the same as
    a user-scope install. Runs only when a real `muse` is available, with isolated
    HOME/XDG dirs so the real Muse profile is never touched.
    """

    def setUp(self) -> None:
        muse, reason = real_muse()
        if muse is None:
            self.skipTest(reason)
        self.muse = muse
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        self.home = root / "home"
        self.project = root / "project"
        self.home.mkdir()
        self.project.mkdir()
        # Drop GIT_* (set when this runs from a git hook) so `git init` targets the project.
        git_env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        subprocess.run(["git", "init", "-q", str(self.project)], check=True, env=git_env)
        self.env = {
            "PATH": os.environ.get("PATH", ""),
            "LANG": os.environ.get("LANG", "C.UTF-8"),
            "HOME": str(self.home),
            "XDG_CONFIG_HOME": str(self.home / ".config"),
            "XDG_DATA_HOME": str(self.home / ".local/share"),
            "XDG_STATE_HOME": str(self.home / ".local/state"),
            "XDG_CACHE_HOME": str(self.home / ".cache"),
            "MUSE_NO_AUTO_UPDATE": "1",
            "YCC_MUSE_BIN": self.muse,
        }

    def records(self) -> dict[str, dict[str, Any]]:
        result = subprocess.run(
            [self.muse, "plugins", "list", "--json"],
            capture_output=True,
            text=True,
            cwd=self.project,
            env=self.env,
            timeout=120,
            check=True,
        )
        payload = json.loads(result.stdout)
        rows: dict[str, dict[str, Any]] = {}
        for row in payload["plugins"]:
            record = row.get("record") or {}
            rows[str(record.get("id", ""))] = record
        return rows

    def test_project_install_records_stay_user_local(self) -> None:
        result = subprocess.run(
            [str(REPO_ROOT / "install.sh"), "install", "--target", "muse", "--project"],
            capture_output=True,
            text=True,
            cwd=self.project,
            env=self.env,
            timeout=600,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        records = self.records()
        for name in ("ycc", "ycc-rules"):
            with self.subTest(package=name):
                self.assertIn(name, records)
                self.assertEqual(records[name].get("trust"), "user-local")
                source = Path(str(records[name].get("source", {}).get("path", "")))
                self.assertFalse(source.is_relative_to(self.project), source)
        # No copy is placed inside the project, and trust is not granted without consent.
        self.assertEqual(sorted(p.name for p in self.project.iterdir()), [".git"])
        self.assertFalse((self.home / ".config/muse/trust.json").exists())


if __name__ == "__main__":
    unittest.main()
