#!/usr/bin/env python3
"""Generate opencode commands from public ycc/skills/*/SKILL.md.

Keep native commands for commands-only installs. Each command loads its skill
via the skill tool and forwards $ARGUMENTS; workflow logic stays in SKILL.md.
Descriptions and model mappings come from skill frontmatter. Argument hints stay
in the source skill; opencode command frontmatter has no argument-hint field.
"""

from __future__ import annotations

import argparse
import sys
import tempfile
from pathlib import Path

from description_budget import DESCRIPTION_LIMIT, DESCRIPTION_TOTAL_CAP
from generate_opencode_common import (
    OPENCODE_COMMANDS_DIR,
    SRC_SKILLS_DIR,
    apply_opencode_text_transforms,
    dump_frontmatter,
    is_model_drop_sentinel,
    load_agent_aliases,
    load_model_aliases,
    map_model,
    parse_frontmatter,
)
from generate_opencode_dispatch import project_opencode_dispatch_description
from generate_tree_common import compare_trees


def description_budget_errors(commands_dir: Path) -> list[str]:
    """Return listing-budget violations for generated command descriptions:
    each description <= DESCRIPTION_LIMIT and the aggregate <= DESCRIPTION_TOTAL_CAP.
    Messages name the source ycc/skills/<stem>/SKILL.md to edit, since the
    generated command file must never be hand-edited.
    """
    errors: list[str] = []
    total = 0
    for path in sorted(commands_dir.glob("*.md")):
        frontmatter, _ = parse_frontmatter(path.read_text(encoding="utf-8"))
        length = len(str(frontmatter.get("description") or "").strip())
        total += length
        if length > DESCRIPTION_LIMIT:
            errors.append(
                f"DESCRIPTION length {length} exceeds {DESCRIPTION_LIMIT}-char listing cap in {path}; "
                f"shorten the description in ycc/skills/{path.stem}/SKILL.md"
            )
    if total > DESCRIPTION_TOTAL_CAP:
        errors.append(
            f"DESCRIPTION total {total} exceeds {DESCRIPTION_TOTAL_CAP}-char listing budget; "
            "shorten source descriptions in ycc/skills/<stem>/SKILL.md"
        )
    return errors


def transform_command(
    stem: str,
    raw: str,
    aliases: dict[str, str],
    model_aliases: dict[str, str],
) -> str:
    frontmatter, _ = parse_frontmatter(raw)

    description = str(frontmatter.get("description") or "").strip()
    transformed_description = apply_opencode_text_transforms(description, aliases).strip()
    if not transformed_description:
        transformed_description = f"{stem} command"

    # Command frontmatter has no argument-hint field and the always-loaded
    # command listing shares the skill listing budget, so keep the full hint
    # where it is supported: in SKILL.md, loaded by the command body below.
    transformed_description = project_opencode_dispatch_description(transformed_description)

    if len(transformed_description) > DESCRIPTION_LIMIT:
        print(
            f"generate_opencode_commands: WARN {stem} description is {len(transformed_description)} chars "
            f"(listing cap {DESCRIPTION_LIMIT}); shorten it in ycc/skills/{stem}/SKILL.md",
            file=sys.stderr,
        )

    payload: dict[str, object] = {"description": transformed_description}

    agent_value = frontmatter.get("agent")
    if isinstance(agent_value, str) and agent_value.strip():
        payload["agent"] = agent_value.strip()

    raw_model = frontmatter.get("model")
    model_value = map_model(raw_model, model_aliases)
    if model_value:
        payload["model"] = model_value
    elif raw_model and not is_model_drop_sentinel(str(raw_model)):
        print(
            f"generate_opencode_commands: WARN unmapped model '{raw_model}' on {stem}.md — dropping model field",
            file=sys.stderr,
        )

    subtask = frontmatter.get("subtask")
    if isinstance(subtask, bool):
        payload["subtask"] = subtask

    body = (
        f"\nUse the skill tool to load the `{stem}` skill, then follow its instructions "
        "with these arguments:\n\n$ARGUMENTS\n"
    )
    return dump_frontmatter(payload) + body


def discover_skills(source: Path) -> list[Path]:
    """Return public skill entrypoints; private directories have no commands."""
    skills: list[Path] = []
    for path in sorted(source.glob("*/SKILL.md")):
        if path.parent.name.startswith("_"):
            continue
        frontmatter, _ = parse_frontmatter(path.read_text(encoding="utf-8"))
        if frontmatter.get("user-invocable") is not False:
            skills.append(path)
    return skills


def write_all(dest: Path, dry_run: bool) -> set[Path]:
    aliases = load_agent_aliases()
    model_aliases = load_model_aliases()
    written: set[Path] = set()

    for src in discover_skills(SRC_SKILLS_DIR):
        stem = src.parent.name
        output = transform_command(
            stem,
            src.read_text(encoding="utf-8"),
            aliases,
            model_aliases,
        )
        target = dest / f"{stem}.md"
        written.add(target.relative_to(dest))
        if dry_run:
            print(f"Would write {target.relative_to(dest)}")
            continue
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(output, encoding="utf-8")

    if not dry_run:
        existing = sorted(dest.glob("*.md"))
        for path in existing:
            if path.relative_to(dest) not in written:
                path.unlink()
    return written


def run_check() -> int:
    with tempfile.TemporaryDirectory() as tmp:
        temp_root = Path(tmp)
        write_all(temp_root, dry_run=False)
        diffs = compare_trees(temp_root, OPENCODE_COMMANDS_DIR, "*.md")
        if diffs:
            print(
                "opencode commands are out of date. Run: ./scripts/generate-opencode-commands.sh",
                file=sys.stderr,
            )
            for diff in diffs:
                print(f"  {diff}", file=sys.stderr)
            return 1
    return 0


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Exit 1 if generated output drifts")
    parser.add_argument("--dry-run", action="store_true", help="Print what would be written")
    args = parser.parse_args()

    if args.check:
        if not OPENCODE_COMMANDS_DIR.is_dir():
            print(
                f"Missing {OPENCODE_COMMANDS_DIR}; run generator without --check first.",
                file=sys.stderr,
            )
            sys.exit(1)
        sys.exit(run_check())

    if args.dry_run:
        write_all(OPENCODE_COMMANDS_DIR, dry_run=True)
        return

    OPENCODE_COMMANDS_DIR.mkdir(parents=True, exist_ok=True)
    write_all(OPENCODE_COMMANDS_DIR, dry_run=False)
    count = sum(1 for _ in OPENCODE_COMMANDS_DIR.glob("*.md"))
    print(f"Wrote {count} files under {OPENCODE_COMMANDS_DIR}")


if __name__ == "__main__":
    main()
