#!/usr/bin/env python3
"""Install, sync and remove the ycc Muse Code plugins.

Muse Code registers plugins with its own CLI and caches each install under a
content digest, so the generated skills cannot name a stable plugin root. This
helper therefore keeps a ycc-owned copy of every ``packages/muse/<name>``
package in ``~/.local/share/ycc/muse/<name>`` (the folder the generated skills
point at for their ``ycc-shared`` helpers) and installs Muse's plugin from that
copy:

- install: place or refresh the owned copy, then ``muse plugins install <copy>
  --scope user`` (``--scope project`` for a project install; idempotent) and, unless ``--no-approve``, ``muse plugins
  approve <name>`` so the ycc agents and MCP servers leave Muse's review queue.
- trust (``--scope project`` installs only): Muse's workspace-trust step, run
  after every package installed. Muse saves trust per project root in
  ``$XDG_CONFIG_HOME/muse/trust.json`` and no ``muse`` subcommand writes it.
  Trust lets Muse load the project's own skills and rules, so it needs explicit
  consent: with ``YCC_MUSE_TRUST_PROJECT=1`` the helper records ``{"decision":
  "trusted"}`` for ``--project-root`` (default: the git toplevel of the current
  directory); without it, it only reports the project's trust state and how to
  grant it (Muse's own prompt, or that variable). An existing decision is never
  changed, a malformed file is never rewritten, and remove leaves trust alone.
  ``YCC_MUSE_CONFIG_DIR`` moves Muse's config folder.
- remove: ``muse plugins remove <name>`` (only a ycc-owned install at the
  requested ``--scope``, default user), then delete the owned copy. Muse keeps
  one install per plugin id, so the ownership record's scope is the scope of
  the current registration; a package recorded at another scope is kept.

Ownership lives in ``~/.config/ycc/muse-install.json``: per plugin, a digest of
the owned copy and of its source. A copy ycc did not place (or one edited since)
is never replaced or removed without ``--force``; an identical copy is adopted.
``YCC_MUSE_PACKAGE_DIR`` moves the owned copies (the copies' helper paths are
rewritten to match) and ``YCC_MUSE_BIN`` selects the ``muse`` binary.
``--dry-run`` prints the plan and changes nothing.

Exit codes: 0 success, 1 a refused or failed package (others still processed
before exiting), 2 usage error.
"""

from __future__ import annotations

import argparse
import fcntl
import json
import os
import shutil
import subprocess
import sys
import tempfile
from collections.abc import Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from owned_tree import (
    build_parser,
    check_manifest,
    load_state,
    ownership,
    place_copy,
    relocate_tree,
    remove_tree,
    run_each,
    tree_digest,
)
from owned_tree import parse_packages as parse_owned_packages

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_SOURCE = REPO_ROOT / "packages/muse"
PACKAGES = ("ycc", "ycc-mcp", "ycc-rules")
STATE_VERSION = 1
MANIFESTS = (".claude-plugin/plugin.json", ".muse-plugin/plugin.json")
# The generated skills reach the owned ycc copy through these spellings of the
# default folder (see generate_muse_packages.py INSTALL_ROOT).
DEFAULT_PREFIXES = ("${HOME}/.local/share/ycc/muse/", "~/.local/share/ycc/muse/")


def default_package_dir() -> Path:
    return Path.home() / ".local/share/ycc/muse"


def package_dir() -> Path:
    """Folder of the owned copies (``YCC_MUSE_PACKAGE_DIR`` overrides)."""
    override = os.environ.get("YCC_MUSE_PACKAGE_DIR")
    return Path(override).expanduser() if override else default_package_dir()


def relocated() -> bool:
    return package_dir().resolve() != default_package_dir().resolve()


def state_path() -> Path:
    return Path.home() / ".config/ycc/muse-install.json"


def muse_config_dir() -> Path:
    """Muse's config folder (``YCC_MUSE_CONFIG_DIR``, else ``$XDG_CONFIG_HOME/muse``)."""
    override = os.environ.get("YCC_MUSE_CONFIG_DIR")
    if override:
        return Path(override).expanduser()
    xdg = os.environ.get("XDG_CONFIG_HOME")
    return (Path(xdg) if xdg else Path.home() / ".config") / "muse"


