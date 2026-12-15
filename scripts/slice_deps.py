"""``ycc:<name>`` skill dependencies of selected skills for install_slices.py.

Only the agents target's skills slice takes a selection, so dependencies are
skills on that target. After a selective install, the canonical sources of the
selected skills are scanned for ``ycc:<name>`` references so missing skills
can be reported (warn only).

``closure`` (``install_slices.py closure``, behind ``install.sh --with-deps``)
walks the same references from a selection and names the skills to add to it.
"""

from __future__ import annotations

import argparse
import re
from collections.abc import Callable, Iterable, Mapping, Sequence
from pathlib import Path

from slice_selection import ContextLike, U, parse_entries, selectable

TARGET = "agents"
SLICE = "skills"


def print_dependency_warnings(
    args: argparse.Namespace,
    conflicts: int,
    repo_root: Path,
    specs: Mapping[tuple[str, str], Sequence[U]],
    ctx: ContextLike,
) -> None:
    """After a clean selective install of the agents target's skills, print its dependency warnings."""
    if conflicts or args.action != "install" or args.entries is None or (args.target, args.slice) != (TARGET, SLICE):
        return
    avail = Availability(ctx.home, ctx.state, specs[(TARGET, SLICE)][0].dest)
    for line in dependency_warnings(repo_root, avail, parse_entries(args.entries)):
        print(line)


class References:
    """``ycc:<name>`` references to skills in the canonical ycc skill sources."""

    def __init__(self, repo_root: Path) -> None:
        self.root = repo_root / "ycc" / "skills"
        found = (p.name for p in self.root.iterdir() if not p.name.startswith((".", "_"))) if self.root.is_dir() else ()
        names = frozenset(found)
        alternation = "|".join(sorted(map(re.escape, names), key=len, reverse=True)) or "(?!)"
        self.pattern = re.compile(rf"(?<![A-Za-z0-9_-])/?ycc:({alternation})(?![A-Za-z0-9_-])")
        self._cache: dict[str, frozenset[str]] = {}

    def of(self, name: str) -> frozenset[str]:
        """Skills ``name`` references. A skill naming itself means the agent of that name, never a dependency."""
        if name not in self._cache:
            src = self.root / name
            files = sorted(p for p in src.rglob("*") if p.is_file()) if src.is_dir() else []
            refs: set[str] = set()
            for path in files:
                try:
                    text = path.read_text(encoding="utf-8")
                except (UnicodeDecodeError, OSError):
                    continue
                refs.update(m.group(1) for m in self.pattern.finditer(text))
            refs.discard(name)
            self._cache[name] = frozenset(refs)
        return self._cache[name]


class Availability:
    """Whether a skill is in the agents target's skills directory (recorded by ycc or present)."""

    def __init__(self, home: Path, state: Mapping[str, list[str]], dest: str) -> None:
        self.dest = home / dest
        self.recorded = frozenset(state.get(str(self.dest), []))

    def has(self, name: str) -> bool:
        return name in self.recorded or (self.dest / name).exists()

    def owned(self, name: str) -> bool:
        """True when ycc recorded the skill in installed-units.json for this destination."""
        return name in self.recorded


def dependency_warnings(repo_root: Path, avail: Availability, selected: Iterable[str]) -> list[str]:
    """Warn lines for skills the selected skills reference that are missing on the agents target."""
    refs = References(repo_root)
    missing: dict[str, set[str]] = {}
    for name in sorted(set(selected)):
        for ref in sorted(refs.of(name)):
            if not avail.has(ref):
                missing.setdefault(ref, set()).add(name)
    return [
        f"[!!]  {TARGET}: skill '{ref}' is referenced by {', '.join(sorted(referrers))}"
        f" but not installed — add it: ycc sync --target {TARGET} --intent skills --skills {ref}"
        for ref, referrers in sorted(missing.items())
    ]


def closure(repo_root: Path, avail: Availability, seeds: Iterable[str], shipped: Iterable[str]) -> list[str]:
    """Skills to add to ``seeds`` so their ``ycc:<name>`` references resolve on the agents target.

    Names the target does not ship (``shipped``) are ignored. A reachable skill
    is added when it is not available from elsewhere, or when ycc owns it (so
    a sync refreshes it). A skill available from elsewhere is not added, but
    its own references are still walked.
    """
    ships = frozenset(shipped)
    chosen = {n for n in seeds if n in ships}
    added: set[str] = set()
    refs = References(repo_root)
    queue = sorted(chosen)
    visited = set(queue)
    while queue:
        for ref in sorted(refs.of(queue.pop())):
            if ref in visited:
                continue
            elsewhere = avail.has(ref) and not avail.owned(ref)
            if not elsewhere:
                if ref not in ships:
                    continue
                added.add(ref)
            visited.add(ref)
            queue.append(ref)
    return sorted(added)


def print_closure(
    args: argparse.Namespace,
    repo_root: Path,
    specs: Mapping[tuple[str, str], Sequence[U]],
    entries_of: Callable[[U], Mapping[str, Path]],
    home: Path,
    state: Mapping[str, list[str]],
) -> int:
    """``closure``: print the skills to add, comma-separated, on one line."""
    unit = specs[(TARGET, SLICE)][0]
    avail = Availability(home, state, unit.dest)
    print(",".join(closure(repo_root, avail, parse_entries(args.skills), selectable(entries_of(unit)))))
    return 0
