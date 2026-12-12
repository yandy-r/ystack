#!/usr/bin/env python3
"""Regression tests for the S5 proof in scripts/omp_scripted_smoke.py (YAN-1606).

A compaction request in the middle of the whole-package skill read batch can replace late
results with "No result provided". check-skills must reject any session record holding a
request beyond the two scripted S5 turns, and the scripted models must declare a context
window large enough that the batch never triggers compaction. Omp19Test covers the omp 19
changes (YAN-3389): no xd:// route, and task batches delivered in the background. No omp
binary is needed.
"""

from __future__ import annotations

import json
import sys
import tempfile
import unittest
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))

import omp_scripted_smoke as smoke  # noqa: E402

CACHE = "/home/u/.omp/plugins/cache/plugins/ycc___ycc___1.0.0"


class CheckSkillsTest(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.package = self.root / "package"
        for directory, name in (("alpha", "alpha"), ("beta", "beta")):
            skill = self.package / "skills" / directory
            skill.mkdir(parents=True)
            (skill / "SKILL.md").write_text(f"---\nname: {name}\n---\nbody\n", encoding="utf-8")
        self.out = self.root / "s5.json"

    def request(self, key: str, step: int, results: list[str], expanded: list[str]) -> dict[str, Any]:
        return {"key": key, "step": step, "results": results, "expanded": expanded}

    def record(self, *extra: dict[str, Any], expanded: list[str] | None = None) -> None:
        reads = [
            f"[Skill file: {CACHE}/skills/{name}/SKILL.md]\n---\nname: {name}\n---\n" for name in ("alpha", "beta")
        ]
        requests = [
            self.request("SCRIPT-skills", 0, [], ["clean"] if expanded is None else expanded),
            self.request("SCRIPT-skills", 1, reads, ["clean"]),
            *extra,
        ]
        self.out.write_text(json.dumps({"requests": requests}), encoding="utf-8")

    def test_two_scripted_turns_pass(self) -> None:
        self.record()
        self.assertIn("all 2 ycc skills", smoke.check_skills(self.out, self.package))

    def test_unmarked_compaction_request_fails(self) -> None:
        # The pre-fix record: the batch returned, then omp sent a marker-less handoff request.
        self.record(self.request("", 1, [], []), self.request("", 2, [], []))
        with self.assertRaisesRegex(smoke.SmokeError, "<unmarked>"):
            smoke.check_skills(self.out, self.package)

    def test_extra_marked_request_fails(self) -> None:
        # A future omp could copy the prompt (and its marker) into the compaction request.
        self.record(self.request("SCRIPT-skills", 1, [], ["clean"]))
        with self.assertRaisesRegex(smoke.SmokeError, "steps 0 and 1 only"):
            smoke.check_skills(self.out, self.package)

    def test_unexpanded_command_fails(self) -> None:
        self.record(expanded=[])
        with self.assertRaisesRegex(smoke.SmokeError, "did not expand"):
            smoke.check_skills(self.out, self.package)

    def test_no_result_provided_fails(self) -> None:
        self.record()
        data = json.loads(self.out.read_text(encoding="utf-8"))
        data["requests"][1]["results"][1] = "No result provided"
        self.out.write_text(json.dumps(data), encoding="utf-8")
        with self.assertRaisesRegex(smoke.SmokeError, "No result provided"):
            smoke.check_skills(self.out, self.package)


class Omp19Test(unittest.TestCase):
    """omp 19 (YAN-3389): no xd:// route, task batches delivered in the background."""

    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.package = self.root / "package"
        agents = self.package / "agents"
        agents.mkdir(parents=True)
        (agents / "alpha.md").write_text("---\nname: alpha\n---\nbody\n", encoding="utf-8")
        (agents / "beta.md").write_text("---\nname: beta\nmodel: '@slow'\n---\nbody\n", encoding="utf-8")
        skill = self.package / "skills" / "alpha"
        skill.mkdir(parents=True)
        (skill / "SKILL.md").write_text("---\nname: alpha\n---\nbody\n", encoding="utf-8")
        self.out = self.root / "s.json"

    @staticmethod
    def delivered(*agents: str) -> str:
        return "\n".join(f'<task-result id="P{i}" agent="{a}" status="completed">' for i, a in enumerate(agents))

    def write(self, omp: str, requests: list[dict[str, Any]]) -> None:
        self.out.write_text(json.dumps({"omp": omp, "requests": requests}), encoding="utf-8")

    def test_xd_route_by_version(self) -> None:
        self.assertTrue(smoke.has_xd("omp/18.16.0"))
        self.assertFalse(smoke.has_xd("omp/19.4.11"))
        self.assertTrue(self.uses_xd(True))
        self.assertFalse(self.uses_xd(False))

    def uses_xd(self, xd: bool) -> bool:
        return any(
            str(args.get("path", "")).startswith("xd://")
            for steps in smoke.build_scripts(self.package, xd).values()
            for step in steps
            for _, args in step.calls
        )

    def test_background_batch_counts_deliveries(self) -> None:
        key = "SCRIPT-main-agents"
        spawned = "Spawned 2 background agents using alpha, beta.\n- `P0` (job `P0`)"
        requests = [
            {"key": key, "step": 0, "results": [], "notes": []},
            {"key": key, "step": 1, "results": [spawned], "notes": [], "reminders": []},
            {"key": key, "step": 2, "results": [], "notes": [self.delivered("beta")], "reminders": []},
            {"key": key, "step": 3, "results": [], "notes": [self.delivered("alpha")], "reminders": []},
            {"key": "SCRIPT-agent-alpha", "step": 0, "model": "main", "results": []},
            {"key": "SCRIPT-agent-beta", "step": 0, "model": "slow", "results": []},
        ]
        self.write("omp/19.4.11", requests)
        self.assertIn("1 steps returned", smoke.check_script(self.out, self.package, [key]))
        self.assertIn("all 2 ycc agents completed", smoke.check_agents(self.out, self.package))

    def test_background_batch_missing_delivery_fails(self) -> None:
        key = "SCRIPT-main-plugin-dir"
        requests = [
            {"key": key, "step": 0, "results": [], "notes": []},
            {"key": key, "step": 1, "results": ["Spawned agent `Probe0` (job `Probe0`)."], "notes": []},
        ]
        self.write("omp/19.4.11", requests)
        with self.assertRaisesRegex(smoke.SmokeError, "0 of 1 background agents completed"):
            smoke.check_script(self.out, self.package, [key])

    def test_foreground_result_still_checked(self) -> None:
        # omp 18: the tool result itself carries status="completed".
        key = "SCRIPT-main-plugin-dir"
        result = '<task-result agent="git-cleanup" status="failed">'
        requests = [
            {"key": key, "step": 0, "results": []},
            {"key": key, "step": 1, "results": [result], "reminders": []},
        ]
        self.write("omp/18.16.0", requests)
        with self.assertRaisesRegex(smoke.SmokeError, "expected 'status=\"completed\"'"):
            smoke.check_script(self.out, self.package, [key])


class ModelsYmlTest(unittest.TestCase):
    def test_every_model_declares_a_large_window(self) -> None:
        providers = json.loads(smoke.models_yml(1234))["providers"]
        models = [m for p in providers.values() for m in p["models"]]
        self.assertEqual(len(models), len(smoke.MODELS) + 1)
        # omp otherwise assumes 128k tokens, which a whole-package read batch overflows.
        for model in models:
            self.assertGreaterEqual(model["contextWindow"], 1_000_000, model["id"])
            self.assertGreater(model["maxTokens"], 0, model["id"])


if __name__ == "__main__":
    unittest.main()