def default_project_root() -> Path:
    """The git toplevel of the current directory, else the directory itself."""
    result = subprocess.run(["git", "rev-parse", "--show-toplevel"], check=False, capture_output=True, text=True)
    top = result.stdout.strip() if result.returncode == 0 else ""
    return Path(top or os.getcwd())


def trust_project(root: Path, dry_run: bool, consent: bool) -> None:
    """Report Muse workspace trust for ``root``; record it only with ``consent``.

    An existing decision is never changed. Raises RuntimeError when ``trust.json``
    is unreadable or not Muse's schema.
    """
    root = root.resolve()
    path = muse_config_dir() / "trust.json"
    if not consent or dry_run:
        _trust_project(root, path, dry_run, consent)
        return
    # Serialize ycc's read-modify-write of the trust store (Muse's own writes take no lock).
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path.with_name(f".{path.name}.lock"), "w", encoding="utf-8") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        _trust_project(root, path, dry_run, consent)


def _trust_project(root: Path, path: Path, dry_run: bool, consent: bool) -> None:
    data: dict[str, Any] = {"schema_version": 1, "projects": {}}
    if path.exists():
        try:
            loaded = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            raise RuntimeError(f"{path}: cannot read Muse's trust file ({exc}); left unchanged") from exc
        if (
            not isinstance(loaded, dict)
            or loaded.get("schema_version") != 1
            or not isinstance(loaded.get("projects", {}), dict)
        ):
            raise RuntimeError(f"{path}: not a schema_version 1 Muse trust file; left unchanged")
        data = loaded
        data.setdefault("projects", {})
    entry = data["projects"].get(str(root))
    if isinstance(entry, dict) and entry.get("decision"):
        decision = entry["decision"]
        mark = "[ok] " if decision == "trusted" else "[!!] "
        print(f"{mark} muse: workspace {root} is already {decision} in {path}; left unchanged")
        return
    if not consent:
        print(
            f"[..]  muse: workspace {root} is not trusted in Muse; accept Muse's trust prompt there,"
            " or re-run with YCC_MUSE_TRUST_PROJECT=1 to record trust now"
        )
        return
    if dry_run:
        print(f"[dry-run] would trust workspace {root} in {path}")
        return
    data["projects"][str(root)] = {"decision": "trusted"}
    # A unique temp file, so concurrent runs never interleave writes into one.
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(json.dumps(data, indent=2) + "\n")
        os.replace(tmp, path)
    except BaseException:
        Path(tmp).unlink(missing_ok=True)
        raise
    print(f"[ok]  muse: trusted workspace {root} in {path}")


def resolve_muse() -> str | None:
    return os.environ.get("YCC_MUSE_BIN") or shutil.which("muse")


def source_package(source: Path, name: str) -> Path:
    root = source / name
    for rel in MANIFESTS:
        manifest = root / rel
        if manifest.is_file():
            check_manifest(manifest, name, "malformed")
            return root
    raise RuntimeError(f"{root}: no Muse plugin manifest ({' or '.join(MANIFESTS)})")


@dataclass
class Context:
    source: Path
    dry_run: bool
    force: bool
    approve: bool
    muse: str
    scope: str = "user"
    project_root: Path | None = None
    trust: bool = False

    def run_muse(self, *args: str, allow_codes: tuple[str, ...] = ()) -> dict[str, Any]:
        """Run ``muse plugins <args> --json``; tolerate the named error codes."""
        command = [self.muse, "plugins", *args, "--json"]
        if self.dry_run:
            print(f"[dry-run] would run: {' '.join(command)}")
            return {}
        result = subprocess.run(command, check=False, capture_output=True, text=True)
        try:
            payload = json.loads(result.stdout) if result.stdout.strip() else {}
        except json.JSONDecodeError:
            payload = {}
        if result.returncode != 0:
            code = (payload.get("error") or {}).get("code") if isinstance(payload, dict) else None
            if code in allow_codes:
                return payload
            detail = (result.stderr or result.stdout).strip().splitlines()
            raise RuntimeError(f"{' '.join(command)} exited {result.returncode}: {detail[-1] if detail else ''}")
        return payload if isinstance(payload, dict) else {}

    def installed(self) -> set[str]:
        if self.dry_run:
            return set()
        payload = self.run_muse("list")
        return {plugin_id(item) for item in payload.get("plugins", []) if isinstance(item, dict)} - {""}


