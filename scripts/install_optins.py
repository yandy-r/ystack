#!/usr/bin/env python3
"""Record which optional ycc components (``mcp``, ``hooks``) a user opted into, per target.

``install.sh`` installs only the base package by default. The MCP and hooks
packages are opt-in (``--mcp``, ``--hooks``, ``--all``, ``--intent mcp``). Older
installers bundled the MCP package into the base step on some targets, so a
base-only run retires an MCP package ycc owns unless this ledger says the user
asked for it. The ledger lives in ``~/.config/ycc/install-optins.json``::

    {"version": 1, "targets": {"opencode": ["mcp"], "omp@/path/to/project": ["mcp"]}}

A project-scope install is keyed ``omp@<project root>`` (omp) or ``muse@project`` (muse);
a named omp profile adds ``:<profile>`` (``omp:work``, ``omp:work@<project root>``).

Commands: ``has`` (exit 0 when recorded, 1 when not), ``record`` and ``drop``.
``--dry-run`` reports a change without writing. Exit 2 on usage or I/O errors.
"""

from __future__ import annotations

import argparse
import contextlib
import fcntl
import json
import sys
from collections.abc import Iterator
from pathlib import Path
from typing import Any

from managed_config_io import atomic_write

COMPONENTS = ("mcp", "hooks")
STATE_VERSION = 1


def state_path() -> Path:
    return Path.home() / ".config/ycc/install-optins.json"


def load_state() -> dict[str, Any]:
    path = state_path()
    try:
        state = json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return {"version": STATE_VERSION, "targets": {}}
    if not isinstance(state, dict) or not isinstance(state.get("targets", {}), dict):
        raise ValueError(f"{path}: expected a JSON object with a 'targets' object")
    for target, values in state.get("targets", {}).items():
        # A malformed entry must not read as "not opted in" (which lets retirement remove MCP).
        if not isinstance(values, list) or not all(isinstance(value, str) for value in values):
            raise ValueError(f"{path}: targets.{target} must be a list of component names")
    state.setdefault("version", STATE_VERSION)
    state.setdefault("targets", {})
    return state


def recorded(state: dict[str, Any], target: str) -> list[str]:
    values = state["targets"].get(target, [])
    return [value for value in values if isinstance(value, str)] if isinstance(values, list) else []


def has(target: str, component: str) -> bool:
    return component in recorded(load_state(), target)


@contextlib.contextmanager
def ledger_lock() -> Iterator[None]:
    """Serialize read-modify-write updates across concurrent installer runs."""
    lock = state_path().with_name(state_path().name + ".lock")
    lock.parent.mkdir(parents=True, exist_ok=True)
    with lock.open("a") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(handle, fcntl.LOCK_UN)


def update(target: str, component: str, *, add: bool, dry_run: bool) -> None:
    if dry_run:
        _update(target, component, add=add, dry_run=True)
        return
    with ledger_lock():
        _update(target, component, add=add, dry_run=False)


def _update(target: str, component: str, *, add: bool, dry_run: bool) -> None:
    state = load_state()
    current = recorded(state, target)
    if (component in current) == add:
        return
    if dry_run:
        verb = "record" if add else "drop"
        print(f"[dry-run] would {verb} the {target} {component} opt-in in {state_path()}")
        return
    updated = [*current, component] if add else [value for value in current if value != component]
    if updated:
        state["targets"][target] = updated
    else:
        state["targets"].pop(target, None)
    if state["targets"]:
        atomic_write(state_path(), json.dumps(state, indent=2, sort_keys=True) + "\n")
    else:
        state_path().unlink(missing_ok=True)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("command", choices=("has", "record", "drop"))
    parser.add_argument("target")
    parser.add_argument("component", choices=COMPONENTS)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args(argv)
    try:
        if args.command == "has":
            return 0 if has(args.target, args.component) else 1
        update(args.target, args.component, add=args.command == "record", dry_run=args.dry_run)
    except (OSError, ValueError) as error:
        print(f"install_optins: {error}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
