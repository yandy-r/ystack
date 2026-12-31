#!/usr/bin/env python3
"""Tree helpers shared by the bundle generators.

Each generator writes a file tree, prunes files it no longer produces, and in
``--check`` mode compares a fresh tree against the committed one. These are
the target-neutral pieces of that cycle.
"""

from __future__ import annotations

import shutil
import stat
import sys
import tempfile
from collections.abc import Callable, Collection, Iterable
from pathlib import Path


def prune_orphans(dest_root: Path, expected_files: set[Path], owned_subdirs: Iterable[Path]) -> None:
    """Delete files and empty directories under ``owned_subdirs`` that are not expected.

    ``expected_files`` holds paths relative to ``dest_root``. Files outside the
    owned subdirectories belong to sibling generators and are left alone.
    """
    owned_roots = [dest_root / sub for sub in owned_subdirs if (dest_root / sub).is_dir()]

    existing_files = sorted(
        (path for root in owned_roots for path in root.rglob("*") if path.is_file()),
        key=lambda path: len(path.parts),
        reverse=True,
    )
    for path in existing_files:
        rel = path.relative_to(dest_root)
        if rel not in expected_files:
            path.unlink()

    existing_dirs = sorted(
        (path for root in owned_roots for path in root.rglob("*") if path.is_dir()),
        key=lambda path: len(path.parts),
        reverse=True,
    )
    for path in existing_dirs:
        if path in owned_roots:
            continue
        try:
            next(path.iterdir())
        except StopIteration:
            path.rmdir()


def compare_expected_files(generated: Path, repo_dest: Path, expected_files: set[Path]) -> list[str]:
    """Report drift for ``expected_files`` only; extra committed files are not checked."""
    diffs: list[str] = []
    for rel in sorted(expected_files):
        left = generated / rel
        right = repo_dest / rel
        if not right.exists():
            diffs.append(f"missing in repo: {rel}")
            continue
        if left.read_bytes() != right.read_bytes():
            diffs.append(f"drift: {rel}")
    return diffs


def compare_trees(generated: Path, repo_dest: Path, pattern: str = "**/*") -> list[str]:
    """Compare the files matching ``pattern`` in both trees; return drift lines."""

    def files(root: Path) -> set[Path]:
        if not root.is_dir():
            return set()
        return {path.relative_to(root) for path in root.glob(pattern) if path.is_file()}

    gen_files = files(generated)
    repo_files = files(repo_dest)

    diffs: list[str] = []
    for rel in sorted(gen_files | repo_files):
        if rel not in repo_files:
            diffs.append(f"missing in repo: {rel}")
            continue
        if rel not in gen_files:
            diffs.append(f"extra in repo: {rel}")
            continue
        if (generated / rel).read_bytes() != (repo_dest / rel).read_bytes():
            diffs.append(f"drift: {rel}")
    return diffs


TEXT_SUFFIXES = frozenset(
    {
        ".md",
        ".mdc",
        ".sh",
        ".bash",
        ".py",
        ".json",
        ".yaml",
        ".yml",
        ".txt",
        ".toml",
        ".gitignore",
        ".tmpl",
    }
)

TEXT_NAMES = frozenset({"SKILL.md", "LICENSE", "Makefile"})


def should_transform_text(path: Path, *, python: bool = True) -> bool:
    suffix = path.suffix.lower()
    return path.name in TEXT_NAMES or (suffix in TEXT_SUFFIXES and (python or suffix != ".py"))


def iter_source_files(root: Path) -> list[Path]:
    return sorted(path for path in root.rglob("*") if path.is_file())


def copy_mode(src: Path, dst: Path) -> None:
    try:
        mode = stat.S_IMODE(src.stat().st_mode)
        dst.chmod(mode)
    except OSError:
        pass


def write_skill_tree(
    source: Path,
    dest: Path,
    dry_run: bool,
    owned: Iterable[Path],
    output_path: Callable[[Path], Path],
    render: Callable[[Path, Path, Path], None],
    *,
    verbatim: Collection[str],
    omitted: Collection[str] = (),
    additional: Iterable[Path] = (),
) -> set[Path]:
    """Render target text and preserve verbatim files, binary files and source modes."""
    written = set(additional)
    for src in iter_source_files(source):
        rel = src.relative_to(source)
        if rel.as_posix() in omitted:
            continue
        target = output_path(rel)
        written.add(target)
        if dry_run:
            print(f"Would write {target}")
            continue
        out = dest / target
        out.parent.mkdir(parents=True, exist_ok=True)
        if rel.as_posix() in verbatim:
            out.write_bytes(src.read_bytes())
        elif should_transform_text(src):
            render(src, rel, out)
        else:
            shutil.copyfile(src, out)
        copy_mode(src, out)
    if not dry_run:
        prune_orphans(dest, written, owned)
    return written


def report_drift(message: str, diffs: list[str]) -> int:
    if not diffs:
        return 0
    print(message, file=sys.stderr)
    for line in diffs:
        print(f"  {line}", file=sys.stderr)
    return 1


def check_tree(
    message: str,
    generate: Callable[[Path, bool], set[Path]],
    dest: Path,
    compare: Callable[[Path, Path, set[Path]], list[str]],
) -> int:
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        written = generate(root, False)
        return report_drift(message, compare(root, dest, written))
