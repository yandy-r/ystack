"""Shared native package selection, payload encoding and output checks."""

from __future__ import annotations

import json
import os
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
    dest_root: Path, inventory: Iterable[Path], owned_roots: Iterable[Path], *, scan_extra: Iterable[Path] = ()
) -> None:
    """Reject managed symlinks and file/directory conflicts before writing."""
    if dest_root.is_symlink() or (dest_root.exists() and not dest_root.is_dir()):
        raise ValueError(f"output root must be a non-symlink directory: {dest_root}")
    files = set(inventory)
    roots = tuple(owned_roots)
    for rel in (*files, *roots):
        for depth in range(1, len(rel.parts) + 1):
            prefix = Path(*rel.parts[:depth])
            path = dest_root / prefix
            if path.is_symlink():
                raise ValueError(f"managed-path symlink is not allowed: {prefix}")
            if prefix != rel and path.exists() and not path.is_dir():
                raise ValueError(f"managed parent is not a directory: {prefix}")
        if rel in files and (dest_root / rel).exists() and not (dest_root / rel).is_file():
            raise ValueError(f"managed output is not a regular file: {rel}")
    for rel in (*roots, *scan_extra):
        path = dest_root / rel
        if path.exists() and not path.is_dir():
            raise ValueError(f"managed root is not a directory: {rel}")
        if path.is_dir():
            for directory, dirs, filenames in os.walk(path, followlinks=False):
                for name in dirs + filenames:
                    candidate = Path(directory) / name
                    if candidate.is_symlink():
                        raise ValueError(f"managed-path symlink is not allowed: {candidate.relative_to(dest_root)}")


def write_payloads(
    dest_root: Path,
    output: dict[Path, Payload],
    roots: tuple[Path, ...],
    dry_run: bool,
    *,
    native_extras: Callable[[Path, set[Path], tuple[Path, ...]], set[Path]],
    prune_native_output: Callable[[Path, set[Path], tuple[Path, ...]], None],
) -> set[Path]:
    """Write a preflighted inventory, preserving the target's pruning policy."""
    inventory = set(output)
    if dry_run:
        for rel in sorted(output):
            print(f"Would write {rel}")
        for rel in sorted(native_extras(dest_root, inventory, roots)):
            print(f"Would remove {rel}")
        return inventory
    for rel, payload in sorted(output.items()):
        path = dest_root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        if not path.exists() or path.read_bytes() != payload.content:
            path.write_bytes(payload.content)
        path.chmod(0o755 if payload.executable else 0o644)
    prune_native_output(dest_root, inventory, roots)
    return inventory
