#!/usr/bin/env python3
"""Owned-copy primitives shared by the plugin-folder installers.

``antigravity_install.py`` and ``muse_install.py`` both place a ycc-owned copy
of a generated package on disk, fingerprint it so edits are detected, and point
its default home-folder references at a relocated folder when an override is
set. These helpers hold that logic once, along with what else the two installers
share: the ownership-state file and its ownership verdict, manifest checks,
package-list parsing, the per-package run loop and the common CLI skeleton.
Each installer keeps its own install/remove steps, which differ in substance
(agy versus ``muse plugins``, scopes and approval).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import stat
import sys
import tempfile
from collections.abc import Callable, Sequence
from pathlib import Path
from typing import Any


def tree_digest(root: Path) -> str | None:
    """sha256 over relative paths, contents and exec bits; None when ``root`` is absent."""
    if not root.is_dir():
        return None
    digest = hashlib.sha256()
    for path in sorted(p for p in root.rglob("*") if p.is_file() or p.is_symlink()):
        rel = path.relative_to(root).as_posix()
        digest.update(rel.encode("utf-8") + b"\0")
        if path.is_symlink():
            digest.update(b"L" + os.readlink(path).encode("utf-8") + b"\0")
            continue
        digest.update(b"X" if path.stat().st_mode & stat.S_IXUSR else b"-")
        digest.update(path.read_bytes() + b"\0")
    return digest.hexdigest()


def _make_writable(func: Callable[..., Any], path: str, _exc: object) -> None:
    """rmtree handler: CLIs may stage read-only copies, so grant write and retry."""
    parent = os.path.dirname(path)
    os.chmod(parent, stat.S_IRWXU)
    if os.path.exists(path) and not os.path.islink(path):
        os.chmod(path, stat.S_IRWXU)
    func(path)


def remove_tree(path: Path) -> None:
    # onerror (not onexc) keeps the 3.11 floor; it is deprecated, not removed, in 3.12+.
    shutil.rmtree(path, onerror=_make_writable)


def relocate_tree(root: Path, prefixes: Sequence[str], target: str) -> None:
    """Replace each of ``prefixes`` with ``target`` in ``root``'s UTF-8 text files."""
    for path in sorted(root.rglob("*")):
        if not path.is_file() or path.is_symlink():
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        updated = text
        for prefix in prefixes:
            updated = updated.replace(prefix, target)
        if updated != text:
            mode = path.stat().st_mode
            path.write_text(updated, encoding="utf-8")
            path.chmod(mode)


def place_copy(src: Path, dest: Path, rewrite: Callable[[Path], None] | None = None) -> None:
    """Copy ``src`` to ``dest`` through a sibling temp dir, replacing ``dest`` last.

    ``rewrite`` (if given) runs on the staged copy before it replaces ``dest``.
    """
    dest.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=f".{dest.name}.", dir=dest.parent))
    try:
        shutil.copytree(src, staging / dest.name, symlinks=True)
        if rewrite is not None:
            rewrite(staging / dest.name)
        if dest.exists() or dest.is_symlink():
            remove_tree(dest) if dest.is_dir() and not dest.is_symlink() else dest.unlink()
        (staging / dest.name).rename(dest)
    finally:
        if staging.exists():
            remove_tree(staging)


def load_state(path: Path, version: int, label: str) -> dict[str, Any]:
    """Read the ownership state at ``path``; an absent file is an empty state."""
    if not path.is_file():
        return {"version": version, "packages": {}}
    try:
        state = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise SystemExit(f"{label}: unreadable ownership state {path}: {exc}") from None
    if not isinstance(state, dict) or state.get("version") != version or not isinstance(state.get("packages"), dict):
        raise SystemExit(f"{label}: unsupported ownership state in {path}")
    return state


def save_state(path: Path, state: dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(state, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    tmp.replace(path)


def parse_packages(value: str | None, known: Sequence[str], label: str) -> tuple[str, ...]:
    """Split a comma-separated package list (all of ``known`` when empty); reject unknown names."""
    if not value:
        return tuple(known)
    names = tuple(dict.fromkeys(part.strip() for part in value.split(",") if part.strip()))
    unknown = [name for name in names if name not in known]
    if unknown:
        raise SystemExit(f"{label}: unknown package(s) {', '.join(unknown)} (known: {', '.join(known)})")
    return names


def check_manifest(manifest: Path, name: str, problem: str) -> None:
    """Require ``manifest`` to parse and name ``name``; ``problem`` words a read failure."""
    try:
        data = json.loads(manifest.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise RuntimeError(f"{manifest}: {problem} plugin manifest ({exc})") from None
    if data.get("name") != name:
        raise RuntimeError(f"{manifest}: name {data.get('name')!r} must be {name!r}")


def ownership(
    state: dict[str, Any], name: str, dest: Path, src_digest: str | None, verb: str
) -> tuple[bool, str | None]:
    """Return (owned, reason-if-foreign) for the copy of ``name`` at ``dest``.

    ``verb`` words how ycc puts a copy there ("installed", "placed").
    """
    current = tree_digest(dest)
    record = state["packages"].get(name)
    if current is None:
        return (record is not None, None)
    if record is not None:
        if record.get("digest") not in (None, current):
            return (True, f"{dest} was edited since ycc placed it")
        return (True, None)
    if current == src_digest:
        return (True, None)  # an identical copy: adopt it
    return (False, f"{dest} exists and was not {verb} by ycc")


def run_each(
    label: str,
    state_file: Path,
    state: dict[str, Any],
    names: Sequence[str],
    step: Callable[[str], None],
    dry_run: bool,
) -> int:
    """Run ``step`` per package, report each failure and keep going, then save ``state``.

    Returns 1 when any package failed, else 0. A dry run saves nothing.
    """
    failed = 0
    for name in names:
        try:
            step(name)
        except RuntimeError as exc:
            print(f"[err] {label}: {exc}", file=sys.stderr)
            failed += 1
    if not dry_run and (state["packages"] or state_file.exists()):
        save_state(state_file, state)
    return 1 if failed else 0


def build_parser(
    description: str | None, packages: Sequence[str], default_source: Path, extra: Sequence[str] = ()
) -> tuple[argparse.ArgumentParser, dict[str, argparse.ArgumentParser]]:
    """The CLI both installers share: ``install``/``remove``, then ``extra``, then ``owned``.

    Returns the parser and its subcommand parsers by name, for each installer's own flags.
    """
    parser = argparse.ArgumentParser(description=description, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="action", required=True)
    commands: dict[str, argparse.ArgumentParser] = {}
    for action in ("install", "remove"):
        cmd = commands[action] = sub.add_parser(action)
        cmd.add_argument("--packages", help=f"comma-separated subset of {', '.join(packages)} (default: all)")
        cmd.add_argument("--source", type=Path, default=default_source)
        cmd.add_argument("--dry-run", action="store_true")
        cmd.add_argument("--force", action="store_true")
    for action in extra:
        commands[action] = sub.add_parser(action)
    owned = commands["owned"] = sub.add_parser(
        "owned", help="exit 0 iff ycc's ownership record lists every --packages plugin"
    )
    owned.add_argument("--packages", required=True)
    return parser, commands
