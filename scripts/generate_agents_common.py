#!/usr/bin/env python3
"""
Shared helpers for the cross-tool "agents" target (.agents-plugin).

The agents target ships the ycc SKILLS ONLY into ~/.agents/skills/ — the flat
cross-tool user skill directory read by Zed, Codex, opencode, Cursor, Gemini
CLI, VS Code/Copilot, Amp, Goose and Windsurf (agentskills.io layout; NOT
Claude Code). Skills must be flat: <dir-name>/SKILL.md with a lowercase
kebab dir name matching the frontmatter name, so the shared _shipped helpers
cannot live under ~/.agents/skills/_shared — they install as the sibling
directory ~/.agents/ycc-shared/ instead.

Key porting facts (vs Claude Code):
- No ${CLAUDE_PLUGIN_ROOT} variable: generated paths use ~/.agents/skills/...
- Skill frontmatter is agentskills.io-shaped: name, description (<=1024),
  license, compatibility, metadata, allowed-tools (source values verbatim).
- Product names ("Claude Code", "Codex", ...) are intentionally NOT renamed:
  readers span many tools and no rewrite would be truthful everywhere.
- Transforms are a minimal subset of the opencode pass (see
  generate_opencode_common.apply_opencode_text_transforms): namespace strip,
  CLAUDE.md -> AGENTS.md, plugin-root and _shared path rewrites only.
"""

from __future__ import annotations

import re
import stat
from collections.abc import Callable, Iterable, Mapping
from pathlib import Path

from generate_codex_common import (
    REPOSITORY_LAYOUT_FILES,
    expand_quoted_home,
    load_agent_names,
    model_invocation_disabled,
    protect_marked_verbatim_blocks,
    restore_marked_verbatim_blocks,
)

# Frontmatter + text helpers are target-agnostic; reuse them directly.
from generate_opencode_common import (
    SRC_SKILLS_DIR,
    VERBATIM_SKILL_FILES,
    compress_skill_description,
    dump_frontmatter,
    fix_mcp_malformed_tokens,
    parse_frontmatter,
)
from generate_package_common import Payload, json_payload, read_json

__all__ = [
    "AGENTS_PLUGIN_ROOT",
    "AGENTS_SKILLS_DST",
    "AGENTS_SHARED_DST",
    "HOME_INSTALL_AGENTS_ROOT",
    "REPOSITORY_LAYOUT_FILES",
    "SRC_SKILLS_DIR",
    "VERBATIM_SKILL_FILES",
    "apply_agents_text_transforms",
    "compress_skill_description",
    "dump_frontmatter",
    "load_agent_names",
    "parse_frontmatter",
    "rewrite_agents_plugin_paths",
    "AGENTS_VERBATIM_EXCLUDE",
    "Payload",
    "Tree",
    "agent_tree",
    "check_package_tree",
    "json_payload",
    "map_tools",
    "read_json",
    "read_lockstep_version",
    "source_tools",
    "write_package_tree",
    "AGENTS_SKILL_KEYS",
    "WORKTREE_DEFAULT_AGENTS_LINE",
    "quoted_home_root",
    "transform_skill_markdown",
]

REPO_ROOT = SRC_SKILLS_DIR.parent.parent

AGENTS_PLUGIN_ROOT = REPO_ROOT / ".agents-plugin"
AGENTS_SKILLS_DST = AGENTS_PLUGIN_ROOT / "skills"
AGENTS_SHARED_DST = AGENTS_PLUGIN_ROOT / "ycc-shared"

# Install-time locations on the user's machine. ~/.agents/skills/<name>/ is the
# flat cross-tool layout; ycc-shared/ sits beside it (NOT inside skills/,
# whose entries must each be a valid skill directory).
HOME_INSTALL_AGENTS_ROOT = "~/.agents"


