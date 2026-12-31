"""Shared native package selection, payload encoding and output checks."""

from __future__ import annotations

import json
import os
import stat
from collections.abc import Callable, Iterable, Iterator
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from package_model import Package, PackageModel, RuntimePackage


def native_entries(
    packages: Iterable[Package], runtime_for: Callable[[Package], RuntimePackage | None]
) -> Iterator[tuple[Package, RuntimePackage]]:
    for package in packages:
        runtime = runtime_for(package)
        if runtime is not None and runtime.mechanism == "native":
            yield package, runtime


@dataclass(frozen=True)
class Payload:
    content: bytes
    executable: bool = False
    # Staged components can require an exact mode, e.g. an OMP helper with 0700.
    mode: int | None = None

    @property
    def permissions(self) -> int:
        return self.mode if self.mode is not None else (0o755 if self.executable else 0o644)


def read_json(path: Path) -> Any:
    return json.loads(path.read_text(encoding="utf-8"))


def json_payload(value: Any) -> Payload:
    return Payload((json.dumps(value, indent=2, ensure_ascii=False) + "\n").encode("utf-8"))


def native_version(model: PackageModel, repo_root: Path) -> str:
    source = read_json(repo_root / model.version_source)
    version = source.get("version") if isinstance(source, dict) else None
    if not isinstance(version, str) or not version.strip():
        raise ValueError(f"{model.version_source}: missing nonempty version")
    return version


def guard_managed_paths(
    dest_root: Path, inventory: Iterable[Path], owned_roots: Iterable[Path], *, allow_stale_root_files: bool = False
) -> None:
    """Reject managed symlinks and file/directory conflicts before writing."""
    if dest_root.is_symlink() or (dest_root.exists() and not dest_root.is_dir()):
        raise ValueError(f"output root must be a non-symlink directory: {dest_root}")
    files = set(inventory)
    roots = tuple(owned_roots)
    for rel in (*roots, *files):
        for depth in range(1, len(rel.parts) + 1):
            prefix = Path(*rel.parts[:depth])
            path = dest_root / prefix
            if path.is_symlink():
                raise ValueError(f"managed-path symlink is not allowed: {prefix}")
            if prefix != rel and path.exists() and not path.is_dir():
                raise ValueError(f"managed parent is not a directory: {prefix}")
        if rel in files and (dest_root / rel).exists() and not (dest_root / rel).is_file():
            raise ValueError(f"managed output is not a regular file: {rel}")
        path = dest_root / rel
        if rel in roots and path.exists() and not path.is_dir():
            if allow_stale_root_files and path.is_file() and not any(rel in file.parents for file in files):
                continue
            raise ValueError(f"managed package root is not a directory: {rel}")
    for rel in roots:
        path = dest_root / rel
        if path.is_dir():
            for directory, dirs, filenames in os.walk(path, followlinks=False):
                for name in dirs + filenames:
                    candidate = Path(directory) / name
                    if candidate.is_symlink():
                        raise ValueError(f"managed-path symlink is not allowed: {candidate.relative_to(dest_root)}")


def extra_paths(
    dest_root: Path, inventory: set[Path], roots: tuple[Path, ...], owned_files: tuple[Path, ...]
) -> set[Path]:
    """Only traverse owned trees. A standalone catalog never owns its siblings."""
    parents = {parent for rel in inventory for parent in rel.parents}
    extras = {rel for rel in owned_files if rel not in inventory and (dest_root / rel).is_file()}
    for rel in roots:
        root = dest_root / rel
        if root.exists() and rel not in parents:
            extras.add(rel)
        for path in root.rglob("*"):
            relative = path.relative_to(dest_root)
            if relative not in inventory and relative not in parents and (path.is_file() or path.is_dir()):
                extras.add(relative)
    return extras


def prune(dest_root: Path, extras: set[Path]) -> None:
    """Remove stale files before their now-empty parent directories."""
    for rel in sorted(extras, key=lambda path: len(path.parts), reverse=True):
        path = dest_root / rel
        if path.is_file():
            path.unlink()
        elif path.is_dir() and not any(path.iterdir()):
            path.rmdir()


@dataclass(frozen=True)
class PackageOutput:
    """Target-specific ownership and mode rules shared by write, dry-run and check."""

    owned_files: tuple[Path, ...] = ()
    extra_roots: tuple[Path, ...] = ()
    execute_mask: int = stat.S_IXUSR
    allow_stale_root_files: bool = False

    def _preflight(self, dest_root: Path, inventory: set[Path], roots: tuple[Path, ...]) -> set[Path]:
        roots += self.extra_roots
        guard_managed_paths(
            dest_root, (*inventory, *self.owned_files), roots, allow_stale_root_files=self.allow_stale_root_files
        )
        return extra_paths(dest_root, inventory, roots, self.owned_files)

    def write_payloads(
        self, dest_root: Path, output: dict[Path, Payload], roots: tuple[Path, ...], dry_run: bool
    ) -> set[Path]:
        inventory = set(output)
        extras = self._preflight(dest_root, inventory, roots)
        if dry_run:
            for rel in sorted(output):
                print(f"Would write {rel}")
            for rel in sorted(extras):
                print(f"Would remove {rel}")
            return inventory
        for rel, payload in sorted(output.items()):
            path = dest_root / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            if not path.exists() or path.read_bytes() != payload.content:
                path.write_bytes(payload.content)
            path.chmod(payload.permissions)
        prune(dest_root, extras)
        return inventory

    def check_payloads(self, dest_root: Path, output: dict[Path, Payload], roots: tuple[Path, ...]) -> list[str]:
        extras = self._preflight(dest_root, set(output), roots)
        diffs: list[str] = []
        for rel, payload in sorted(output.items()):
            path = dest_root / rel
            if not path.is_file():
                diffs.append(f"missing file: {rel}")
                continue
            if path.read_bytes() != payload.content:
                diffs.append(f"drift: {rel}")
            if (path.stat().st_mode ^ payload.permissions) & self.execute_mask:
                diffs.append(f"executable-bit drift: {rel}")
        diffs.extend(f"extra in output: {rel}" for rel in sorted(extras))
        return diffs
