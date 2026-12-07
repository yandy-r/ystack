#!/usr/bin/env python3
"""Install, sync and remove the ycc Google Antigravity plugins.

Antigravity (the App, the IDE and the ``agy`` CLI) loads global plugins from
``~/.gemini/config/plugins/<name>/``. This helper delivers the generated
``packages/antigravity/<name>`` plugins there:

- with ``agy`` on PATH: ``agy plugin uninstall <name>`` (only a ycc-owned
  install), then ``agy plugin install <abs path>``. agy stages a read-only copy
  and updates its own registries.
- without ``agy`` (App/IDE-only machines, or ``--no-agy``): an owned copy is
  placed directly in the plugins folder, which Antigravity also discovers.

Ownership lives in ``~/.config/ycc/antigravity-install.json``: per plugin, the
method used and a content digest of what ycc placed. A plugin folder ycc did not
install (or one edited since) is never replaced or removed without ``--force``;
an identical copy is adopted. ``--dry-run`` prints the plan and changes nothing.

Exit codes: 0 success, 1 a refused or failed package (others still processed
before exiting), 2 usage error.
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
from collections.abc import Sequence
from dataclasses import dataclass
from functools import partial
from pathlib import Path
from typing import Any

from owned_tree import build_parser, check_manifest, load_state, ownership, remove_tree, run_each, tree_digest
from owned_tree import parse_packages as parse_owned_packages
from owned_tree import place_copy as place_owned_copy
from owned_tree import relocate_tree as relocate_text

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_SOURCE = REPO_ROOT / "packages/antigravity"
PACKAGES = ("ycc", "ycc-mcp", "ycc-rules")
STATE_VERSION = 1


def config_dir() -> Path:
    """The Antigravity global config folder (``YCC_ANTIGRAVITY_CONFIG_DIR`` overrides)."""
    override = os.environ.get("YCC_ANTIGRAVITY_CONFIG_DIR")
    return Path(override) if override else Path.home() / ".gemini/config"


def plugins_dir() -> Path:
    return config_dir() / "plugins"


# The generated plugins reach their helpers through these spellings of the default
# plugins folder (see generate_antigravity_packages.py).
DEFAULT_PLUGIN_PREFIXES = ("${HOME}/.gemini/config/plugins/", "~/.gemini/config/plugins/")


def relocated() -> bool:
    """True when ``YCC_ANTIGRAVITY_CONFIG_DIR`` moves the plugins off the default folder."""
    return config_dir().expanduser().resolve() != (Path.home() / ".gemini/config").resolve()


def relocate_tree(root: Path, plugins: Path) -> None:
    """Point the default plugin-folder references in ``root``'s text files at ``plugins``."""
    relocate_text(root, DEFAULT_PLUGIN_PREFIXES, f"{plugins.expanduser().resolve()}/")


def state_path() -> Path:
    return Path.home() / ".config/ycc/antigravity-install.json"


def place_copy(src: Path, dest: Path) -> None:
    """Copy ``src`` to ``dest`` through a sibling temp dir, replacing ``dest`` last."""
    place_owned_copy(src, dest, (lambda staged: relocate_tree(staged, dest.parent)) if relocated() else None)


@dataclass
class Context:
    source: Path
    dry_run: bool
    force: bool
    agy: str | None

    def run_agy(self, *args: str) -> None:
        assert self.agy is not None
        command = [self.agy, "plugin", *args]
        if self.dry_run:
            print(f"[dry-run] would run: {' '.join(command)}")
            return
        result = subprocess.run(command, check=False)
        if result.returncode != 0:
            raise RuntimeError(f"{' '.join(command)} exited {result.returncode}")


def resolve_agy(no_agy: bool) -> str | None:
    if no_agy:
        return None
    return os.environ.get("YCC_ANTIGRAVITY_AGY") or shutil.which("agy")


def source_package(source: Path, name: str) -> Path:
    root = source / name
    check_manifest(root / "plugin.json", name, "missing or malformed")
    return root


