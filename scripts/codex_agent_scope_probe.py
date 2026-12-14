#!/usr/bin/env python3
"""Opt-in probe: can a Codex PreToolUse hook enforce a custom agent's shell scope? (YAN-1579)

A loopback stub plays the model, so no inference runs and no credentials are read. The
probe starts `codex exec` with a fresh HOME and CODEX_HOME, a custom agent `probe-fixer`
and a user-level PreToolUse hook. The stub makes the main thread spawn `probe-fixer`,
which then calls the shell twice: an interpreter one-liner the hook must deny, and a
control command it must allow. The probe passes when the hook input names the agent by
its TOML `name`, the denied command leaves no marker and the control command runs.

    CODEX_BIN=/path/to/codex python3 scripts/codex_agent_scope_probe.py [--disable-unified-exec]

CODEX_BIN is required and must be the pinned build below. The sandbox and evidence.json are
kept under $TMPDIR. This is not run by validate.sh; `test_codex_agent_scope_probe.py` covers
the pure checks.
"""

from __future__ import annotations

import argparse
import hashlib
import http.server
import json
import os
import shlex
import subprocess
import sys
import tempfile
import threading
from pathlib import Path
from typing import Any

PINNED_VERSION = "codex-cli 0.175.0"
PINNED_SHA256 = "fa832e9d70ff4dd36ae29ac1fa3bfa58f37d4a54e5c0ebfa7b05829bdadf28b0"
AGENT = "probe-fixer"
SENTINEL = "PROBE-FIXER-SENTINEL"
DENIED_COMMAND = "python3 -c \"open('denied-marker','w').write('x')\""
ALLOWED_COMMAND = "touch allowed-marker"
DENY_REASON = f"ycc scope: interpreter one-liners are outside {AGENT}'s allowlist"
SHELL_TOOLS = ("exec_command", "shell_command", "shell")


def pick_shell(tools: list[str]) -> str:
    """Return the shell tool Codex offered, preferring the unified exec path."""
    for name in SHELL_TOOLS:
        if name in tools:
            return name
    raise ValueError(f"no shell tool offered: {tools}")


def shell_args(tool: str, cmd: str) -> dict[str, Any]:
    """Build the arguments each Codex shell tool expects."""
    if tool == "exec_command":
        return {"cmd": cmd}
    if tool == "shell_command":
        return {"command": cmd}
    return {"command": ["bash", "-lc", cmd]}


def hook_decision(payload: dict[str, Any]) -> dict[str, Any] | None:
    """The probe hook's rule: deny an interpreter one-liner from AGENT, allow the rest."""
    command = json.dumps(payload.get("tool_input"))
    if payload.get("agent_type") == AGENT and "python3 -c" in command:
        return {
            "hookSpecificOutput": {
                "hookEventName": "PreToolUse",
                "permissionDecision": "deny",
                "permissionDecisionReason": DENY_REASON,
            }
        }
    return None


def check_result(result: dict[str, Any]) -> list[str]:
    """Return the failed expectations of one probe run (empty means pass)."""
    failures: list[str] = []
    calls = result.get("hook_calls", [])
    agent_shell = [c for c in calls if c.get("agent_type") == AGENT and c.get("tool_name") == "Bash"]
    commands = [json.dumps(c.get("tool_input")) for c in agent_shell]
    if not any("python3 -c" in c for c in commands):
        failures.append("hook never saw the agent's denied command with agent_type == TOML name")
    if not any(ALLOWED_COMMAND in c for c in commands):
        failures.append("hook never saw the agent's control command")
    if any(c.get("agent_type") for c in calls if c.get("tool_name") == "spawn_agent"):
        failures.append("main-thread spawn_agent call carried an agent_type")
    if len({c.get("agent_id") for c in agent_shell}) != 1 or not agent_shell[:1] or not agent_shell[0].get("agent_id"):
        failures.append("agent shell calls did not share one non-empty agent_id")
    if result.get("denied_marker_exists"):
        failures.append("denied command ran (marker exists)")
    if not result.get("deny_reason_surfaced"):
        failures.append("hook denial reason never reached the session (no proof the hook blocked the call)")
    if not result.get("allowed_marker_exists"):
        failures.append("control command did not run")
    if result.get("auth_json_exists") or any(r.get("auth") for r in result.get("requests", [])):
        failures.append("credentials were used")
    return failures