def plugin_id(item: dict[str, Any]) -> str:
    """The id of one ``muse plugins list --json`` row (``record.id``, else ``plugin.id``)."""
    for key in ("record", "plugin"):
        nested = item.get(key)
        if isinstance(nested, dict) and nested.get("id"):
            return str(nested["id"])
    return str(item.get("id") or "")


def copy_rewrite(dest: Path) -> Any:
    if not relocated():
        return None
    target = f"{dest.parent.resolve()}/"
    return lambda staged: relocate_tree(staged, DEFAULT_PREFIXES, target)


def install_one(ctx: Context, state: dict[str, Any], name: str, installed: set[str]) -> None:
    src = source_package(ctx.source, name)
    dest = package_dir() / name
    src_digest = tree_digest(src)
    _owned, problem = ownership(state, name, dest, src_digest, "placed")
    if problem and not ctx.force:
        raise RuntimeError(f"refusing to replace {name}: {problem} (re-run with --force)")
    record = state["packages"].get(name)
    current = tree_digest(dest)
    if (
        record is not None
        and current is not None
        and record.get("source_digest") == src_digest
        and record.get("digest") == current
        and record.get("scope", "user") == ctx.scope
        and record.get("registered", True)
        and name in installed
    ):
        if ctx.approve and not record.get("approved"):
            # Approval was skipped on an earlier run (--no-approve); grant it now.
            ctx.run_muse("approve", name)
            if not ctx.dry_run:
                record["approved"] = True
                print(f"[ok]  muse: approved {name} ({dest})")
            return
        print(f"[ok]  muse: {name} is up to date ({dest})")
        return
    if ctx.dry_run:
        print(f"[dry-run] would copy {src} -> {dest}")
    else:
        place_copy(src, dest, copy_rewrite(dest))
        # Record the new copy before calling muse, so a failed install or approval is
        # retried as ycc's own copy instead of being reported as a user edit.
        # "registered" covers this new copy, so a failed install is retried; "scope"
        # stays that of an earlier registration muse still lists until muse accepts
        # this one, because remove decides by it.
        live = record is not None and name in installed
        record = state["packages"][name] = {
            "digest": tree_digest(dest),
            "source": str(src.resolve()),
            "source_digest": src_digest,
            "approved": False,
            "scope": record.get("scope", "user") if record is not None and live else ctx.scope,
            "registered": False,
        }
    ctx.run_muse("install", str(dest), "--scope", ctx.scope)
    if ctx.dry_run:
        if ctx.approve:
            ctx.run_muse("approve", name)
        return
    record["scope"] = ctx.scope
    record["registered"] = True
    if ctx.approve:
        ctx.run_muse("approve", name)
        record["approved"] = True
    print(f"[ok]  muse: installed {name} from {dest}" + (" (approved)" if ctx.approve else ""))


def remove_one(ctx: Context, state: dict[str, Any], name: str, installed: set[str]) -> None:
    dest = package_dir() / name
    record = state["packages"].get(name)
    src_digest = tree_digest(ctx.source / name)
    owned, problem = ownership(state, name, dest, src_digest, "placed")
    if not dest.exists() and record is None:
        print(f"[ok]  muse: {name} is not installed by ycc; nothing to remove")
        return
    # A copy with no record can only be a user-scope leftover (adopted when identical).
    recorded_scope = record.get("scope", "user") if record is not None else "user"
    if recorded_scope != ctx.scope:
        hint = "--project" if recorded_scope == "project" else "no --project"
        print(
            f"[ok]  muse: {name} is installed at {recorded_scope} scope, not {ctx.scope}; kept (remove it with {hint})"
        )
        return
    if (not owned or problem) and not ctx.force:
        reason = problem or f"{dest} was not placed by ycc"
        print(f"[!!]  muse: kept {name}: {reason} (re-run with --force to remove it)")
        return
    if name in installed or ctx.dry_run:
        ctx.run_muse("remove", name, allow_codes=("unknown-plugin",))
    if ctx.dry_run:
        if dest.exists():
            print(f"[dry-run] would remove {dest}")
        return
    if dest.exists():
        remove_tree(dest)
    state["packages"].pop(name, None)
    print(f"[ok]  muse: removed {name}")


