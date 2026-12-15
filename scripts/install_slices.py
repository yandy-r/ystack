#!/usr/bin/env python3
"""Install or remove one slice (skills or agents) of a ycc bundle.

A slice lands entry by entry in the tool's own user directory instead of
registering a plugin. Two slices remain, for the targets that do not install
native packages for them: the agents target's skills (``~/.agents/skills/<name>``
plus the ``~/.agents/ycc-shared`` helper) and Codex custom agents
(``~/.codex/agents/<name>.toml``). Entries are copied; Codex agents get their
plugin-root paths and ``ycc:`` namespace prefixes rewritten so each one works
without the plugin.

Ownership: the names this helper installed are recorded per destination in
``installed-units.json`` next to the managed-config state file. An existing
entry is replaced only when it is recorded there or already byte-identical to
what would be written (for example a copy left by the 'base' step); anything
else is someone else's and needs ``--force``. Entries other than the ones the
slice ships are never touched.
"""

from __future__ import annotations

import argparse
import filecmp
import json
import os
import re
import shutil
import sys
import tempfile
from dataclasses import dataclass, field
from pathlib import Path

from slice_deps import print_closure, print_dependency_warnings
from slice_selection import plan_run, print_selectable

REPO_ROOT = Path(__file__).resolve().parent.parent
SLICES = ("skills", "agents")
NATIVE_ROOT_PLACEHOLDER = "<installed ycc plugin root>"


@dataclass(frozen=True)
class Unit:
    """One source directory mirrored entry by entry into one destination."""

    src: str  # repo-relative directory whose entries are installed
    dest: str  # destination directory, relative to $HOME
    # Install only these entry names from src (empty = every entry).
    only: tuple[str, ...] = ()


SPECS: dict[tuple[str, str], tuple[Unit, ...]] = {
    ("codex", "agents"): (Unit(".codex-plugin/agents", ".codex/agents"),),
    # Cross-tool ~/.agents/skills (skills only). The shared helpers sit beside
    # skills/ as ~/.agents/ycc-shared; ~/.agents/plugins (Codex) is never listed.
    ("agents", "skills"): (
        Unit(".agents-plugin/skills", ".agents/skills"),
        Unit(".agents-plugin", ".agents", only=("ycc-shared",)),
    ),
}


@dataclass
class Context:
    home: Path
    force: bool
    rewrites: list[tuple[str, str]]
    pattern: re.Pattern[str] | None
    state: dict[str, list[str]]
    dry_run: bool = False
    # Paths a dry run would remove, shared across units so a parent unit's
    # preview (``~/.agents`` after ``~/.agents/skills``) sees them.
    removed: set[Path] = field(default_factory=set)


def rewrites_for(target: str, home: Path) -> list[tuple[str, str]]:
    """Literal (old, new) path rewrites that detach a slice from its plugin root."""
    if target == "codex":
        return [
            ("~/.codex/plugins/ycc/skills/", "~/.codex/skills/"),
            ("~/.codex/plugins/ycc/shared/", "~/.codex/skills/_shared/"),
            # A restored legacy tree expands quoted fallbacks (SC2088), so its
            # standalone projection needs the ${HOME} counterparts too.
            ("${HOME}/.codex/plugins/ycc/skills/", "${HOME}/.codex/skills/"),
            ("${HOME}/.codex/plugins/ycc/shared/", "${HOME}/.codex/skills/_shared/"),
            ("../../../shared/", "../../_shared/"),
            ("../../shared/", "../_shared/"),
            # Native prompt templates: expand the placeholder to the installed standalone location.
            (f"{NATIVE_ROOT_PLACEHOLDER}/shared/references/", f"{home}/.codex/skills/_shared/references/"),
        ]
    return []


def namespace_pattern(target: str) -> re.Pattern[str] | None:
    """Match 'ycc:<name>' / '/ycc:<name>' for every ycc skill and agent."""
    if target != "codex":
        return None
    names: set[str] = set()
    for kind in SLICES:
        root = REPO_ROOT / "ycc" / kind
        if root.is_dir():
            names.update(p.stem for p in root.iterdir() if not p.name.startswith((".", "_")))
    if not names:
        return None
    alternation = "|".join(sorted(map(re.escape, names), key=len, reverse=True))
    return re.compile(rf"(?<![A-Za-z0-9_-])(/?)ycc:({alternation})(?![A-Za-z0-9_-])")


def state_path() -> Path:
    """installed-units.json beside the managed-config state file."""
    managed = os.environ.get("YCC_MANAGED_CONFIG_STATE")
    if managed:
        return Path(managed).expanduser().parent / "installed-units.json"
    config = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    return config / "ycc" / "installed-units.json"


def load_state(path: Path) -> dict[str, list[str]]:
    if not path.is_file():
        return {}
    data = json.loads(path.read_text(encoding="utf-8"))
    units = data.get("units", {}) if isinstance(data, dict) else {}
    return {k: list(v) for k, v in units.items() if isinstance(v, list)}