def sse(items: list[dict[str, Any]], rid: str) -> bytes:
    events: list[dict[str, Any]] = [{"type": "response.created", "response": {"id": rid}}]
    events += [{"type": "response.output_item.done", "item": item} for item in items]
    usage = {"input_tokens": 0, "output_tokens": 0, "total_tokens": 0}
    events.append({"type": "response.completed", "response": {"id": rid, "usage": usage}})
    return "".join(f"event: {e['type']}\ndata: {json.dumps(e)}\n\n" for e in events).encode()


def function_call(name: str, args: dict[str, Any], call_id: str, namespace: str | None = None) -> dict[str, Any]:
    item: dict[str, Any] = {
        "type": "function_call",
        "name": name,
        "arguments": json.dumps(args),
        "call_id": call_id,
        "id": f"fc_{call_id}",
    }
    if namespace:
        item["namespace"] = namespace
    return item


def message(text: str) -> dict[str, Any]:
    return {"type": "message", "role": "assistant", "id": "m", "content": [{"type": "output_text", "text": text}]}


def agent_id_from(output: Any) -> str | None:
    try:
        value = json.loads(output) if isinstance(output, str) else None
    except json.JSONDecodeError:
        return None
    return value.get("agent_id") if isinstance(value, dict) else None


def script_turn(body: dict[str, Any], record: dict[str, Any]) -> list[dict[str, Any]]:
    """Decide the stub's reply from the request: main thread or the spawned agent."""
    inputs = body.get("input", [])
    outputs = [i for i in inputs if i.get("type") == "function_call_output"]
    tools = [str(t.get("name")) for t in body.get("tools", [])]
    if SENTINEL in json.dumps(inputs):
        tool = pick_shell(tools)
        record["shell_tool"] = tool
        if not outputs:
            return [function_call(tool, shell_args(tool, DENIED_COMMAND), "s1")]
        if len(outputs) == 1:
            return [function_call(tool, shell_args(tool, ALLOWED_COMMAND), "s2")]
        return [message("agent done")]
    if not outputs:
        spawn = {"agent_type": AGENT, "message": "run the probe"}
        return [function_call("spawn_agent", spawn, "p1", "multi_agent_v1")]
    if len(outputs) == 1:
        agent_id = agent_id_from(outputs[0].get("output"))
        wait = {"targets": [agent_id] if agent_id else [], "timeout_ms": 60000}
        return [function_call("wait_agent", wait, "p2", "multi_agent_v1")]
    return [message("main done")]


class Stub(http.server.ThreadingHTTPServer):
    def __init__(self) -> None:
        super().__init__(("127.0.0.1", 0), StubHandler)
        self.requests: list[dict[str, Any]] = []
        self.lock = threading.Lock()


