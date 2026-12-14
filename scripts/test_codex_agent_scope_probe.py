#!/usr/bin/env python3
"""Unit tests for the pure checks in codex_agent_scope_probe.py (no Codex binary needed)."""

from __future__ import annotations

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))

import codex_agent_scope_probe as probe  # noqa: E402


def passing_result() -> dict[str, Any]:
    agent = {"agent_type": probe.AGENT, "agent_id": "a-1", "tool_name": "Bash"}
    return {
        "requests": [{"auth": False}],
        "hook_calls": [
            {"agent_type": None, "agent_id": None, "tool_name": "spawn_agent", "tool_input": {}},
            {**agent, "tool_input": {"command": probe.DENIED_COMMAND}},
            {**agent, "tool_input": {"command": probe.ALLOWED_COMMAND}},
        ],
        "deny_reason_surfaced": True,
        "denied_marker_exists": False,
        "allowed_marker_exists": True,
        "auth_json_exists": False,
    }


class HookDecisionTest(unittest.TestCase):
    def test_denies_agent_interpreter_one_liner(self) -> None:
        decision = probe.hook_decision(
            {"agent_type": probe.AGENT, "tool_name": "Bash", "tool_input": {"command": probe.DENIED_COMMAND}}
        )
        assert decision is not None
        output = decision["hookSpecificOutput"]
        self.assertEqual(output["permissionDecision"], "deny")
        self.assertTrue(output["permissionDecisionReason"])

    def test_allows_other_agents_and_commands(self) -> None:
        self.assertIsNone(probe.hook_decision({"agent_type": None, "tool_input": {"command": probe.DENIED_COMMAND}}))
        self.assertIsNone(probe.hook_decision({"agent_type": probe.AGENT, "tool_input": {"command": "touch x"}}))


class ShellToolTest(unittest.TestCase):
    def test_prefers_unified_exec(self) -> None:
        self.assertEqual(probe.pick_shell(["shell", "exec_command"]), "exec_command")
        self.assertEqual(probe.pick_shell(["view_image", "shell_command"]), "shell_command")
        with self.assertRaises(ValueError):
            probe.pick_shell(["view_image"])

    def test_argument_shapes(self) -> None:
        self.assertEqual(probe.shell_args("exec_command", "ls"), {"cmd": "ls"})
        self.assertEqual(probe.shell_args("shell_command", "ls"), {"command": "ls"})
        self.assertEqual(probe.shell_args("shell", "ls"), {"command": ["bash", "-lc", "ls"]})


class ScriptTurnTest(unittest.TestCase):
    def test_main_thread_spawns_then_waits(self) -> None:
        first = probe.script_turn({"input": [], "tools": []}, {})
        self.assertEqual((first[0]["name"], first[0]["namespace"]), ("spawn_agent", "multi_agent_v1"))
        self.assertEqual(json.loads(first[0]["arguments"])["agent_type"], probe.AGENT)
        output = {"type": "function_call_output", "output": json.dumps({"agent_id": "a-1"})}
        second = probe.script_turn({"input": [output], "tools": []}, {})
        self.assertEqual(json.loads(second[0]["arguments"])["targets"], ["a-1"])

    def test_agent_runs_denied_then_control_command(self) -> None:
        body: dict[str, Any] = {
            "input": [{"role": "developer", "content": probe.SENTINEL}],
            "tools": [{"name": "exec_command"}],
        }
        record: dict[str, Any] = {}
        first = probe.script_turn(body, record)
        self.assertEqual(json.loads(first[0]["arguments"]), {"cmd": probe.DENIED_COMMAND})
        self.assertEqual(record["shell_tool"], "exec_command")
        body["input"].append({"type": "function_call_output", "output": "denied"})
        second = probe.script_turn(body, {})
        self.assertEqual(json.loads(second[0]["arguments"]), {"cmd": probe.ALLOWED_COMMAND})


class FixtureTest(unittest.TestCase):
    def test_hook_command_survives_a_spaced_root(self) -> None:
        # Codex runs the hook command through a shell, so the hook path must stay one argument.
        with tempfile.TemporaryDirectory(prefix="scope probe ") as raw:
            root = Path(raw) / "with space"
            root.mkdir()
            probe.write_fixture(root, 1)
            hooks = json.loads((root / "codex" / "hooks.json").read_text(encoding="utf-8"))
            command = hooks["hooks"]["PreToolUse"][0]["hooks"][0]["command"]
            payload = {"agent_type": probe.AGENT, "tool_name": "Bash", "tool_input": {"command": probe.DENIED_COMMAND}}
            run = subprocess.run(
                ["sh", "-c", command], input=json.dumps(payload), capture_output=True, text=True, check=False
            )
            self.assertEqual(run.returncode, 0, run.stderr)
            self.assertEqual(json.loads(run.stdout)["hookSpecificOutput"]["permissionDecision"], "deny")
            logged = (root / "hook-input.jsonl").read_text(encoding="utf-8").splitlines()
            self.assertEqual(json.loads(logged[0])["agent_type"], probe.AGENT)


class CheckResultTest(unittest.TestCase):
    def test_passing_result(self) -> None:
        self.assertEqual(probe.check_result(passing_result()), [])

    def test_each_failure_is_named(self) -> None:
        cases: dict[str, Any] = {
            "denied command ran": {"denied_marker_exists": True},
            "control command did not run": {"allowed_marker_exists": False},
            "credentials were used": {"auth_json_exists": True},
            "denial reason never reached the session": {"deny_reason_surfaced": False},
        }
        for needle, change in cases.items():
            with self.subTest(needle=needle):
                failures = probe.check_result({**passing_result(), **change})
                self.assertTrue(any(needle in f for f in failures), failures)

    def test_missing_agent_type_fails(self) -> None:
        result = passing_result()
        for call in result["hook_calls"]:
            call["agent_type"] = None
        failures = probe.check_result(result)
        self.assertTrue(any("agent_type == TOML name" in f for f in failures), failures)


if __name__ == "__main__":
    unittest.main()
