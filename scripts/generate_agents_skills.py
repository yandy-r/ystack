#!/usr/bin/env python3
"""
Generate agentskills.io skills under .agents-plugin/skills from ycc/skills.

Install.sh (agents target) mirrors .agents-plugin/skills into
~/.agents/skills/ and the sibling .agents-plugin/ycc-shared/ into
~/.agents/ycc-shared/ — the flat layout read by Zed, Codex, opencode,
Cursor, Gemini CLI, VS Code/Copilot, Amp, Goose and Windsurf.

Source of truth: ycc/skills/. Transforms are deterministic and idempotent.
"""

from __future__ import annotations

import argparse
import stat
import sys
import tempfile
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path

from generate_agents_common import (
    AGENTS_PLUGIN_ROOT,
    AGENTS_SHARED_DST,
    AGENTS_SKILL_KEYS,
    AGENTS_SKILLS_DST,
    AGENTS_VERBATIM_EXCLUDE,
    HOME_INSTALL_AGENTS_ROOT,
    REPOSITORY_LAYOUT_FILES,
    SRC_SKILLS_DIR,
    VERBATIM_SKILL_FILES,
    WORKTREE_DEFAULT_AGENTS_LINE,
    Payload,
    Tree,
    apply_agents_text_transforms,
    rewrite_agents_plugin_paths,
    transform_skill_markdown,
)
from generate_tree_common import check_tree, compare_expected_files, write_skill_tree


@dataclass(frozen=True)
class SkillLayout:
    """Where a flat skills bundle lives in its tree and on the user's machine.

    The agents target and the Antigravity ycc plugin share one layout shape:
    ``<root>/skills/<name>/`` plus the sibling ``<root>/ycc-shared/``. Only the
    install root, the worktree default, the emitted skill keys and (for a runtime
    that keeps a ycc namespace) the namespace rewrite differ.
    """

    install_root: str = HOME_INSTALL_AGENTS_ROOT
    worktree_default_line: str = WORKTREE_DEFAULT_AGENTS_LINE
    optional_keys: tuple[str, ...] = AGENTS_SKILL_KEYS
    emit_invocation_flag: bool = False
    namespace_rewrite: Callable[[str], str] | None = None


AGENTS_LAYOUT = SkillLayout()


def plugin_output_path(rel: Path) -> Path:
    """Return the path of a source skill file relative to the bundle root."""
    if rel.parts and rel.parts[0] == "_shared":
        return AGENTS_SHARED_DST.relative_to(AGENTS_PLUGIN_ROOT) / rel.relative_to("_shared")
    return AGENTS_SKILLS_DST.relative_to(AGENTS_PLUGIN_ROOT) / rel


OWNED_SUBDIRS = (
    AGENTS_SKILLS_DST.relative_to(AGENTS_PLUGIN_ROOT),
    AGENTS_SHARED_DST.relative_to(AGENTS_PLUGIN_ROOT),
)


BUNDLE_RELEASE_RESTORE = (
    # Release docs intentionally point at Claude plugin metadata files.
    ("ycc/.agents-plugin/plugin.json", "ycc/.claude-plugin/plugin.json"),
    (".agents-plugin/marketplace.json", ".claude-plugin/marketplace.json"),
    (".agents-plugin/skills/bundle-release", "ycc/skills/bundle-release"),
)


def skill_tree(layout: SkillLayout) -> Tree:
    """Render skills through the flat-skills writer into a temp dir and return them as a tree."""
    tree: Tree = {}
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        for rel in sorted(write_tree(root, dry_run=False, layout=layout)):
            path = root / rel
            tree[rel] = Payload(path.read_bytes(), bool(path.stat().st_mode & stat.S_IXUSR))
    return tree


def write_tree(dest_root: Path, dry_run: bool, layout: SkillLayout = AGENTS_LAYOUT) -> set[Path]:

    def render(src: Path, rel: Path, out: Path) -> None:
        text = src.read_text(encoding="utf-8")
        if rel.parts[0] in {"release-model", "init"}:
            # These names describe the target repo's layout, not runtime rules.
            text = text.replace("CLAUDE.md", "\x00RELEASE_MODEL_CLAUDE_FILE\x00")
            if rel.parts[0] == "init":
                # Version claims name the real product, not the target runtime.
                text = text.replace("Claude Code", "\x00INIT_CLAUDE_CODE\x00")
        if src.name == "SKILL.md":
            transformed = transform_skill_markdown(
                text,
                optional_keys=layout.optional_keys,
                emit_invocation_flag=layout.emit_invocation_flag,
                install_root=layout.install_root,
                worktree_default_line=layout.worktree_default_line,
                namespace_rewrite=layout.namespace_rewrite,
            )
        else:
            keeps_plugin_root = rel.as_posix() in REPOSITORY_LAYOUT_FILES
            transformed = apply_agents_text_transforms(
                text if keeps_plugin_root else rewrite_agents_plugin_paths(text, layout.install_root),
                rewrite_plugin_root=not keeps_plugin_root,
                output_suffix=out.suffix,
                install_root=layout.install_root,
                worktree_default_line=layout.worktree_default_line,
                namespace_rewrite=layout.namespace_rewrite,
            )
        if rel.parts and rel.parts[0] == "bundle-release":
            for old, new in BUNDLE_RELEASE_RESTORE:
                transformed = transformed.replace(old, new)
        out.write_text(
            transformed.replace("\x00RELEASE_MODEL_CLAUDE_FILE\x00", "CLAUDE.md").replace(
                "\x00INIT_CLAUDE_CODE\x00", "Claude Code"
            ),
            encoding="utf-8",
        )

    return write_skill_tree(
        SRC_SKILLS_DIR,
        dest_root,
        dry_run,
        OWNED_SUBDIRS,
        plugin_output_path,
        render,
        verbatim=VERBATIM_SKILL_FILES - AGENTS_VERBATIM_EXCLUDE,
    )


def run_check() -> int:
    return check_tree(
        "agents plugin skills are out of date. Run: ./scripts/generate-agents-skills.sh",
        write_tree,
        AGENTS_PLUGIN_ROOT,
        compare_expected_files,
    )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Exit 1 if generated output drifts")
    parser.add_argument("--dry-run", action="store_true", help="Print what would be written")
    args = parser.parse_args()

    if args.check:
        if not AGENTS_PLUGIN_ROOT.exists():
            print(
                f"Missing {AGENTS_PLUGIN_ROOT}; run generator without --check first.",
                file=sys.stderr,
            )
            sys.exit(1)
        sys.exit(run_check())

    if args.dry_run:
        write_tree(AGENTS_PLUGIN_ROOT, dry_run=True)
        return

    AGENTS_PLUGIN_ROOT.mkdir(parents=True, exist_ok=True)
    write_tree(AGENTS_PLUGIN_ROOT, dry_run=False)
    count = sum(
        1
        for path in AGENTS_PLUGIN_ROOT.rglob("*")
        if path.is_file()
        and path.relative_to(AGENTS_PLUGIN_ROOT).parts
        and path.relative_to(AGENTS_PLUGIN_ROOT).parts[0] in {"skills", "ycc-shared"}
    )
    print(f"Wrote {count} files under {AGENTS_PLUGIN_ROOT} (skills + ycc-shared)")


if __name__ == "__main__":
    main()
