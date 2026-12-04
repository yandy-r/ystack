#!/usr/bin/env python3
"""Tests for install_optins.py: the per-target opt-in ledger for mcp and hooks."""

from __future__ import annotations

import contextlib
import io
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import install_optins


class LedgerTest(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name) / "ycc/install-optins.json"
        patcher = patch.object(install_optins, "state_path", lambda: self.path)
        patcher.start()
        self.addCleanup(patcher.stop)

    def run_cli(self, *args: str) -> tuple[int, str]:
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            rc = install_optins.main(list(args))
        return rc, out.getvalue()

    def test_record_has_drop_round_trip(self) -> None:
        self.assertEqual(self.run_cli("has", "codex", "mcp")[0], 1)
        self.assertEqual(self.run_cli("record", "codex", "mcp")[0], 0)
        self.assertEqual(self.run_cli("has", "codex", "mcp")[0], 0)
        self.assertEqual(self.run_cli("has", "omp", "mcp")[0], 1)
        self.assertEqual(self.run_cli("has", "codex", "hooks")[0], 1)
        self.assertEqual(self.run_cli("record", "codex", "mcp")[0], 0)
        self.assertEqual(install_optins.load_state()["targets"], {"codex": ["mcp"]})
        self.assertEqual(self.run_cli("drop", "codex", "mcp")[0], 0)
        self.assertEqual(self.run_cli("has", "codex", "mcp")[0], 1)
        self.assertFalse(self.path.exists())

    def test_dry_run_writes_nothing(self) -> None:
        rc, out = self.run_cli("record", "opencode", "mcp", "--dry-run")
        self.assertEqual(rc, 0)
        self.assertIn("would record", out)
        self.assertFalse(self.path.exists())

    def test_unreadable_ledger_is_an_error(self) -> None:
        self.path.parent.mkdir(parents=True)
        self.path.write_text("[]", encoding="utf-8")
        with contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(self.run_cli("has", "codex", "mcp")[0], 2)

    def test_malformed_target_entry_is_an_error(self) -> None:
        self.path.parent.mkdir(parents=True)
        self.path.write_text('{"targets": {"codex": {"mcp": true}}}', encoding="utf-8")
        with contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(self.run_cli("has", "codex", "mcp")[0], 2)
            self.assertEqual(self.run_cli("record", "omp", "mcp")[0], 2)

    def test_updates_hold_the_ledger_lock(self) -> None:
        self.assertEqual(self.run_cli("record", "codex", "mcp")[0], 0)
        self.assertTrue(self.path.with_name(self.path.name + ".lock").exists())
        self.assertEqual(self.run_cli("record", "omp", "mcp")[0], 0)
        self.assertEqual(install_optins.load_state()["targets"], {"codex": ["mcp"], "omp": ["mcp"]})


if __name__ == "__main__":
    unittest.main()
