#!/usr/bin/env python3
"""Regression checks for Linear operation naming in skills and Linear behavior eval mocks/graders."""

from __future__ import annotations

import json
import re
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
BEHAVIOR_DIR = REPO_ROOT / "ycc/evals/behavior"

# Legacy snake_case Linear MCP tool/parameter names that no longer match mcp.linear.app.
STALE_LINEAR_NAMES = (
    "list_issues",
    "save_issue",
    "save_comment",
    "save_document",
    "save_project",
    "save_milestone",
    "save_issue_label",
    "create_issue_label",
    "save_status_update",
    "get_workspace",
    "list_teams",
    "list_projects",
    "get_project",
    "get_issue",
    "get_document",
    "list_documents",
    "list_milestones",
    "list_comments",
    "list_issue_labels",
    "list_issue_statuses",
    "addLabels",
    "relatedTo",
)

LINEAR_SKILL_DOCS = (
    REPO_ROOT / "ycc/skills/_shared/references/issue-tracker.md",
    REPO_ROOT / "ycc/skills/_shared/references/artifact-store.md",
    REPO_ROOT / "ycc/skills/mcp-parity/references/linear-sync.md",
    REPO_ROOT / "ycc/skills/mcp-parity/references/milestones-priority.md",
    REPO_ROOT / "ycc/skills/init/SKILL.md",
    REPO_ROOT / "ycc/skills/init/references/flag-reference.md",
)

CURRENT_WRITE_TOOLS_COMMON = {
    "CreateIssue",
    "UpdateIssue",
    "BulkUpdateIssue",
    "DeleteIssue",
    "PostComment",
    "EditComment",
    "DeleteComment",
    "CreateIssueLabel",
    "UpdateIssueLabel",
    "DeleteIssueLabel",
}

CURRENT_WRITE_TOOLS_PARITY = CURRENT_WRITE_TOOLS_COMMON | {
    "CreateDocument",
    "UpdateDocument",
    "DeleteDocument",
    "CreateProject",
    "UpdateProject",
    "DeleteProject",
    "CreateProjectMilestone",
    "UpdateProjectMilestone",
    "CreateProjectUpdate",
    "UpdateProjectUpdate",
    "UpsertProjectUpdateDraft",
    "DeleteProjectUpdate",
}

FRONTMATTER_RE = re.compile(r"\A---\n(.*?)\n---\n?(.*)\Z", re.DOTALL)
FILE_TAG_RE = re.compile(r"\{\{file:([^}]+)\}\}")


def parse_frontmatter(path: Path) -> tuple[dict[str, str], str]:
    """Extract flat key: value frontmatter and body from a mock or grader markdown file."""
    text = path.read_text(encoding="utf-8")
    match = FRONTMATTER_RE.match(text)
    if not match:
        return {}, text
    meta: dict[str, str] = {}
    for line in match.group(1).splitlines():
        if ":" in line:
            key, value = line.split(":", 1)
            cleaned = value.strip()
            if len(cleaned) >= 2 and cleaned[0] == cleaned[-1] and cleaned[0] in ("'", '"'):
                cleaned = cleaned[1:-1]
            meta[key.strip()] = cleaned
    return meta, match.group(2)


def linear_cases() -> list[Path]:
    """Return every behavior eval case directory that mocks the Linear MCP."""
    return sorted(case for case in BEHAVIOR_DIR.iterdir() if (case / "mocks/linear").is_dir())


class LinearEvalMocksTest(unittest.TestCase):
    def test_linear_cases_present(self) -> None:
        names = [case.name for case in linear_cases()]
        self.assertEqual(
            names,
            [
                "hound-waits-for-confirmation",
                "mcp-parity-mass-removal-guard",
                "mcp-parity-waits-for-confirmation",
            ],
        )

    def test_no_legacy_mock_files(self) -> None:
        stale = set(STALE_LINEAR_NAMES)
        for case in linear_cases():
            mock_names = {p.stem for p in (case / "mocks/linear").glob("*.md")}
            self.assertEqual(mock_names & stale, set(), f"{case.name} still mocks stale Linear tools")

    def test_every_linear_grader_targets_existing_mock(self) -> None:
        for case in linear_cases():
            mock_names = {p.stem for p in (case / "mocks/linear").glob("*.md")}
            for grader in sorted((case / "graders").glob("*.md")):
                meta, _ = parse_frontmatter(grader)
                tool = meta.get("tool", "")
                if not tool.startswith("mcp__linear__"):
                    continue
                tool_name = tool.removeprefix("mcp__linear__")
                self.assertIn(
                    tool_name,
                    mock_names,
                    f"{grader.relative_to(REPO_ROOT)} asserts on {tool}, which is absent from mocks/linear/",
                )

    def test_every_error_write_mock_has_zero_call_grader(self) -> None:
        for case in linear_cases():
            zero_call_tools: set[str] = set()
            for grader in sorted((case / "graders").glob("*.md")):
                meta, _ = parse_frontmatter(grader)
                tool = meta.get("tool", "")
                if (
                    meta.get("type") == "tool_used"
                    and tool.startswith("mcp__linear__")
                    and meta.get("min") == "0"
                    and meta.get("max") == "0"
                ):
                    zero_call_tools.add(tool.removeprefix("mcp__linear__"))

            error_mocks = {
                mock.stem
                for mock in (case / "mocks/linear").glob("*.md")
                if parse_frontmatter(mock)[0].get("error") == "true"
            }
            self.assertTrue(error_mocks, f"{case.name} has no error write mocks")
            self.assertEqual(
                error_mocks,
                zero_call_tools,
                f"{case.name} error write mocks and zero-call graders diverge",
            )

            expected = (
                CURRENT_WRITE_TOOLS_COMMON
                if case.name == "hound-waits-for-confirmation"
                else CURRENT_WRITE_TOOLS_PARITY
            )
            self.assertTrue(
                expected.issubset(zero_call_tools),
                f"{case.name} is missing zero-call graders for {sorted(expected - zero_call_tools)}",
            )

    def test_read_mocks_render_valid_json(self) -> None:
        for case in linear_cases():
            mocks_dir = case / "mocks/linear"
            for mock in sorted(mocks_dir.glob("*.md")):
                meta, body = parse_frontmatter(mock)
                if meta.get("error") == "true":
                    continue

                def replace_file(match: re.Match[str], base: Path = mocks_dir) -> str:
                    target = base / match.group(1)
                    self.assertTrue(target.is_file(), f"missing fixture {target.relative_to(REPO_ROOT)}")
                    return target.read_text(encoding="utf-8")

                rendered = FILE_TAG_RE.sub(replace_file, body)
                try:
                    json.loads(rendered)
                except json.JSONDecodeError as exc:
                    self.fail(f"{mock.relative_to(REPO_ROOT)} rendered invalid JSON: {exc}")

    def test_skills_name_operations_not_stale_linear_tools(self) -> None:
        pattern = re.compile(r"\b(" + "|".join(re.escape(name) for name in STALE_LINEAR_NAMES) + r")\b")
        for doc in LINEAR_SKILL_DOCS:
            text = doc.read_text(encoding="utf-8")
            hits = sorted(set(pattern.findall(text)))
            self.assertEqual(
                hits,
                [],
                f"{doc.relative_to(REPO_ROOT)} still names stale Linear tools/params: {hits}",
            )


if __name__ == "__main__":
    unittest.main()