# worktree-paths.sh marks its one default-root line; the portable bundle swaps in
# the runtime-detecting resolver defined in the same file.
WORKTREE_DEFAULT_MARKER_LINE = "printf '%s/.claude/worktrees\\n' \"$repo_root\" # @YCC_DEFAULT_WORKTREE_ROOT@"
WORKTREE_DEFAULT_AGENTS_LINE = 'ycc_runtime_worktree_root "$repo_root"'
# Targets whose own bundle is not a portable agents build keep these verbatim;
# the agents target must transform the marker line instead.
AGENTS_VERBATIM_EXCLUDE: frozenset[str] = frozenset({"_shared/scripts/worktree-paths.sh"})


def rewrite_agents_plugin_paths(text: str, install_root: str = HOME_INSTALL_AGENTS_ROOT) -> str:
    """Rewrite ``${CLAUDE_PLUGIN_ROOT}/skills/<path>`` references to absolute
    install paths under ``install_root`` (``~/.agents`` by default).

    ``_shared/`` relocates to the sibling ``<install_root>/ycc-shared/`` directory.
    """
    pattern = r"\$\{CLAUDE_PLUGIN_ROOT\}/skills/([^\"`\s]+)"

    def replace(match: re.Match[str]) -> str:
        path_text = match.group(1)
        if path_text.startswith("_shared/"):
            return f"{install_root}/ycc-shared/{path_text[len('_shared/') :]}"
        return f"{install_root}/skills/{path_text}"

    return re.sub(pattern, replace, text)


def apply_agents_text_transforms(
    text: str,
    *,
    rewrite_runtime_aliases: bool = True,
    rewrite_plugin_root: bool = True,
    output_suffix: str = ".md",
    install_root: str = HOME_INSTALL_AGENTS_ROOT,
    worktree_default_line: str = WORKTREE_DEFAULT_AGENTS_LINE,
    namespace_rewrite: Callable[[str], str] | None = None,
) -> str:
    """Apply the agents-target rewrite pass (minimal, tool-neutral subset).

    Product names are deliberately left as-is: this bundle is read by many
    tools and renaming "Claude Code" prose to any single tool would be wrong.
    ``output_suffix`` gates the quoted-home rewrite to shell and Markdown files
    (see generate_codex_common.expand_quoted_home). ``install_root`` and
    ``worktree_default_line`` let another flat-skills bundle (Antigravity) reuse
    this pass with its own install location and worktree root.
    ``namespace_rewrite`` replaces the default ``/ycc:foo -> /foo`` namespace strip
    for a runtime that keeps its own ycc namespace (Muse).
    """
    text, verbatim_blocks = protect_marked_verbatim_blocks(text)
    output = fix_mcp_malformed_tokens(text)

    # File naming: every agentskills.io reader uses AGENTS.md.
    output = output.replace("CLAUDE.md", "AGENTS.md")
    output = output.replace("claude.template.md", "agents.template.md")

    # Shared helpers move from skills/_shared/ to the sibling ycc-shared/ dir.
    # A skill at ~/.agents/skills/<name>/ reaches it via ../../../ycc-shared/.
    output = output.replace("../../_shared/", "../../../ycc-shared/")

    # Portable bundle: the worktree root is runtime-selected (YAN-1111), not
    # fixed to Claude's. Only the marked default line changes; prose that names
    # `.claude/worktrees` as the Claude root is left alone.
    output = output.replace(WORKTREE_DEFAULT_MARKER_LINE, worktree_default_line)
    # Example paths must be resolved with ycc_worktree_root, never assume Claude.
    output = output.replace("/.claude/worktrees", "/<worktree-root>")

    # Plugin-root variable -> absolute install paths.
    if rewrite_plugin_root:
        output = rewrite_agents_plugin_paths(output, install_root)
    # Tilde does not expand inside double quotes (SC2088); use ${HOME} there —
    # shell and Markdown output only, never Python/JSON/YAML/... text.
    output = expand_quoted_home(output, quoted_home_root(install_root), output_suffix)

    # Slash-command and agent namespace references (/ycc:foo -> /foo).
    if rewrite_runtime_aliases and namespace_rewrite is not None:
        output = namespace_rewrite(output)
    elif rewrite_runtime_aliases:
        output = re.sub(
            r"/ycc:([a-zA-Z0-9-]+)",
            lambda match: f"/{match.group(1)}",
            output,
        )
        output = re.sub(
            r"\bycc:([a-zA-Z0-9-]+)\b",
            lambda match: match.group(1),
            output,
        )

    if output and not output.endswith("\n"):
        output += "\n"
    return restore_marked_verbatim_blocks(output, verbatim_blocks)


