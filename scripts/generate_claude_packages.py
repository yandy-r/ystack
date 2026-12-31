#!/usr/bin/env python3
"""Generate hidden Claude-native add-on packages from the package model."""

from __future__ import annotations

import argparse
import json
import stat
import sys
from collections.abc import Iterable
from pathlib import Path
from typing import Any

from generate_package_common import Payload, json_payload, native_entries
from generate_package_common import guard_managed_paths as guard_paths
from generate_package_common import native_version as shared_version
from generate_package_common import read_json as read_json
from generate_package_common import write_payloads as write_inventory
from package_model import Package, PackageModel, RuntimePackage, load_package_model

REPO_ROOT = Path(__file__).resolve().parent.parent
OUTPUT_ROOT = Path("packages/claude")
SOURCE_PLUGIN_PATH = Path("ycc/.claude-plugin/plugin.json")
SOURCE_MCP_PATH = Path("mcp-configs/mcp.json")
SOURCE_HOOK_PATH = Path("ycc/settings/hooks/worktree-create.sh")
PLUGIN_HOOK_COMMAND = 'bash "${CLAUDE_PLUGIN_ROOT}/hooks/worktree-create.sh"'
# The ycc-hooks registrations: ycc ships only the WorktreeCreate hook.
HOOK_REGISTRATIONS: dict[str, Any] = {
    "WorktreeCreate": [{"hooks": [{"type": "command", "command": PLUGIN_HOOK_COMMAND}]}],
}
NATIVE_COMPONENTS = {frozenset({"mcp"}), frozenset({"hooks"}), frozenset()}


def claude_runtime(package: Package) -> RuntimePackage | None:
    return next((entry for entry in package.runtimes if entry.runtime == "claude"), None)


def package_root(package: Package) -> Path:
    if Path(package.key).name != package.key or package.key in {".", ".."}:
        raise ValueError(f"unsafe native Claude package name: {package.key}")
    return OUTPUT_ROOT / package.key


def native_package_roots(packages: Iterable[Package]) -> tuple[Path, ...]:
    return tuple(
        package_root(package) for package, _ in native_entries((p for p in packages if p.key != "ycc"), claude_runtime)
    )


def native_packages(packages: Iterable[Package]) -> tuple[Package, ...]:
    """Select included/native add-ons independently of catalog visibility."""
    selected: list[Package] = []
    for package, runtime in native_entries((p for p in packages if p.key != "ycc"), claude_runtime):
        if runtime.status != "included":
            continue
        if frozenset(runtime.components) not in NATIVE_COMPONENTS or (not runtime.components and not runtime.requires):
            raise ValueError(f"unsupported included native Claude components for {package.key}: {runtime.components}")
        package_root(package)
        selected.append(package)
    return tuple(selected)


def native_version(model: PackageModel) -> str:
    return shared_version(model, REPO_ROOT)


def hook_payloads() -> dict[Path, Payload]:
    """The ycc-hooks registration file and the hook script it runs, copied with its mode."""
    source = REPO_ROOT / SOURCE_HOOK_PATH
    script = Payload(source.read_bytes(), bool(source.stat().st_mode & stat.S_IXUSR))
    return {
        Path("hooks/hooks.json"): json_payload({"hooks": HOOK_REGISTRATIONS}),
        Path("hooks/worktree-create.sh"): script,
    }


def native_payloads(model: PackageModel, packages: Iterable[Package]) -> dict[Path, Payload]:
    """Resolve every source and metadata value before any destination mutation."""
    version = native_version(model)
    source = read_json(REPO_ROOT / SOURCE_PLUGIN_PATH)
    author = source.get("author") if isinstance(source, dict) else None
    if not isinstance(author, dict) or not isinstance(author.get("name"), str) or not author["name"].strip():
        raise ValueError(f"{SOURCE_PLUGIN_PATH}: missing author name")
    output: dict[Path, Payload] = {}
    for package in packages:
        runtime = claude_runtime(package)
        assert runtime is not None
        root = package_root(package)
        manifest = {"name": package.key, "version": version, "description": package.description, "author": author}
        if runtime.requires:
            manifest["dependencies"] = list(runtime.requires)
        output[root / ".claude-plugin/plugin.json"] = json_payload(manifest)
        if runtime.components == ("mcp",):
            content = (REPO_ROOT / SOURCE_MCP_PATH).read_bytes()
            config = json.loads(content)
            if not isinstance(config, dict) or not isinstance(config.get("mcpServers"), dict):
                raise ValueError(f"{SOURCE_MCP_PATH}: missing mcpServers object")
            output[root / ".mcp.json"] = Payload(content)
        elif runtime.components == ("hooks",):
            output.update((root / rel, payload) for rel, payload in hook_payloads().items())
    return output