def install_one(ctx: Context, state: dict[str, Any], name: str) -> None:
    src = source_package(ctx.source, name)
    dest = plugins_dir() / name
    src_digest = tree_digest(src)
    owned, problem = ownership(state, name, dest, src_digest, "installed")
    if problem and not ctx.force:
        raise RuntimeError(f"refusing to replace {name}: {problem} (re-run with --force)")
    record = state["packages"].get(name)
    # Up to date: the source is unchanged since ycc installed it and the installed
    # folder is still what ycc recorded (agy may add its own files to the copy).
    current = tree_digest(dest)
    if (
        record is not None
        and current is not None
        and record.get("source_digest") == src_digest
        and record.get("digest") == current
    ):
        print(f"[ok]  antigravity: {name} is up to date ({dest})")
        return
    if ctx.agy:
        if dest.exists() and (record or {}).get("method") == "agy":
            ctx.run_agy("uninstall", name)
        elif dest.exists() and not ctx.dry_run:
            remove_tree(dest)  # owned copy (or --force): make room for agy's staged copy
        elif dest.exists():
            print(f"[dry-run] would remove {dest}")
        ctx.run_agy("install", str(src.resolve()))
        method = "agy"
    else:
        if ctx.dry_run:
            print(f"[dry-run] would copy {src} -> {dest}")
        else:
            place_copy(src, dest)
        method = "copy"
    if ctx.dry_run:
        return
    state["packages"][name] = {
        "method": method,
        "digest": tree_digest(dest),
        "source": str(src.resolve()),
        "source_digest": src_digest,
    }
    print(f"[ok]  antigravity: installed {name} ({method}) -> {dest}")


def remove_one(ctx: Context, state: dict[str, Any], name: str) -> None:
    dest = plugins_dir() / name
    record = state["packages"].get(name)
    src_digest = tree_digest(ctx.source / name)
    owned, problem = ownership(state, name, dest, src_digest, "installed")
    if not dest.exists() and record is None:
        print(f"[ok]  antigravity: {name} is not installed; nothing to remove")
        return
    if (not owned or problem) and not ctx.force:
        reason = problem or f"{dest} was not installed by ycc"
        print(f"[!!]  antigravity: kept {name}: {reason} (re-run with --force to remove it)")
        return
    via_agy = bool(ctx.agy) and (record or {}).get("method") == "agy"
    if via_agy:
        ctx.run_agy("uninstall", name)
    if ctx.dry_run:
        if dest.exists() and not via_agy:
            print(f"[dry-run] would remove {dest}")
        return
    if dest.exists():
        remove_tree(dest)  # an owned copy, or whatever agy left behind
    state["packages"].pop(name, None)
    print(f"[ok]  antigravity: removed {name}")


def parse_packages(value: str | None) -> tuple[str, ...]:
    return parse_owned_packages(value, PACKAGES, "antigravity")


def run(action: str, ctx: Context, names: Sequence[str]) -> int:
    if action == "install" and ctx.agy and relocated():
        # agy installs into its own config folder and keeps the generated default paths.
        print(
            f"[err] antigravity: YCC_ANTIGRAVITY_CONFIG_DIR={config_dir()} needs the copy route;"
            " agy installs into its own folder (unset it, or pass --no-agy)",
            file=sys.stderr,
        )
        return 1
    state = load_state(state_path(), STATE_VERSION, "antigravity")
    route = f"agy plugin ({ctx.agy})" if ctx.agy else f"owned copy in {plugins_dir()}"
    print(f"antigravity: {action} via {route}")
    step = install_one if action == "install" else remove_one
    return run_each("antigravity", state_path(), state, names, partial(step, ctx, state), ctx.dry_run)


def main(argv: Sequence[str] | None = None) -> int:
    parser, commands = build_parser(__doc__, PACKAGES, DEFAULT_SOURCE)
    for action in ("install", "remove"):
        commands[action].add_argument(
            "--no-agy", action="store_true", help="place owned copies even when agy is on PATH"
        )
    args = parser.parse_args(argv)
    if args.action == "owned":
        recorded = load_state(state_path(), STATE_VERSION, "antigravity")["packages"]
        return 0 if all(name in recorded for name in parse_packages(args.packages)) else 1
    ctx = Context(source=args.source, dry_run=args.dry_run, force=args.force, agy=resolve_agy(args.no_agy))
    return run(args.action, ctx, parse_packages(args.packages))


if __name__ == "__main__":
    sys.exit(main())