def quoted_home_root(install_root: str) -> str:
    """Return the first home-relative segment of ``install_root`` (``~/.agents`` -> ``.agents/``)."""
    if not install_root.startswith("~/"):
        raise ValueError(f"install root must be home-relative (~/...): {install_root}")
    return install_root[2:].split("/", 1)[0] + "/"


AGENTS_SKILL_KEYS: tuple[str, ...] = ("license", "compatibility", "metadata", "allowed-tools")


def transform_skill_markdown(
    raw: str,
    *,
    install_root: str = HOME_INSTALL_AGENTS_ROOT,
    worktree_default_line: str = WORKTREE_DEFAULT_AGENTS_LINE,
    optional_keys: tuple[str, ...] = AGENTS_SKILL_KEYS,
    emit_invocation_flag: bool = False,
    namespace_rewrite: Callable[[str], str] | None = None,
) -> str:
    """Rewrite a SKILL.md with agentskills.io frontmatter: `name` + required
    `description` (compressed to <=1024 chars), optional `license`,
    `compatibility`, `metadata`, and `allowed-tools` passed through verbatim.

    Other Claude frontmatter keys (argument-hint, ...) are dropped.
    """
    frontmatter, body = parse_frontmatter(raw)
    name = str(frontmatter.get("name") or "skill")
    invocation_disabled = model_invocation_disabled(frontmatter, name)  # strict validation
    description = str(frontmatter.get("description") or "").strip()
    transformed_description = compress_skill_description(
        apply_agents_text_transforms(
            rewrite_agents_plugin_paths(description, install_root),
            install_root=install_root,
            worktree_default_line=worktree_default_line,
            namespace_rewrite=namespace_rewrite,
        ).strip()
    )
    transformed_body = apply_agents_text_transforms(
        rewrite_agents_plugin_paths(body, install_root),
        install_root=install_root,
        worktree_default_line=worktree_default_line,
        namespace_rewrite=namespace_rewrite,
    )

    payload: dict[str, object] = {
        "name": name,
        "description": transformed_description,
    }
    if emit_invocation_flag and invocation_disabled:
        payload["disable-model-invocation"] = True
    for optional_key in optional_keys:
        if optional_key in frontmatter and frontmatter[optional_key] not in (None, "", {}):
            payload[optional_key] = frontmatter[optional_key]

    # Match the command in the body, including quoted paths where ~ stays literal.
    def rewrite_tool(tool: str) -> str:
        command = rewrite_agents_plugin_paths(tool, install_root)
        return expand_quoted_home(command, quoted_home_root(install_root), ".md")

    tools = payload.get("allowed-tools")
    if isinstance(tools, str):
        payload["allowed-tools"] = rewrite_tool(tools)
    elif isinstance(tools, list):
        payload["allowed-tools"] = [rewrite_tool(item) if isinstance(item, str) else item for item in tools]

    return dump_frontmatter(payload) + transformed_body


# ---------------------------------------------------------------------------
# Generated-package tree helpers shared by the Antigravity and Muse generators.
# ---------------------------------------------------------------------------


Tree = dict[Path, Payload]


def read_lockstep_version(plugin_path: Path) -> str:
    version = read_json(plugin_path).get("version")
    if not isinstance(version, str) or not version.strip():
        raise ValueError(f"{plugin_path}: missing nonempty version")
    return version


