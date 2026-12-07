#!/usr/bin/env python3
"""Seed old standalone Claude, Codex and Cursor slice copies for the OMP coexistence harness.

The installer ships native packages for these runtimes and no longer copies
ycc skills, agents or commands into ``~/.claude``, ``~/.codex`` or ``~/.cursor``.
Upgraded machines may still have those copies, recorded in ``installed-units.json``.
OMP reads them with ``enabledProviders ["*"]``, so the harness seeds them and
their ledger rows. Runs inside the harness sandbox, so ``$HOME`` and the ledger
location come from that environment. Usage: ``seed_slice_copies.py <repo-root>``.
"""

from __future__ import annotations

import shutil
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))

import install_slices  # noqa: E402  (path set above)

# (repo-relative source directory, destination relative to $HOME, extra {name: repo-relative source}).
COPIES: tuple[tuple[str, str, dict[str, str]], ...] = (
    ("ycc/skills", ".claude/skills", {}),
    ("ycc/agents", ".claude/agents", {}),
    (".codex-plugin/ycc/skills", ".codex/skills", {"_shared": ".codex-plugin/ycc/shared"}),
    (".codex-plugin/agents", ".codex/agents", {}),
    ("packages/cursor/ycc/skills", ".cursor/skills", {}),
    ("packages/cursor/ycc/agents", ".cursor/agents", {}),
    ("packages/cursor/ycc/commands", ".cursor/commands", {}),
)


def copy_entry(src: Path, dest: Path) -> None:
    if src.is_dir():
        shutil.copytree(src, dest, symlinks=True)
    else:
        shutil.copy2(src, dest)


def main() -> int:
    if len(sys.argv) != 2 or not Path(sys.argv[1]).is_dir():
        print("usage: seed_slice_copies.py <repo-root>", file=sys.stderr)
        return 1
    repo = Path(sys.argv[1])
    ledger_path = install_slices.state_path()
    ledger = install_slices.load_state(ledger_path)
    for src_rel, dest_rel, extra in COPIES:
        dest = Path.home() / dest_rel
        dest.mkdir(parents=True, exist_ok=True)
        entries = {p.name: p for p in sorted((repo / src_rel).iterdir()) if not p.name.startswith(".")}
        entries.update({name: repo / rel for name, rel in extra.items()})
        for name, src in entries.items():
            copy_entry(src, dest / name)
        ledger[str(dest)] = sorted(set(ledger.get(str(dest), [])) | set(entries))
    install_slices.save_state(ledger_path, ledger)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
