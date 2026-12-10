#!/usr/bin/env python3
"""Ownership and TOML preflight regressions for the native Codex installer."""

from __future__ import annotations

import io
import json
import shutil
import subprocess
import sys
import tempfile
import tomllib
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest.mock import patch

import codex_install as installer
import merge_managed_config as managed_config
from generate_codex_plugin import MIGRATION_PACKAGES

MERGE_CONFIG = installer.merge_config
SHIPPED = (
    'model = "m"\n\n'
    '[plugins."github@openai-curated"]\nenabled = true\n\n'
    '[plugins."ycc@local-ycc-plugins"]\nenabled = true\n\n'
    '[plugins."cloudflare@openai-curated"]\nenabled = true\n'
)


class NativeInstallSafetyTests(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name) / "repo"
        self.home = Path(temporary.name) / "home"
        self.home.mkdir()
        for name, value in (
            ("ROOT", self.root),
            ("repository_native_enabled", lambda packages: True),
            ("load_package_model", lambda: type("Model", (), {"packages": ()})()),
            ("validate", lambda *args, **kwargs: None),
            ("merge_config", lambda *args, **kwargs: None),
            ("cli_available", lambda: True),
        ):
            patcher = patch.object(installer, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)
        home_patcher = patch.object(Path, "home", return_value=self.home)
        home_patcher.start()
        self.addCleanup(home_patcher.stop)
        self.version("1.0.0")

    def version(self, version: str) -> None:
        for package in MIGRATION_PACKAGES:
            root = self.root / ".codex-plugin" / package
            (root / ".codex-plugin").mkdir(parents=True, exist_ok=True)
            (root / ".codex-plugin/plugin.json").write_text(json.dumps({"name": package, "version": version}))
            (root / "payload").write_text(version)

    def cli(self, *args: str, **kwargs: object) -> str:
        if args[:3] == ("plugin", "marketplace", "add"):
            # Like the real CLI: register [marketplaces.ycc] in config.toml.
            config = self.home / ".codex/config.toml"
            config.parent.mkdir(parents=True, exist_ok=True)
            git = args[3].startswith("https:")
            entry = (
                f'source_type = "git"\nsource = "{args[3]}"\nref = "main"\n'
                if git
                else f'source_type = "local"\nsource = "{args[3]}"\n'
            )
            text = config.read_text() if config.exists() else ""
            if "ycc" not in tomllib.loads(text).get("marketplaces", {}):
                config.write_text(text + f"\n[marketplaces.ycc]\n{entry}")
            return ""
        if args[:2] != ("plugin", "add"):
            return ""
        package = args[2].split("@")[0]
        source = self.root / ".codex-plugin" / package
        version = json.loads((source / ".codex-plugin/plugin.json").read_text())["version"]
        cache = self.home / ".codex/plugins/cache/ycc" / package / version
        if cache.exists():
            shutil.rmtree(cache)
        shutil.copytree(source, cache)
        return self.report(package, version, cache)

    @staticmethod
    def report(package: str, version: str, cache: Path) -> str:
        """Mirror real `codex plugin add <pkg>@ycc --json` stdout (codex-cli 0.163.0)."""
        return json.dumps(
            {
                "pluginId": f"{package}@ycc",
                "name": package,
                "marketplaceName": "ycc",
                "version": version,
                "installedPath": str(cache),
                "authPolicy": "ON_INSTALL",
            }
        )

    def snapshot(self) -> dict[str, bytes]:
        return {str(path.relative_to(self.home)): path.read_bytes() for path in self.home.rglob("*") if path.is_file()}

    def test_cli_upgrade_rejects_edited_old_version_before_any_mutation(self) -> None:
        with patch.object(installer, "cli", side_effect=self.cli):
            installer.install("local")
        old = self.home / ".codex/plugins/cache/ycc/ycc/1.0.0/payload"
        old.write_text("my edit")
        self.version("2.0.0")
        before = self.snapshot()
        with patch.object(installer, "cli") as cli:
            with self.assertRaisesRegex(ValueError, "edited or foreign"):
                installer.install("local")
            cli.assert_not_called()
        self.assertEqual(self.snapshot(), before)
        installer.remove(False)
        self.assertEqual(old.read_text(), "my edit")

    def test_cli_upgrade_keeps_original_fingerprint_for_untouched_versions(self) -> None:
        with patch.object(installer, "cli", side_effect=self.cli):
            installer.install("local")
            original = installer.load_state()["caches"]
            self.version("2.0.0")
            installer.install("local")
        current = installer.load_state()["caches"]
        for key, fingerprint in original.items():
            self.assertEqual(current[key], fingerprint)
        self.assertEqual(len(current), 4)

    def test_cli_upgrade_keeps_recorded_snapshot_edited_while_cli_runs(self) -> None:
        """An edit to a recorded older snapshot during `plugin add` is never adopted as ours."""
        old = self.home / ".codex/plugins/cache/ycc/ycc/1.0.0/payload"

        def editing_cli(*args: str, **kwargs: object) -> str:
            output = self.cli(*args, **kwargs)
            if args[:3] == ("plugin", "add", "ycc@ycc"):
                old.write_text("my edit")
            return output

        with patch.object(installer, "cli", side_effect=self.cli):
            installer.install("local")
        original = installer.load_state()["caches"]["plugins/cache/ycc/ycc/1.0.0"]
        self.version("2.0.0")
        with patch.object(installer, "cli", side_effect=editing_cli):
            installer.install("local")
        self.assertEqual(installer.load_state()["caches"]["plugins/cache/ycc/ycc/1.0.0"], original)
        with patch.object(installer, "cli", return_value=""):
            installer.remove(True)
        self.assertEqual(old.read_text(), "my edit")

    def test_cli_unproven_output_records_no_new_snapshot(self) -> None:
        def silent_cli(*args: str, **kwargs: object) -> str:
            self.cli(*args, **kwargs)
            return "not json"

        with patch.object(installer, "cli", side_effect=silent_cli):
            installer.install("local")
        self.assertEqual(installer.load_state()["caches"], {})

    def test_cli_version_differing_from_checkout_refreshes_and_removes_cleanly(self) -> None:
        """`--mode repo` can fetch another version than the checkout; repeated installs must track it."""

        def fetching_cli(*args: str, **kwargs: object) -> str:
            if args[:2] != ("plugin", "add"):
                return ""
            package = args[2].split("@")[0]
            cache = self.home / ".codex/plugins/cache/ycc" / package / "1.0.1"
            if cache.exists():
                shutil.rmtree(cache)
            (cache / ".codex-plugin").mkdir(parents=True)
            (cache / ".codex-plugin/plugin.json").write_text(json.dumps({"name": package, "version": "1.0.1"}))
            (cache / "payload").write_text(self.fetched)
            return self.report(package, "1.0.1", cache)

        with patch.object(installer, "cli", side_effect=fetching_cli):
            for self.fetched in ("first", "second", "third"):
                installer.install("repo")
            for package in MIGRATION_PACKAGES:
                key = f"plugins/cache/ycc/{package}/1.0.1"
                self.assertEqual(
                    installer.load_state()["caches"][key],
                    installer.inventory(self.home / ".codex" / key),
                )
            installer.remove(True)
        self.assertFalse((self.home / ".codex/plugins/cache/ycc").exists())
        self.assertFalse(installer.state_path().exists())

    def test_missing_cli_fails_clearly_before_any_mutation(self) -> None:
        before = self.snapshot()
        with (
            patch.object(installer, "cli_available", return_value=False),
            patch.object(installer, "cli") as cli,
            self.assertRaisesRegex(ValueError, r"Codex CLI with 'codex plugin' \(Codex >= 0.160\) is required"),
        ):
            installer.install("local")
        cli.assert_not_called()
        self.assertEqual(self.snapshot(), before)
        self.assertFalse(installer.state_path().exists())

    def test_install_dry_run_previews_cli_calls_without_cli_or_writes(self) -> None:
        before = self.snapshot()
        paths = set(self.home.rglob("*"))
        out = io.StringIO()
        with (
            patch.object(installer, "cli_available", return_value=False),
            patch.object(installer, "cli") as cli,
            patch.object(installer, "merge_config") as merge,
            redirect_stdout(out),
        ):
            installer.install("local", dry_run=True)
        cli.assert_not_called()
        self.assertEqual(self.snapshot(), before)
        self.assertEqual(set(self.home.rglob("*")), paths)
        self.assertFalse(installer.state_path().exists())
        self.assertIn(f"would run: codex plugin marketplace add {self.root}", out.getvalue())
        for package in MIGRATION_PACKAGES:
            self.assertIn(f"would run: codex plugin add {package}@ycc --json", out.getvalue())
        self.assertTrue(merge.call_args.kwargs["dry_run"])

    def test_install_dry_run_mirrors_the_real_calls_when_registered(self) -> None:
        with patch.object(installer, "cli", side_effect=self.cli):
            installer.install("local")
        out = io.StringIO()
        with patch.object(installer, "cli") as cli, redirect_stdout(out):
            installer.install("local", dry_run=True)
        cli.assert_not_called()
        # The real run re-adds the (already registered) marketplace; only ownership is new-only.
        self.assertIn(f"would run: codex plugin marketplace add {self.root}", out.getvalue())
        self.assertNotIn("would record marketplace ycc ownership", out.getvalue())
        self.assertIn("would run: codex plugin add ycc@ycc --json", out.getvalue())

    def test_mcp_only_install_adds_only_ycc_mcp_and_removal_keeps_ycc(self) -> None:
        calls: list[tuple[str, ...]] = []

        def recording_cli(*args: str, **kwargs: object) -> str:
            calls.append(args)
            return self.cli(*args, **kwargs)

        with patch.object(installer, "cli", side_effect=recording_cli):
            installer.install("local")
            calls.clear()
            installer.install("local", ("ycc-mcp",))
            self.assertIn(("plugin", "add", "ycc-mcp@ycc", "--json"), calls)
            self.assertNotIn(("plugin", "add", "ycc@ycc", "--json"), calls)
            calls.clear()
            installer.remove(True, ("ycc-mcp",))
        self.assertIn(("plugin", "remove", "ycc-mcp@ycc"), calls)
        self.assertNotIn(("plugin", "marketplace", "remove", "ycc"), calls)
        state = installer.load_state()
        self.assertEqual(state["packages"], ["ycc"])
        self.assertEqual(list(state["caches"]), ["plugins/cache/ycc/ycc/1.0.0"])
        self.assertIn("marketplace", state)
        self.assertTrue((self.home / ".codex/plugins/cache/ycc/ycc/1.0.0").is_dir())
        self.assertFalse((self.home / ".codex/plugins/cache/ycc/ycc-mcp").exists())

    def test_selected_packages_rejects_unknown_names(self) -> None:
        self.assertEqual(installer.selected_packages(None), MIGRATION_PACKAGES)
        self.assertEqual(installer.selected_packages("ycc-mcp,ycc"), ("ycc", "ycc-mcp"))
        for names in ("ycc-hooks", ",", ""):
            with self.subTest(names=names), self.assertRaisesRegex(ValueError, "unknown native Codex packages"):
                installer.selected_packages(names)

    def test_verified_toml_rejects_invalid_text_without_writing(self) -> None:
        config = self.home / "config.toml"
        config.write_text("model = 'mine'\n")
        with self.assertRaisesRegex(ValueError, "cannot update"):
            installer.write_verified_toml(config, "[broken")
        self.assertEqual(config.read_text(), "model = 'mine'\n")

    def test_remove_dry_run_previews_owned_caches_and_marketplace_without_writes(self) -> None:
        with patch.object(installer, "cli", side_effect=self.cli):
            installer.install("local")
        before = self.snapshot()
        paths = set(self.home.rglob("*"))
        out = io.StringIO()
        with (
            patch.object(installer, "cli") as cli,
            patch.object(installer, "merge_config") as merge,
            redirect_stdout(out),
        ):
            installer.remove(True, dry_run=True)
        cli.assert_not_called()
        self.assertEqual(self.snapshot(), before)
        self.assertEqual(set(self.home.rglob("*")), paths)
        for package in MIGRATION_PACKAGES:
            cache = self.home / ".codex/plugins/cache/ycc" / package / "1.0.0"
            self.assertIn(f"would remove native cache {cache}", out.getvalue())
        self.assertIn("would remove /marketplaces/ycc", out.getvalue())
        self.assertIn("would remove ownership state", out.getvalue())
        self.assertTrue(merge.call_args.kwargs["dry_run"])

    def test_remove_dry_run_lists_cli_removals_without_codex_or_a_probe(self) -> None:
        with patch.object(installer, "cli", side_effect=self.cli):
            installer.install("local")
        config = self.home / ".codex/config.toml"
        before = self.snapshot()
        out, err = io.StringIO(), io.StringIO()
        with (
            patch.object(installer, "cli") as cli,
            patch.object(installer, "cli_available", side_effect=AssertionError("probed codex")),
            patch.object(shutil, "which", return_value=None),
            patch.object(subprocess, "run", side_effect=AssertionError("ran a process")),
            patch.object(installer, "merge_config"),
            patch.object(sys, "argv", ["codex_install.py", "remove", "--dry-run"]),
            redirect_stdout(out),
            redirect_stderr(err),
        ):
            code = installer.main()
        self.assertEqual(code, 0, err.getvalue())
        cli.assert_not_called()
        self.assertEqual(self.snapshot(), before)
        self.assertTrue(config.exists())
        for package in MIGRATION_PACKAGES:
            self.assertIn(f"[dry-run] would run: codex plugin remove {package}@ycc", out.getvalue())
        self.assertIn("[dry-run] would run: codex plugin marketplace remove ycc", out.getvalue())

    def test_remove_dry_run_retains_edited_and_foreign_snapshots(self) -> None:
        with patch.object(installer, "cli", side_effect=self.cli):
            installer.install("local")
        cache_root = self.home / ".codex/plugins/cache/ycc"
        (cache_root / "ycc/1.0.0/payload").write_text("my edit")
        foreign = cache_root / "ycc-mcp/9.9.9"
        foreign.mkdir()
        (foreign / "payload").write_text("foreign")
        before = self.snapshot()
        out = io.StringIO()
        with patch.object(installer, "merge_config") as merge, redirect_stdout(out):
            installer.remove(False, dry_run=True)
        self.assertEqual(self.snapshot(), before)
        self.assertIn("edited or foreign native snapshot", out.getvalue())
        self.assertIn("kept marketplace ycc", out.getvalue())
        self.assertNotIn("would remove /marketplaces/ycc", out.getvalue())
        merge.assert_not_called()

    def test_remove_dry_run_without_state_creates_nothing(self) -> None:
        with patch.object(installer, "merge_config") as merge, patch.object(installer, "cli") as cli:
            installer.remove(True, dry_run=True)
        merge.assert_not_called()
        cli.assert_not_called()
        self.assertEqual(list(self.home.iterdir()), [])