def guard_managed_paths(dest_root: Path, inventory: Iterable[Path], owned_roots: Iterable[Path]) -> None:
    guard_paths(dest_root, inventory, owned_roots)


def native_owned_files(dest_root: Path, roots: Iterable[Path]) -> set[Path]:
    files: set[Path] = set()
    for rel in roots:
        root = dest_root / rel
        if root.is_file():
            files.add(rel)
        files.update(path.relative_to(dest_root) for path in root.rglob("*") if path.is_file())
    return files


def native_extras(dest_root: Path, inventory: set[Path], roots: Iterable[Path]) -> set[Path]:
    extras = native_owned_files(dest_root, roots) - inventory
    for rel in roots:
        root = dest_root / rel
        if root.exists() and not any(rel in path.parents for path in inventory):
            extras.add(rel)
        for directory in root.rglob("*"):
            relative = directory.relative_to(dest_root)
            if directory.is_dir() and not any(relative in path.parents for path in inventory):
                extras.add(relative)
    return extras


def prune_native_output(dest_root: Path, inventory: set[Path], roots: tuple[Path, ...]) -> None:
    for rel in sorted(native_owned_files(dest_root, roots) - inventory):
        (dest_root / rel).unlink()
    for rel in roots:
        root = dest_root / rel
        for path in sorted(root.rglob("*"), key=lambda path: len(path.parts), reverse=True):
            if path.is_dir() and not any(path.iterdir()):
                path.rmdir()
        if root.is_dir() and not any(root.iterdir()) and not any(rel in path.parents for path in inventory):
            root.rmdir()


def write_all(dest_root: Path, dry_run: bool = False) -> set[Path]:
    model = load_package_model()
    roots = native_package_roots(model.packages)
    output = native_payloads(model, native_packages(model.packages))
    inventory = set(output)
    guard_managed_paths(dest_root, inventory, roots)
    return write_inventory(
        dest_root, output, roots, dry_run, native_extras=native_extras, prune_native_output=prune_native_output
    )


def run_check(repo_root: Path | None = None) -> int:
    dest_root = REPO_ROOT if repo_root is None else repo_root
    model = load_package_model()
    roots = native_package_roots(model.packages)
    output = native_payloads(model, native_packages(model.packages))
    inventory = set(output)
    guard_managed_paths(dest_root, inventory, roots)
    diffs: list[str] = []
    for rel, payload in sorted(output.items()):
        path = dest_root / rel
        if not path.is_file():
            diffs.append(f"missing file: {rel}")
            continue
        if path.read_bytes() != payload.content:
            diffs.append(f"drift: {rel}")
        if bool(path.stat().st_mode & stat.S_IXUSR) != payload.executable:
            diffs.append(f"executable-bit drift: {rel}")
    diffs.extend(f"extra in output: {rel}" for rel in sorted(native_extras(dest_root, inventory, roots)))
    if diffs:
        print("Claude native packages are out of date. Run: ./scripts/generate-claude-packages.sh", file=sys.stderr)
        for diff in diffs:
            print(f"  {diff}", file=sys.stderr)
        return 1
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--check", action="store_true", help="Exit 1 if generated output drifts")
    modes.add_argument("--dry-run", action="store_true", help="Print what would be written without mutation")
    args = parser.parse_args(argv)
    try:
        if args.check:
            return run_check()
        write_all(REPO_ROOT, args.dry_run)
        if not args.dry_run:
            print(f"Wrote Claude native packages under {OUTPUT_ROOT}")
        return 0
    except (OSError, ValueError, RuntimeError) as exc:
        print(f"generate_claude_packages: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
