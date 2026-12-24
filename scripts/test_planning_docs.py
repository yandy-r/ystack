#!/usr/bin/env python3
"""Regression tests for the clean skill's planning_docs.py (scan and prune)."""

from __future__ import annotations

import sys

sys.dont_write_bytecode = True  # never leave __pycache__ inside the skill source tree

import argparse  # noqa: E402
import importlib.util  # noqa: E402
import json  # noqa: E402
import os  # noqa: E402
import subprocess  # noqa: E402
import tempfile  # noqa: E402
import time  # noqa: E402
import unittest  # noqa: E402
from pathlib import Path  # noqa: E402
from types import ModuleType  # noqa: E402
from typing import Any  # noqa: E402
from unittest import mock  # noqa: E402

SCRIPT = Path(__file__).resolve().parent.parent / "ycc/skills/clean/scripts/planning_docs.py"
OLD = 200  # days: past both the stale and the grace thresholds
# Drop hook-exported GIT_* variables so fixtures never touch the outer repo.
ENV = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
ENV.update(GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull)


class PlanningDocsTest(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)
        self.repo = self.base / "repo"
        self.repo.mkdir()
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.email", "test@example.invalid")
        self.git("config", "user.name", "Test")
        self.git("remote", "add", "origin", "https://example.invalid/acme/app.git")

    def git(self, *args: str, days: int = 0) -> str:
        stamp = f"{int(time.time()) - days * 86400} +0000"
        env = {**ENV, "GIT_AUTHOR_DATE": stamp, "GIT_COMMITTER_DATE": stamp}
        cmd = ["git", "-C", str(self.repo), *args]
        return subprocess.run(cmd, env=env, check=True, capture_output=True, text=True).stdout

    def commit(self, files: dict[str, str], days: int = OLD, message: str = "docs: add") -> None:
        for name, text in files.items():
            path = self.repo / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text, encoding="utf-8")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", message, days=days)

    def run_tool(self, *args: str, ok: bool = True) -> str:
        cmd = [sys.executable, "-B", str(SCRIPT), *args, "--repo", str(self.repo)]
        proc = subprocess.run(cmd, env=ENV, capture_output=True, text=True, check=False)
        self.assertEqual(proc.returncode, 0 if ok else 1, proc.stderr)
        return proc.stdout if ok else proc.stderr

    def scan(self, *args: str) -> dict[str, Any]:
        result: dict[str, Any] = json.loads(self.run_tool("scan", "--format", "json", *args))
        return result

    def verdicts(self, *args: str) -> dict[str, str]:
        return {d["path"]: d["verdict"] for d in self.scan(*args)["docs"]}

    def prune(self, imported: list[str], *args: str, ok: bool = True, report: dict[str, Any] | None = None) -> str:
        report = report or self.scan()
        shas = {d["path"]: d["sha"] for d in report["docs"]}
        (self.base / "report.json").write_text(json.dumps(report), encoding="utf-8")
        records = {p: {"document": f"doc-{i}", "sha": shas[p]} for i, p in enumerate(imported)}
        (self.base / "imports.json").write_text(json.dumps(records), encoding="utf-8")
        files = ("--report", str(self.base / "report.json"), "--imports", str(self.base / "imports.json"))
        return self.run_tool("prune", *files, *args, ok=ok)

    def load_tool(self) -> ModuleType:
        spec = importlib.util.spec_from_file_location("planning_docs", SCRIPT)
        assert spec is not None and spec.loader is not None
        tool = importlib.util.module_from_spec(spec)
        sys.modules["planning_docs"] = tool
        spec.loader.exec_module(tool)
        return tool

    # --- scan ---

    def test_status_markers_and_age(self) -> None:
        self.commit(
            {
                "docs/plans/a.md": "# A\n\n- **Status:** Shipped\n",
                "docs/plans/b.md": "---\nstatus: superseded\n---\n# B\n",
                "docs/plans/c.md": "# C\n\nStatus: living\n",
                "docs/plans/d.md": "# D\n",
                "docs/plans/e.md": "# E\n\n- [x] one\n- [x] two\n",
                "docs/plans/completed/f.md": "# F\n",
                "docs/plans/README.md": "# Plans\n",
                "docs/internal/adr/0001-x.md": "# ADR\n",
                "docs/internal/note.md": "# Note\n",
                "docs/internal/plans/g/plan.md": "# G\n",
                "docs/research/h/chart.png": "png",
            }
        )
        self.commit({"docs/plans/fresh.md": "# Fresh\n"}, days=1)
        self.commit({"docs/plans/fresh-done.md": "Status: done\n"}, days=1)
        self.assertEqual(
            self.verdicts(),
            {
                "docs/plans/a.md": "completed",
                "docs/plans/b.md": "stale",
                "docs/plans/c.md": "keep",
                "docs/plans/d.md": "stale",
                "docs/plans/e.md": "completed",
                "docs/plans/completed/f.md": "completed",
                "docs/plans/README.md": "keep",
                "docs/internal/adr/0001-x.md": "keep",
                "docs/internal/note.md": "review",
                "docs/internal/plans/g/plan.md": "stale",
                "docs/research/h/chart.png": "review",
                "docs/plans/fresh.md": "keep",
                "docs/plans/fresh-done.md": "keep",
            },
        )

    def test_markers_inside_code_fences_are_ignored(self) -> None:
        self.commit({"docs/plans/a.md": "# A\n\n```md\nStatus: done\n- [x] one\n```\n"}, days=30)
        self.assertEqual(self.verdicts(), {"docs/plans/a.md": "keep"})

    def test_open_status_outranks_inferred_completion(self) -> None:
        self.commit({"docs/plans/a.md": "Status: in progress\n\n- [x] one\n"}, days=30)
        self.assertEqual(self.verdicts(), {"docs/plans/a.md": "keep"})

    def test_shipped_issue_marks_plan_completed(self) -> None:
        self.commit({f"docs/plans/abc-{n}-x/plan.md": f"# {n}\n" for n in (1, 11, 2, 3)}, days=40)
        self.commit({"src/a.py": "1\n"}, days=30, message="feat: build it (ABC-1)")
        self.commit({"docs/plans/other.md": "x\n"}, days=30, message="docs(internal): write up ABC-2")
        self.commit({"src/b.py": "1\n"}, days=30, message="feat: try it (ABC-3)")
        self.commit({"src/b.py": "0\n"}, days=29, message='Revert "feat: try it (ABC-3)"')
        verdicts = self.verdicts()
        self.assertEqual(verdicts["docs/plans/abc-1-x/plan.md"], "completed")
        for number in (11, 2, 3):
            self.assertEqual(verdicts[f"docs/plans/abc-{number}-x/plan.md"], "keep", number)

    def test_commit_older_than_the_doc_is_not_proof(self) -> None:
        self.commit({"src/a.py": "1\n"}, days=60, message="feat: groundwork (ABC-1)")
        self.commit({"docs/plans/abc-1-x/plan.md": "# Phase 2\n"}, days=30)
        self.assertEqual(self.verdicts(), {"docs/plans/abc-1-x/plan.md": "keep"})

    def test_references_keep_docs(self) -> None:
        names = ("code", "rootrel", "url", "dirref", "bare-name-ref", "space name", "free")
        files = {f"docs/plans/{n}/plan.md": "x\n" for n in names if " " not in n and n != "bare-name-ref"}
        files["docs/plans/2025-01-01-bare-ref.md"] = "x\n"
        files["docs/plans/space name.md"] = "x\n"
        self.commit(
            {
                **files,
                "src/a.py": "# see docs/plans/code/plan.md.\n",
                "docs/guide.md": "[p](plans/rootrel/plan.md) and [q](plans/space%20name.md)\n",
                "README.md": "https://example.invalid/acme/app/blob/main/docs/plans/url/plan.md#top\n",
                "notes.txt": "docs/plans/dirref/ and 2025-01-01-bare-ref.md; new plans go in docs/plans/\n",
            }
        )
        verdicts = self.verdicts()
        self.assertEqual([p for p, v in verdicts.items() if v == "stale"], ["docs/plans/free/plan.md"])

    def test_generic_mentions_do_not_keep_docs(self) -> None:
        self.commit(
            {
                "docs/plans/completed/x/plan.md": "x\n",
                "docs/research/x/objective.md": "x\n",
                "src/a.sh": "cat objective.md\n",
                "README.md": "Finished plans move to docs/plans/completed/. Write objective.md first.\n",
            }
        )
        self.assertNotIn("keep", self.verdicts().values())

    def test_kept_doc_holds_the_docs_it_links_to(self) -> None:
        self.commit(
            {
                "docs/plans/a/plan.md": "[spec](spec.md)\n",
                "docs/plans/a/spec.md": "[notes](notes.md)\n",
                "docs/plans/a/notes.md": "x\n",
                "docs/plans/b/plan.md": "[spec](spec.md)\n",
                "docs/plans/b/spec.md": "x\n",
                "README.md": "docs/plans/a/plan.md\n",
            }
        )
        kept = {p for p, v in self.verdicts().items() if v == "keep"}
        self.assertEqual(kept, {f"docs/plans/a/{n}.md" for n in ("plan", "spec", "notes")})

    def test_uncommitted_edits_are_kept(self) -> None:
        self.commit({"docs/plans/a.md": "x\n"})
        (self.repo / "docs/plans/a.md").write_text("edited\n", encoding="utf-8")
        self.assertEqual(self.verdicts(), {"docs/plans/a.md": "keep"})

    def test_keep_and_include_options(self) -> None:
        self.commit({"docs/plans/a.md": "x\n", "docs/internal/note.md": "x\n"})
        self.assertEqual(
            self.verdicts("--keep", "docs/plans/*", "--include", "docs/internal"),
            {"docs/plans/a.md": "keep", "docs/internal/note.md": "stale"},
        )

    def test_projects_archive_only_whole_completed_features(self) -> None:
        self.commit(
            {
                "docs/prps/plans/completed/done.plan.md": "x\n",
                "docs/prps/plans/completed/split.plan.md": "x\n",
                "docs/prps/specs/split.spec.md": "Status: living\n",
                "docs/research/old/a/b.md": "x\n",
            }
        )
        report = self.scan()
        self.assertEqual(
            [(p["name"], p["archive"]) for p in report["projects"]], [("done", True), ("old", False), ("split", False)]
        )
        kinds = {d["path"]: d["kind"] for d in report["docs"]}
        self.assertEqual(kinds["docs/prps/plans/completed/done.plan.md"], "prp-plan")
        self.assertEqual(kinds["docs/research/old/a/b.md"], "research-a-b")

    def test_scan_changes_nothing(self) -> None:
        self.commit({"docs/plans/a.md": "x\n"})
        head = self.git("rev-parse", "HEAD")
        saved = self.base / "saved.json"
        self.assertIn("Nothing was changed", self.run_tool("scan", "--save", str(saved)))
        self.assertEqual(json.loads(saved.read_text(encoding="utf-8")), self.scan())
        self.assertEqual(self.git("rev-parse", "HEAD"), head)
        self.assertEqual(self.git("status", "--porcelain"), "")

    def test_partly_done_issue_needs_a_human(self) -> None:
        self.commit({"docs/plans/abc-1-x/plan.md": "- [x] a\n1. [ ] b\n"}, days=40)
        self.commit({"docs/plans/abc-2-x/plan.md": "# x\n"}, days=40)
        self.commit({"src/a.py": "1\n"}, days=30, message="feat: build it (ABC-1)")
        self.commit({"src/b.py": "1\n"}, days=30, message="chore: prepare (ABC-2)")
        self.commit({"src/c.py": "1\n"}, days=30, message="feat: phase 1 of ABC-2")
        self.assertEqual(
            self.verdicts(), {"docs/plans/abc-1-x/plan.md": "review", "docs/plans/abc-2-x/plan.md": "keep"}
        )

    def test_open_items_in_any_list_style_block_completion(self) -> None:
        styles = ("1. [ ] b", "- [~] b", "* [-] b", "> - [ ] b", "- [ ]")
        self.commit({f"docs/plans/p{i}.md": f"- [x] a\n{style}\n" for i, style in enumerate(styles)}, days=30)
        self.assertEqual(set(self.verdicts().values()), {"keep"})

    def test_status_heading_and_nested_fence(self) -> None:
        self.commit(
            {
                "docs/plans/a.md": "# A\n\n## Status\n\nAccepted\n",
                "docs/plans/c.md": "## Status\n\n- Implemented: parser. Pending: writer\n",
                "docs/plans/e.md": "## Status\n\n### Completed\n\nx\n",
                "docs/plans/f.md": "## Status\n\n**Done:**\n",
                "docs/plans/d.md": "## Status\n\n**Done.**\n",
                "docs/plans/b.md": "# B\n\n```md\n```python\nStatus: living\n```\n",
            }
        )
        self.assertEqual(
            self.verdicts(),
            {
                "docs/plans/a.md": "keep",
                "docs/plans/b.md": "stale",
                "docs/plans/c.md": "stale",
                "docs/plans/e.md": "stale",
                "docs/plans/f.md": "stale",
                "docs/plans/d.md": "completed",
            },
        )

    def test_references_in_unusual_forms(self) -> None:
        self.commit(
            {
                **{f"docs/plans/{n}/plan.md": "x\n" for n in ("italic", "at")},
                "docs/research/deep/sub/a.md": "x\n",
                "docs/plans/linked/plan.md": "x\n",
                "docs/plans/auth-design.md": "x\n",
                "docs/plans/_overview.md": "x\n",
                "docs/plans/README.md": "[x](linked) [o](_overview.md)\n",
                "NOTES.md": "_docs/plans/italic/plan.md_ @docs/plans/at/plan.md docs/research/deep/sub/\n",
                "docs/plans/architecture.md": "x\n",
                "docs/plans/roadmap.md": "x\n",
                "README.md": "See roadmap.md.\n",
                "src/a.py": "# see auth-design.md and architecture.md\n",
            }
        )
        self.assertEqual(set(self.verdicts().values()), {"keep"})

    def test_nested_root_sees_package_relative_paths(self) -> None:
        self.commit({"packages/x/docs/plans/a.md": "x\n", "packages/x/src/a.py": "# see docs/plans/a.md\n"})
        self.assertEqual(self.verdicts("--root", "packages/x/docs/plans"), {"packages/x/docs/plans/a.md": "keep"})

    def test_inline_mixed_status_is_not_done(self) -> None:
        texts = ("Implemented: parser. Pending: writer", "Done except docs", "Shipped in #12", "Living (not a plan)")
        self.commit({f"docs/plans/p{i}.md": f"Status: {t}\n" for i, t in enumerate(texts)}, days=30)
        self.assertEqual(list(self.verdicts().values()), ["keep", "keep", "completed", "keep"])
        self.assertEqual(self.verdicts("--stale-days", "1")["docs/plans/p3.md"], "keep")

    def test_decorated_and_percentage_statuses(self) -> None:
        cases = {
            "50% complete": "keep",
            "3/5 done": "keep",
            "✅ Implemented: parser; writer outstanding": "keep",
            "100% complete": "completed",
            "✅ Shipped": "completed",
        }
        files = {}
        for number, text in enumerate(cases):
            files[f"docs/plans/a{number}.md"] = f"**Status:** {text}\n"
            files[f"docs/plans/b{number}.md"] = f"## Status\n\n{text}\n"
        self.commit(files, days=30)
        self.assertEqual(list(self.verdicts().values()), [*cases.values(), *cases.values()])

    def test_lowercase_revert_cancels_shipping(self) -> None:
        self.commit({"docs/plans/YAN-7.md": "x\n"}, days=40)
        self.commit({"src/a.py": "1\n"}, days=30, message="feat: build YAN-7")
        self.commit({"src/a.py": "0\n"}, days=29, message="revert: undo yan-7")
        self.assertEqual(self.verdicts(), {"docs/plans/YAN-7.md": "keep"})

    def test_capitalized_docs_commit_does_not_ship(self) -> None:
        self.commit({"docs/plans/YAN-7.md": "x\n", "docs/plans/YAN-8.md": "x\n"}, days=40)
        self.commit({"README.md": "1\n"}, days=30, message="Docs: update yan-7")
        self.commit({"src/a.py": "1\n"}, days=30, message="feat: build yan-8")
        self.assertEqual(self.verdicts(), {"docs/plans/YAN-7.md": "keep", "docs/plans/YAN-8.md": "completed"})

    def test_document_titles_are_unique(self) -> None:
        self.commit({p: "x\n" for p in ("docs/plans/x/plan-2.md", "docs/plans/x/plan.md", "docs/prps/plans/x/plan.md")})
        self.assertEqual([d["kind"] for d in self.scan()["docs"]], ["plan-2", "plan", "plan-3"])

    def test_uncommitted_references_count_on_both_sides(self) -> None:
        self.commit({**{f"docs/plans/{n}.md": "x\n" for n in "abc"}, "README.md": "docs/plans/a.md\n"})
        (self.repo / "README.md").write_text("docs/plans/b.md\n", encoding="utf-8")
        (self.repo / "new.py").write_text("# docs/plans/c.md\n", encoding="utf-8")
        self.assertEqual(set(self.verdicts().values()), {"keep"})

    def test_abandoned_plan_blocks_archiving(self) -> None:
        self.commit({"docs/plans/a/plan.md": "Status: abandoned\n", "docs/plans/a/notes.md": "Status: done\n"})
        self.assertEqual([p["archive"] for p in self.scan()["projects"]], [False])

    def test_unverifiable_checkouts_are_refused(self) -> None:
        self.commit({"docs/plans/a.md": "x\n", "src/a.py": "# docs/plans/a.md\n"})
        self.git("update-index", "--skip-worktree", "src/a.py")
        self.assertIn("sparse checkout", self.run_tool("scan", ok=False))
        self.git("update-index", "--no-skip-worktree", "src/a.py")
        self.repo = self.repo / "docs"
        self.assertIn("not a repository root", self.run_tool("scan", ok=False))

    def test_saving_twice_inside_the_repo_is_stable(self) -> None:
        self.commit({"docs/plans/a.md": "x\n"})
        saved = self.repo / "report.json"
        for _ in range(2):
            self.run_tool("scan", "--save", str(saved))
            verdicts = [d["verdict"] for d in json.loads(saved.read_text(encoding="utf-8"))["docs"]]
            self.assertEqual(verdicts, ["stale"])

    def test_shallow_clone_is_refused(self) -> None:
        self.commit({"docs/plans/a.md": "x\n"})
        self.commit({"b": "x\n"})
        clone = self.base / "clone"
        self.git("clone", "-q", "--depth", "1", f"file://{self.repo}", str(clone))
        self.repo = clone
        self.assertIn("shallow clone", self.run_tool("scan", ok=False))

    # --- prune ---

    def test_prune_without_confirm_is_a_dry_run(self) -> None:
        self.commit({"docs/plans/a.md": "x\n"})
        self.git("switch", "-q", "-c", "topic")
        self.assertIn("would remove docs/plans/a.md", self.prune(["docs/plans/a.md"]))
        self.assertTrue((self.repo / "docs/plans/a.md").exists())
        self.assertEqual(self.git("status", "--porcelain"), "")

    def test_prune_commits_only_imported_docs(self) -> None:
        self.commit({"docs/plans/a.md": "x\n", "docs/plans/b.md": "x\n"})
        self.git("switch", "-q", "-c", "topic")
        (self.repo / "untracked.txt").write_text("mine\n", encoding="utf-8")
        self.prune(["docs/plans/a.md"], "--confirm", "acme/app")
        self.assertEqual(
            self.git("show", "--name-status", "--format=%s").split("\n\n")[1].strip(), "D\tdocs/plans/a.md"
        )
        self.assertTrue(self.git("log", "-1", "--format=%s").startswith("docs(internal): "))
        self.assertEqual(self.git("status", "--porcelain"), "?? untracked.txt\n")

    def test_prune_refusals(self) -> None:
        self.commit({"docs/plans/a.md": "x\n"})
        path = ["docs/plans/a.md"]
        self.assertIn("does not match", self.prune(path, "--confirm", "acme/other", ok=False))
        self.assertIn("refusing to commit on main", self.prune(path, "--confirm", "acme/app", ok=False))
        self.git("switch", "-q", "-c", "topic")
        other = {**self.scan(), "repo": "acme/other"}
        self.assertIn("report is for acme/other", self.prune(path, "--confirm", "acme/app", ok=False, report=other))
        merge_head = self.repo / ".git/MERGE_HEAD"
        merge_head.write_text(self.git("rev-parse", "HEAD"), encoding="utf-8")
        self.assertIn("MERGE_HEAD exists", self.prune(path, "--confirm", "acme/app", ok=False))
        merge_head.unlink()
        (self.repo / "staged.txt").write_text("x\n", encoding="utf-8")
        self.git("add", "staged.txt")
        self.assertIn("staged changes", self.prune(path, "--confirm", "acme/app", ok=False))
        self.assertTrue((self.repo / "docs/plans/a.md").exists())

    def test_prune_ignores_its_own_files_inside_the_repo(self) -> None:
        self.commit({"docs/plans/a.md": "x\n"})
        self.git("switch", "-q", "-c", "topic")
        (self.repo / "loop").symlink_to("loop")
        self.base = self.repo
        self.assertIn("1 doc removed", self.prune(["docs/plans/a.md"], "--confirm", "acme/app"))

    def test_prune_stops_when_a_doc_changes_midway(self) -> None:
        self.commit({"docs/plans/a.md": "x\n"})
        self.git("switch", "-q", "-c", "topic")
        tool = self.load_tool()
        args = argparse.Namespace(confirm="acme/app", report=Path("r"), imports=Path("i"))
        with (
            mock.patch.dict(os.environ, ENV, clear=True),
            mock.patch.object(tool, "plan_prune", return_value=({"docs/plans/a.md": "0" * 40}, [])),
            self.assertRaisesRegex(tool.InputError, "changed during the prune"),
        ):
            tool.prune(self.repo, args)
        self.assertEqual(self.git("status", "--porcelain"), "")

    def race(self, before: bool, after: bool, error: str) -> str:
        """Prune a.md while other commits land around the prune commit; return the newer sha."""
        self.commit({"docs/plans/a.md": "x\n"})
        self.git("switch", "-q", "-c", "other")
        self.commit({"docs/plans/a.md": "newer\n"})
        newer = self.git("rev-parse", "HEAD").strip()
        self.git("switch", "-q", "-c", "topic", "main")
        tool = self.load_tool()
        real = tool.git
        sha = self.git("rev-parse", "HEAD:docs/plans/a.md").strip()

        def racing(repo: Path, *args: str) -> str:
            if args[0] != "commit":
                return str(real(repo, *args))
            if before:
                self.git("update-ref", "refs/heads/topic", newer)
            out = str(real(repo, *args))
            if after:
                self.git("commit", "-q", "--allow-empty", "-m", "later")
            return out

        args = argparse.Namespace(confirm="acme/app", report=Path("r"), imports=Path("i"))
        with (
            mock.patch.dict(os.environ, ENV, clear=True),
            mock.patch.object(tool, "plan_prune", return_value=({"docs/plans/a.md": sha}, [])),
            mock.patch.object(tool, "git", racing),
        ):
            if error:
                with self.assertRaisesRegex(tool.InputError, error):
                    tool.prune(self.repo, args)
            else:
                tool.prune(self.repo, args)
        return newer

    def test_prune_undoes_its_commit_when_another_lands_first(self) -> None:
        newer = self.race(before=True, after=False, error="another commit landed")
        self.assertEqual(self.git("rev-parse", "HEAD").strip(), newer)
        self.assertEqual((self.repo / "docs/plans/a.md").read_text(encoding="utf-8"), "newer\n")
        self.assertEqual(self.git("status", "--porcelain"), "")

    def test_prune_reports_a_race_it_cannot_undo(self) -> None:
        self.race(before=True, after=True, error="other commits landed during the prune: review [0-9a-f]{40}")

    def test_prune_accepts_a_commit_that_lands_after_it(self) -> None:
        self.race(before=False, after=True, error="")
        self.assertFalse((self.repo / "docs/plans/a.md").exists())

    def test_prune_accepts_a_hook_that_edits_the_message(self) -> None:
        self.commit({"docs/plans/a.md": "x\n"})
        self.git("switch", "-q", "-c", "topic")
        hook = self.repo / ".git/hooks/commit-msg"
        hook.parent.mkdir(exist_ok=True)
        hook.write_text('#!/bin/sh\necho "edited" > "$1"\n', encoding="utf-8")
        hook.chmod(0o755)
        self.assertIn("1 doc removed", self.prune(["docs/plans/a.md"], "--confirm", "acme/app"))
        self.assertEqual(self.git("log", "-1", "--format=%s"), "edited\n")

    def test_prune_requires_a_document_id(self) -> None:
        self.commit({"docs/plans/a.md": "x\n"})
        report, imports = self.base / "r.json", self.base / "i.json"
        report.write_text(json.dumps(self.scan()), encoding="utf-8")
        imports.write_text('{"docs/plans/a.md": {"sha": "x"}}', encoding="utf-8")
        error = self.run_tool("prune", "--report", str(report), "--imports", str(imports), ok=False)
        self.assertIn("no Linear document id", error)

    def test_prune_keeps_docs_changed_or_referenced_since_the_scan(self) -> None:
        self.commit({"docs/plans/a.md": "x\n", "docs/plans/b.md": "x\n", "docs/plans/c.md": "[d](d.md)\n"})
        self.commit({"docs/plans/d.md": "x\n"})
        report = self.scan()
        self.git("switch", "-q", "-c", "topic")
        self.commit({"docs/plans/a.md": "new\n"})
        self.commit({"README.md": "docs/plans/b.md\n"})
        # c.md was not imported, so it stays and its link holds d.md.
        out = self.prune([f"docs/plans/{n}.md" for n in "abd"], "--confirm", "acme/app", report=report)
        self.assertIn("a.md: changed since it was imported", out)
        self.assertIn("b.md: unchanged for", out)
        self.assertIn("d.md: still referenced from docs/plans/c.md", out)
        self.assertIn("Nothing to remove.", out)

    def test_failed_commit_restores_files(self) -> None:
        self.commit({"docs/plans/a.md": "x\n"})
        self.git("switch", "-q", "-c", "topic")
        hook = self.repo / ".git/hooks/pre-commit"
        hook.parent.mkdir(exist_ok=True)
        hook.write_text("#!/bin/sh\nexit 1\n", encoding="utf-8")
        hook.chmod(0o755)
        self.assertIn("git commit failed", self.prune(["docs/plans/a.md"], "--confirm", "acme/app", ok=False))
        self.assertEqual(self.git("status", "--porcelain"), "")


if __name__ == "__main__":
    unittest.main()