class NativeSettingsSelectionTests(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        (self.root / ".codex-plugin/config").mkdir(parents=True)
        (self.root / ".codex-plugin/config/config.toml").write_text(SHIPPED, encoding="utf-8")
        patcher = patch.object(installer, "ROOT", self.root)
        patcher.start()
        self.addCleanup(patcher.stop)

    def run_main(self, *argv: str) -> tuple[int, str, str]:
        out, err = io.StringIO(), io.StringIO()
        with (
            patch.object(sys, "argv", ["codex_install.py", *argv]),
            redirect_stdout(out),
            redirect_stderr(err),
        ):
            code = installer.main()
        return code, out.getvalue(), err.getvalue()

    def test_list_entries_prints_native_plugin_keys(self) -> None:
        with patch.object(installer, "merge_config") as merge:
            code, out, _ = self.run_main("settings", "--groups", "plugins", "--list-entries")
        self.assertEqual(code, 0)
        self.assertEqual(out.split(), ["github@openai-curated", "cloudflare@openai-curated", "ycc@ycc", "ycc-mcp@ycc"])
        merge.assert_not_called()

    def test_entries_narrow_only_the_plugins_group(self) -> None:
        with patch.object(subprocess, "run") as run:
            with patch.object(installer, "merge_config", MERGE_CONFIG):
                code, _, err = self.run_main(
                    "settings", "--groups", "settings,plugins", "--remove", "--entries", "cloudflare@openai-curated"
                )
        self.assertEqual(code, 0, err)
        command = run.call_args.args[0]
        self.assertEqual(command[command.index("--groups") + 1], "settings,plugins")
        self.assertEqual(command[command.index("--entry-groups") + 1], "plugins")
        self.assertEqual(command[command.index("--entries") + 1], "cloudflare@openai-curated")
        self.assertIn("--remove", command)

    def test_settings_dry_run_forwards_selection_and_removal(self) -> None:
        for remove in (False, True):
            with self.subTest(remove=remove), patch.object(subprocess, "run") as run:
                with patch.object(installer, "merge_config", MERGE_CONFIG):
                    args = ["settings", "--groups", "plugins", "--entries", "ycc@ycc", "--dry-run"]
                    if remove:
                        args.append("--remove")
                    code, _, err = self.run_main(*args)
                self.assertEqual(code, 0, err)
                command = run.call_args.args[0]
                self.assertIn("--dry-run", command)
                self.assertEqual("--remove" in command, remove)
                self.assertEqual(command[command.index("--entries") + 1], "ycc@ycc")

    def test_settings_dry_run_reports_changes_without_config_state_or_backups(self) -> None:
        home = self.root / "home"
        home.mkdir()
        destination = home / ".codex/config.toml"
        state = home / ".config/ycc/managed-config-state.json"

        def merge_in_process(command: list[str], *, check: bool) -> None:
            with patch.object(sys, "argv", command[1:]), patch.object(managed_config, "STATE_PATH", state):
                self.assertEqual(managed_config.main(), 0)

        with (
            patch.object(Path, "home", return_value=home),
            patch.object(installer, "merge_config", MERGE_CONFIG),
            patch.object(subprocess, "run", side_effect=merge_in_process),
        ):
            code, out, err = self.run_main("settings", "--groups", "settings", "--dry-run")
            self.assertEqual(code, 0, err)
            self.assertIn("would set /model", out)
            self.assertEqual(list(home.iterdir()), [])
            code, _, err = self.run_main("settings", "--groups", "settings")
            self.assertEqual(code, 0, err)
            before = {path: path.read_bytes() for path in home.rglob("*") if path.is_file()}
            paths = set(home.rglob("*"))
            code, out, err = self.run_main("settings", "--groups", "settings", "--remove", "--dry-run")
            self.assertEqual(code, 0, err)
            self.assertIn("would remove /model", out)
        self.assertTrue(destination.is_file())
        self.assertTrue(state.is_file())
        self.assertEqual({path: path.read_bytes() for path in home.rglob("*") if path.is_file()}, before)
        self.assertEqual(set(home.rglob("*")), paths)

    def test_native_install_dry_run_is_forwarded(self) -> None:
        with patch.object(installer, "install") as install:
            code, _, err = self.run_main("install", "--packages", "ycc", "--dry-run")
        self.assertEqual(code, 0, err)
        install.assert_called_once_with("local", ("ycc",), dry_run=True)

    def test_remove_dry_run_and_packages_are_forwarded_without_probing_the_cli(self) -> None:
        with patch.object(installer, "remove") as remove, patch.object(installer, "cli_available") as probe:
            code, _, err = self.run_main("remove", "--packages", "ycc-mcp", "--dry-run")
        self.assertEqual(code, 0, err)
        probe.assert_not_called()
        remove.assert_called_once_with(True, ("ycc-mcp",), dry_run=True)

    def test_real_remove_still_probes_the_cli(self) -> None:
        with patch.object(installer, "remove") as remove, patch.object(installer, "cli_available", return_value=False):
            code, _, err = self.run_main("remove", "--packages", "ycc-mcp")
        self.assertEqual(code, 0, err)
        remove.assert_called_once_with(False, ("ycc-mcp",), dry_run=False)

    def test_without_entries_all_native_keys_are_selected(self) -> None:
        with patch.object(installer, "merge_config") as merge:
            installer.settings("settings,plugins", remove=False, force=False)
        groups, text, entries = merge.call_args.args
        self.assertEqual(entries, ["github@openai-curated", "cloudflare@openai-curated", "ycc@ycc", "ycc-mcp@ycc"])
        self.assertNotIn("local-ycc-plugins", text)

    def test_settings_group_alone_passes_no_entries(self) -> None:
        with patch.object(installer, "merge_config") as merge:
            installer.settings("settings", remove=False, force=False)
        self.assertIsNone(merge.call_args.args[2])

    def test_unknown_or_unselectable_plugins_exit_2_without_merging(self) -> None:
        cases = (
            ("--groups", "plugins", "--entries", "ycc@local-ycc-plugins"),
            ("--groups", "settings", "--entries", "ycc@ycc"),
            ("--groups", "plugins", "--entries", ","),
        )
        for args in cases:
            with self.subTest(args=args), patch.object(installer, "merge_config") as merge:
                code, _, err = self.run_main("settings", *args)
                self.assertEqual(code, 2)
                self.assertIn("unknown plugins", err)
                merge.assert_not_called()


if __name__ == "__main__":
    unittest.main()