def source_tools(value: object, agent: str) -> list[str]:
    if value is None:
        return []
    items = [part.strip() for part in value.split(",")] if isinstance(value, str) else value
    if not isinstance(items, list) or not all(isinstance(item, str) for item in items):
        raise ValueError(f"agent {agent}: tools must be a string or list of strings")
    return [item for item in items if item]


def map_tools(tools: list[str], agent: str, tool_map: Mapping[str, tuple[str, ...]], label: str) -> list[str]:
    """Map Claude tool names through the closed ``tool_map``; an unknown tool fails the run."""
    mapped: list[str] = []
    for tool in tools:
        base = tool.split("(", 1)[0].strip()
        if base.startswith("mcp__"):
            continue  # MCP tools arrive through the ycc-mcp plugin, not the tools list.
        if base not in tool_map:
            raise ValueError(f"agent {agent}: no {label} mapping for tool {tool!r}")
        for name in tool_map[base]:
            if name not in mapped:
                mapped.append(name)
    return mapped


def agent_tree(
    source_dir: Path,
    models_path: Path,
    target: str,
    allowed: frozenset[str],
    render: Callable[[str, dict[str, str]], str],
) -> Tree:
    """Render every ``source_dir/*.md`` agent through ``render`` into ``agents/<name>.md``."""
    models = agent_model_map(models_path, target, allowed)
    tree: Tree = {}
    for path in sorted(source_dir.glob("*.md")):
        tree[Path("agents") / path.name] = Payload(render(path.read_text(encoding="utf-8"), models).encode("utf-8"))
    if not tree:
        raise ValueError(f"{source_dir}: no agents found")
    return tree


def write_package_tree(tree: Tree, root: Path, packages: Iterable[str]) -> None:
    for rel, payload in tree.items():
        out = root / rel
        out.parent.mkdir(parents=True, exist_ok=True)
        if not out.exists() or out.read_bytes() != payload.content:
            out.write_bytes(payload.content)
        mode = 0o755 if payload.executable else 0o644
        if stat.S_IMODE(out.stat().st_mode) != mode:
            out.chmod(mode)
    # Prune files the generator no longer emits, then empty directories.
    for key in packages:
        package_dir = root / key
        if not package_dir.is_dir():
            continue
        for path in sorted(package_dir.rglob("*"), key=lambda p: len(p.parts), reverse=True):
            rel = path.relative_to(root)
            if path.is_file() and rel not in tree:
                path.unlink()
            elif path.is_dir() and not any(path.iterdir()):
                path.rmdir()


def check_package_tree(tree: Tree, root: Path, packages: Iterable[str]) -> list[str]:
    diffs: list[str] = []
    for rel, payload in sorted(tree.items()):
        path = root / rel
        if not path.is_file():
            diffs.append(f"missing: {rel}")
        elif path.read_bytes() != payload.content:
            diffs.append(f"drift: {rel}")
        elif bool(path.stat().st_mode & stat.S_IXUSR) != payload.executable:
            diffs.append(f"mode: {rel}")
    for key in packages:
        package_dir = root / key
        if package_dir.is_dir():
            diffs += [
                f"extra: {path.relative_to(root)}"
                for path in sorted(package_dir.rglob("*"))
                if path.is_file() and path.relative_to(root) not in tree
            ]
    return diffs


def agent_model_map(path: Path, target: str, allowed: frozenset[str]) -> dict[str, str]:
    config = read_json(path).get("targets", {}).get(target)
    models = config.get("agentModels") if isinstance(config, dict) else None
    if not isinstance(models, dict) or not models:
        raise ValueError(f"{path}: targets.{target}.agentModels is required")
    for source, mapped in models.items():
        if mapped not in allowed:
            raise ValueError(f"{path}: {target} model for {source!r} must be one of {sorted(allowed)}")
    return {str(k): str(v) for k, v in models.items()}