def parse_packages(value: str | None) -> tuple[str, ...]:
    return parse_owned_packages(value, PACKAGES, "muse")


def run(action: str, ctx: Context, names: Sequence[str]) -> int:
    state = load_state(state_path(), STATE_VERSION, "muse")
    print(f"muse: {action} via {ctx.muse} (owned copies in {package_dir()})")
    try:
        installed = ctx.installed()
    except RuntimeError as exc:
        print(f"[err] muse: {exc}", file=sys.stderr)
        return 1
    step = install_one if action == "install" else remove_one

    def apply(name: str) -> None:
        step(ctx, state, name, installed)

    code = run_each("muse", state_path(), state, names, apply, ctx.dry_run)
    if code == 0 and action == "install" and ctx.scope == "project":
        # Only after every package installed, so a failed install grants nothing.
        try:
            trust_project(ctx.project_root or default_project_root(), ctx.dry_run, ctx.trust)
        except RuntimeError as exc:
            print(f"[err] muse: {exc}", file=sys.stderr)
            return 1
    return code


def status() -> int:
    state = load_state(state_path(), STATE_VERSION, "muse")
    rows = {}
    for name in PACKAGES:
        dest = package_dir() / name
        record = state["packages"].get(name)
        rows[name] = {
            "path": str(dest),
            "present": dest.is_dir(),
            "owned": record is not None,
            "edited": bool(record and record.get("digest") != tree_digest(dest)),
        }
    print(json.dumps(rows, indent=2))
    return 0


def owned_at(record: object, scope: str | None) -> bool:
    """True when ``record`` is a ycc ownership record at ``scope`` (any scope when None)."""
    if not isinstance(record, dict):
        return False
    return scope is None or record.get("scope", "user") == scope


def main(argv: Sequence[str] | None = None) -> int:
    parser, commands = build_parser(__doc__, PACKAGES, DEFAULT_SOURCE, extra=("status",))
    for action in ("install", "remove"):
        cmd = commands[action]
        cmd.add_argument("--scope", choices=("user", "project"), default="user", help=f"muse plugins {action} scope")
        cmd.add_argument(
            "--project-root", type=Path, help="project to trust for --scope project (default: git toplevel of cwd)"
        )
        if action == "install":
            cmd.add_argument("--no-approve", action="store_true", help="leave agents and MCP servers in Muse review")
    commands["owned"].add_argument(
        "--scope", choices=("user", "project"), help="also require the recorded install scope"
    )
    args = parser.parse_args(argv)
    if args.action == "status":
        return status()
    if args.action == "owned":
        recorded = load_state(state_path(), STATE_VERSION, "muse")["packages"]
        return 0 if all(owned_at(recorded.get(name), args.scope) for name in parse_packages(args.packages)) else 1
    muse = resolve_muse()
    if not muse:
        if args.dry_run:
            muse = "muse"
        else:
            print("[err] muse: the muse CLI is not on PATH (install Muse Code, or set YCC_MUSE_BIN)", file=sys.stderr)
            return 1
    approve = action_approve(args)
    scope = args.scope
    ctx = Context(
        source=args.source,
        dry_run=args.dry_run,
        force=args.force,
        approve=approve,
        muse=muse,
        scope=scope,
        project_root=args.project_root,
        trust=os.environ.get("YCC_MUSE_TRUST_PROJECT") == "1",
    )
    return run(args.action, ctx, parse_packages(args.packages))


def action_approve(args: argparse.Namespace) -> bool:
    if args.action != "install" or getattr(args, "no_approve", False):
        return False
    return os.environ.get("YCC_MUSE_APPROVE", "1") != "0"


if __name__ == "__main__":
    sys.exit(main())