def save_state(path: Path, units: dict[str, list[str]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    payload = {"version": 1, "units": {k: sorted(v) for k, v in sorted(units.items()) if v}}
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".installed-units.")
    with os.fdopen(fd, "w", encoding="utf-8") as handle:
        json.dump(payload, handle, indent=2)
        handle.write("\n")
    os.replace(tmp, path)


def same_entry(a: Path, b: Path) -> bool:
    """True when two files or trees have identical names and contents."""
    if a.is_symlink() or b.is_symlink():
        return a.is_symlink() and b.is_symlink() and os.readlink(a) == os.readlink(b)
    if a.is_file() and b.is_file():
        return filecmp.cmp(a, b, shallow=False)
    if not (a.is_dir() and b.is_dir()):
        return False
    cmp = filecmp.dircmp(a, b)
    if cmp.left_only or cmp.right_only or cmp.funny_files:
        return False
    _, mismatch, errors = filecmp.cmpfiles(a, b, cmp.common_files, shallow=False)
    if mismatch or errors:
        return False
    return all(same_entry(a / d, b / d) for d in cmp.common_dirs)


def delete_entry(path: Path) -> None:
    if path.is_dir() and not path.is_symlink():
        shutil.rmtree(path)
    else:
        path.unlink()


def exists(path: Path) -> bool:
    return path.exists() or path.is_symlink()


def shipped_entries(unit: Unit) -> dict[str, Path]:
    """Map destination entry name -> source path for everything the unit ships."""
    src = REPO_ROOT / unit.src
    if not src.is_dir():
        raise SystemExit(f"[err] slice source not found: {src}")
    entries = {
        p.name: p
        for p in sorted(src.iterdir())
        if not p.name.startswith(".") and (not unit.only or p.name in unit.only)
    }
    return entries


_NATIVE_HEADER = re.compile(
    r"## Native prompt substitution\n\nBefore forwarding any prompt, replace every `"
    + re.escape(NATIVE_ROOT_PLACEHOLDER)
    + r"` with the absolute installed ycc plugin root \(resolve `[^`]*` from this document's directory\)\. "
    r"Forward only absolute resource paths; keep the user's project as cwd\.\n\n"
)


def transform_tree(root: Path, rewrites: list[tuple[str, str]], pattern: re.Pattern[str] | None) -> None:
    """Apply path and namespace rewrites to every UTF-8 text file under root."""
    files = [root] if root.is_file() else [p for p in root.rglob("*") if p.is_file() and not p.is_symlink()]
    for path in files:
        try:
            text = path.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        new = text
        for old, replacement in rewrites:
            new = new.replace(old, replacement)
        # The root-substitution header is moot once every placeholder is expanded.
        if new != text and new.count(NATIVE_ROOT_PLACEHOLDER) == 1:
            new = _NATIVE_HEADER.sub("", new)
        if pattern is not None:
            new = pattern.sub(r"\1\2", new)
        if new != text:
            path.write_text(new, encoding="utf-8")


def stage(
    name: str, src: Path, staging: Path, rewrites: list[tuple[str, str]], pattern: re.Pattern[str] | None
) -> Path:
    staged = staging / name
    staging.mkdir(parents=True, exist_ok=True)
    if src.is_dir():
        shutil.copytree(src, staged, symlinks=True)
    else:
        shutil.copy2(src, staged)
    transform_tree(staged, rewrites, pattern)
    return staged


def install_unit(unit: Unit, ctx: Context, pick: frozenset[str] | None = None) -> int:
    """Install the unit's entries; with pick, only those names, merging state and pruning nothing.

    With ``ctx.dry_run``, stage and compare as usual but only print what would be
    written, replaced or removed; the destination and the state are left alone.
    """
    dest = ctx.home / unit.dest
    key = str(dest)
    owned = set(ctx.state.get(key, []))
    entries = {name: src for name, src in shipped_entries(unit).items() if pick is None or name in pick}
    conflicts = 0
    installed: set[str] = set()
    if not ctx.dry_run:
        dest.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        staging = Path(tmp)
        for name, src in entries.items():
            staged = stage(name, src, staging, ctx.rewrites, ctx.pattern)
            target = dest / name
            if exists(target):
                if same_entry(staged, target):
                    installed.add(name)
                    continue
                base = stage(name, src, staging / "base", [], None)
                if name not in owned and not ctx.force and not same_entry(base, target):
                    print(
                        f"[err] refusing to replace {target}: not installed by ycc (re-run with --force)",
                        file=sys.stderr,
                    )
                    conflicts += 1
                    continue
                if ctx.dry_run:
                    print(f"[dry-run] would replace {target}")
                    installed.add(name)
                    continue
                delete_entry(target)
            elif ctx.dry_run:
                print(f"[dry-run] would write {target}")
                installed.add(name)
                continue
            shutil.move(str(staged), str(target))
            installed.add(name)
    for name in sorted(owned - set(entries)) if pick is None else ():
        stale = dest / name
        if exists(stale):
            if ctx.dry_run:
                print(f"[dry-run] would remove {stale} (no longer shipped)")
                continue
            delete_entry(stale)
            print(f"[ok]  removed {stale} (no longer shipped)")
    count = f"{len(installed)} entr{'y' if len(installed) == 1 else 'ies'}"
    # A dry run updates the in-memory state too (it is never saved), so the
    # dependency warnings that follow see what the real run would record.
    ctx.state[key] = sorted(installed if pick is None else owned | installed)
    print(f"[dry-run] {count} would be up to date in {dest}" if ctx.dry_run else f"[ok]  {count} up to date in {dest}")
    return conflicts


def remove_unit(unit: Unit, ctx: Context, pick: frozenset[str] | None = None) -> int:
    """Remove owned or matching entries, or preview without changing entries or state."""
    dest = ctx.home / unit.dest
    key = str(dest)
    owned = set(ctx.state.get(key, []))
    left = sorted(owned - pick) if pick is not None else []
    if not dest.is_dir():
        print(f"[ok]  nothing to remove: {dest}")
        if not ctx.dry_run:
            ctx.state[key] = left  # save_state drops empty lists
        return 0
    entries = shipped_entries(unit)
    removed = 0
    removed_paths = ctx.removed
    with tempfile.TemporaryDirectory() as tmp:
        staging = Path(tmp)
        for name in sorted(owned | set(entries) if pick is None else pick):
            target = dest / name
            if not exists(target):
                continue
            ours = name in owned or ctx.force
            if not ours and name in entries:
                # A copy the 'base' step left behind is identical to the bundle.
                plain = same_entry(entries[name], target)
                base = stage(name, entries[name], staging / "base", [], None)
                ours = (
                    plain
                    or same_entry(base, target)
                    or same_entry(stage(name, entries[name], staging, ctx.rewrites, ctx.pattern), target)
                )
            if ours:
                if ctx.dry_run:
                    print(f"[dry-run] would remove {target}")
                else:
                    delete_entry(target)
                removed_paths.add(target)
                removed += 1
            else:
                print(f"[!!]  kept {target}: not installed by ycc (re-run with --force to remove it)")
    if ctx.dry_run:
        if dest != ctx.home and all(child in removed_paths for child in dest.iterdir()):
            removed_paths.add(dest)
            print(f"[dry-run] would remove empty directory {dest}")
        return 0
    ctx.state[key] = left
    print(f"[ok]  removed {removed} entr{'y' if removed == 1 else 'ies'} from {dest}")
    if dest != ctx.home and not any(dest.iterdir()):
        dest.rmdir()
        print(f"[ok]  removed empty directory {dest}")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("action", choices=("install", "remove", "list", "closure"))
    parser.add_argument("--target", required=True, choices=sorted({t for t, _ in SPECS}))
    parser.add_argument("--slice", choices=SLICES, help="Required except for 'closure'")
    parser.add_argument("--force", action="store_true")
    parser.add_argument("--entries", help="Comma-separated names to install or remove (see 'list'); helpers follow")
    parser.add_argument("--dry-run", action="store_true", help="preview installs or removals without writing")
    parser.add_argument("--skills", help="closure: comma-separated selected skills (agents target only)")
    args = parser.parse_args(argv)

    if args.action == "closure":
        if args.slice is not None:
            parser.error("--slice does not apply to 'closure'")
        if args.target != "agents" or args.skills is None:
            parser.error("'closure' takes --target agents --skills <names>")
        return print_closure(args, REPO_ROOT, SPECS, shipped_entries, Path.home(), load_state(state_path()))
    if args.skills is not None:
        parser.error("--skills applies to 'closure' only; use --entries")
    if args.slice is None:
        parser.error("the following arguments are required: --slice")
    if args.action == "list":
        return print_selectable(args, SPECS, shipped_entries)
    install = args.action == "install"
    units = SPECS.get((args.target, args.slice))
    if units is None:
        print(f"[err] target '{args.target}' has no '{args.slice}' slice", file=sys.stderr)
        return 1
    home = Path.home()
    path = state_path()
    ctx = Context(
        home,
        args.force,
        rewrites_for(args.target, home),
        namespace_pattern(args.target),
        load_state(path),
        args.dry_run,
    )
    if (plan := plan_run(args, units, shipped_entries, home, ctx.state)) is None:
        return 1
    run = install_unit if install else remove_unit
    conflicts = 0
    try:
        for unit, pick in plan:
            conflicts += run(unit, ctx, pick)
    finally:
        if not args.dry_run:
            save_state(path, ctx.state)
    print_dependency_warnings(args, conflicts, REPO_ROOT, SPECS, ctx)
    return 1 if conflicts else 0


if __name__ == "__main__":
    sys.exit(main())