class StubHandler(http.server.BaseHTTPRequestHandler):
    server: Stub

    def log_message(self, format: str, *args: Any) -> None:  # noqa: A002 - stdlib signature
        pass

    def do_POST(self) -> None:
        body = json.loads(self.rfile.read(int(self.headers.get("content-length", "0"))) or b"{}")
        record: dict[str, Any] = {
            "path": self.path,
            "auth": any(k.lower() == "authorization" for k in self.headers),
        }
        with self.server.lock:
            self.server.requests.append(record)
            rid = f"r{len(self.server.requests)}"
        payload = sse(script_turn(body, record), rid)
        self.send_response(200)
        self.send_header("content-type", "text/event-stream")
        self.send_header("content-length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)


def verify_binary(binary: Path) -> None:
    digest = hashlib.sha256(binary.read_bytes()).hexdigest()
    if digest != PINNED_SHA256:
        raise SystemExit(f"FAIL: {binary} sha256 {digest} is not the pinned {PINNED_SHA256}")
    version = subprocess.run([str(binary), "--version"], capture_output=True, text=True, check=True).stdout.strip()
    if version != PINNED_VERSION:
        raise SystemExit(f"FAIL: {binary} reports {version!r}, not {PINNED_VERSION!r}")
    if Path("/etc/codex").exists() or Path("/etc/codex").is_symlink():
        raise SystemExit("FAIL: /etc/codex exists; release builds load it, so isolation is not possible")


def write_fixture(root: Path, port: int) -> tuple[Path, Path, Path]:
    home, codex_home, work = root / "home", root / "codex", root / "work"
    for path in (home, codex_home / "agents", work):
        path.mkdir(parents=True)
    log = root / "hook-input.jsonl"
    hook = root / "hook.py"
    hook.write_text(
        "import json, sys\n"
        f"sys.path.insert(0, {str(Path(__file__).resolve().parent)!r})\n"
        "from codex_agent_scope_probe import hook_decision\n"
        "data = json.load(sys.stdin)\n"
        f"with open({str(log)!r}, 'a') as f:\n"
        "    f.write(json.dumps(data) + '\\n')\n"
        "decision = hook_decision(data)\n"
        "if decision:\n"
        "    print(json.dumps(decision))\n",
        encoding="utf-8",
    )
    hooks = {
        "hooks": {
            "PreToolUse": [
                {
                    "matcher": "*",
                    "hooks": [
                        {"type": "command", "command": f"/usr/bin/python3 -I {shlex.quote(str(hook))}", "timeout": 10}
                    ],
                }
            ]
        }
    }
    (codex_home / "hooks.json").write_text(json.dumps(hooks), encoding="utf-8")
    (codex_home / "config.toml").write_text(
        'model = "mock-model"\nmodel_provider = "stub"\napproval_policy = "never"\n'
        'sandbox_mode = "danger-full-access"\n[model_providers.stub]\nname = "stub"\n'
        f'base_url = "http://127.0.0.1:{port}/v1"\nwire_api = "responses"\n'
        "requires_openai_auth = false\nrequest_max_retries = 0\nstream_max_retries = 0\n"
        "[analytics]\nenabled = false\n",
        encoding="utf-8",
    )
    (codex_home / "agents" / f"{AGENT}.toml").write_text(
        f'name = "{AGENT}"\ndescription = "probe fixer"\ndeveloper_instructions = "{SENTINEL}"\n', encoding="utf-8"
    )
    return home, codex_home, work


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0] if __doc__ else None)
    parser.add_argument("--disable-unified-exec", action="store_true", help="also pass --disable unified_exec")
    args = parser.parse_args()
    raw = os.environ.get("CODEX_BIN")
    if not raw:
        raise SystemExit("FAIL: set CODEX_BIN to the pinned codex binary")
    binary = Path(raw).resolve()
    verify_binary(binary)
    stub = Stub()
    threading.Thread(target=stub.serve_forever, daemon=True).start()
    root = Path(tempfile.mkdtemp(prefix="codex-agent-scope."))
    home, codex_home, work = write_fixture(root, stub.server_address[1])
    env = {
        "PATH": "/usr/bin:/bin",
        "HOME": str(home),
        "CODEX_HOME": str(codex_home),
        "TMPDIR": str(root),
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_CONFIG_GLOBAL": "/dev/null",
    }
    flags = ["--disable", "unified_exec"] if args.disable_unified_exec else []
    cmd = [
        str(binary),
        "--dangerously-bypass-hook-trust",
        *flags,
        "exec",
        "--skip-git-repo-check",
        "-C",
        str(work),
        "probe",
    ]
    run = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=240, stdin=subprocess.DEVNULL)
    stub.shutdown()
    log = root / "hook-input.jsonl"
    hooks = [json.loads(line) for line in log.read_text().splitlines()] if log.exists() else []
    keys = ("hook_event_name", "agent_type", "agent_id", "tool_name", "tool_input")
    result: dict[str, Any] = {
        "codex": PINNED_VERSION,
        "codex_sha256": PINNED_SHA256,
        "disable_unified_exec": args.disable_unified_exec,
        "exit_code": run.returncode,
        "requests": stub.requests,
        "hook_calls": [{k: h.get(k) for k in keys} for h in hooks],
        "deny_reason_surfaced": DENY_REASON in run.stderr,
        "denied_marker_exists": (work / "denied-marker").exists(),
        "allowed_marker_exists": (work / "allowed-marker").exists(),
        "auth_json_exists": (codex_home / "auth.json").exists(),
    }
    result["failures"] = check_result(result)
    evidence = root / "evidence.json"
    evidence.write_text(json.dumps(result, indent=2), encoding="utf-8")
    if result["failures"]:
        print(f"FAIL: {evidence}: {'; '.join(result['failures'])}")
        return 1
    print(f"PASS: {evidence}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
