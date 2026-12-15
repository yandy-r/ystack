#!/usr/bin/env python3
"""Fixture-based structural checks for Codex catalogs, without running Codex."""

from __future__ import annotations

import copy
import json
import tempfile
import unittest
from dataclasses import replace
from pathlib import Path
from typing import Any
from unittest.mock import patch

import codex_marketplace as marketplace
import generate_codex_plugin as generator
import validate_codex_native as validator
from package_model import PackageModel, load_package_model


class CodexMarketplaceSchemaTests(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.path = self.root / generator.NATIVE_MARKETPLACE

    @staticmethod
    def catalog(source: object | None = None) -> dict[str, Any]:
        return {
            "name": "fixture",
            "plugins": [{"name": "fixture-plugin", "source": source or {"source": "local", "path": "./plugin"}}],
        }

    def write_catalog(self, catalog: object) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self.path.write_text(json.dumps(catalog), encoding="utf-8")

    def assert_invalid_catalog(self, catalog: Any, message: str) -> None:
        with self.assertRaisesRegex(ValueError, message):
            validator.check_catalog_structure(catalog, self.path)

    def test_supported_source_shapes_are_read_only(self) -> None:
        sources = (
            {"source": "local", "path": "./.codex-plugin/native"},
            {"source": "url", "url": "https://example.invalid/plugin.git"},
            {"source": "url", "url": "owner/repo", "path": "plugin", "sha": "immutable"},
            {"source": "git-subdir", "url": "https://example.invalid/fixture.git", "path": "./plugin", "ref": "main"},
            {
                "source": "npm",
                "package": "@fixture/plugin",
                "version": "^1.0.0",
                "registry": "https://registry.npmjs.org",
            },
        )
        for source in sources:
            with self.subTest(source=source):
                before = copy.deepcopy(source)
                self.assertIs(marketplace.validate_marketplace_source(source), source)
                validator.check_catalog_structure(self.catalog(source), self.path)
                self.assertEqual(source, before)

    def test_source_tag_and_shape_failures(self) -> None:
        cases: tuple[tuple[object, str], ...] = (
            ("./plugin", "source must be an object"),
            ({}, "source tag must be a string"),
            ({"source": []}, "source tag must be a string"),
            ({"source": "github", "repo": "owner/repo"}, "unsupported source tag 'github'"),
            ({"source": "local"}, "missing required source fields"),
            ({"source": "local", "path": None}, "missing required source fields"),
            ({"source": "local", "path": 7}, "path.*non-empty string"),
            ({"source": "local", "path": " "}, "path.*non-empty string"),
            ({"source": "local", "path": "/absolute"}, "path must start with"),
            ({"source": "local", "path": "./../escape"}, "marketplace root"),
            ({"source": "local", "path": "./plugin", "url": "https://example.invalid"}, "unsupported source fields"),
            ({"source": "url"}, "missing required source fields"),
            ({"source": "url", "url": False}, "url.*non-empty string"),
            ({"source": "url", "url": "not-a-git-source"}, "supported git source"),
            ({"source": "url", "url": "./../escape.git"}, "relative url.*marketplace root"),
            ({"source": "url", "url": "../escape.git"}, "relative url.*marketplace root"),
            ({"source": "url", "url": "..\\escape.git"}, "relative url.*marketplace root"),
            ({"source": "git-subdir", "url": "../escape.git", "path": "plugin"}, "relative url.*marketplace root"),
            ({"source": "url", "url": "https://example.invalid/plugin.git", "ref": []}, "ref.*must be a string"),
            ({"source": "git-subdir", "url": "https://example.invalid/fixture.git"}, "missing required source fields"),
            (
                {"source": "git-subdir", "url": "https://example.invalid/fixture.git", "path": []},
                "path.*non-empty",
            ),
            (
                {"source": "git-subdir", "url": "https://example.invalid/fixture.git", "path": "../escape"},
                "repository root",
            ),
            ({"source": "npm"}, "missing required source fields"),
            ({"source": "npm", "package": "@scope"}, "invalid package name"),
            ({"source": "npm", "package": "plugin", "version": "file:./local"}, "version must use the registry"),
            (
                {"source": "npm", "package": "plugin", "registry": "http://registry.example.invalid"},
                "registry must be an HTTPS URL",
            ),
            (
                {"source": "npm", "package": "plugin", "registry": "https://registry.example.invalid?next=1"},
                "registry must be an HTTPS URL",
            ),
            (
                {"source": "npm", "package": "plugin", "registry": "https://registry.example.invalid#readme"},
                "registry must be an HTTPS URL",
            ),
            ({"source": "npm", "package": "plugin", "registry": "https://registry.example.invalid?"}, "registry"),
            ({"source": "npm", "package": "plugin", "registry": "https://registry.example.invalid#"}, "registry"),
            (
                {"source": "npm", "package": "plugin", "registry": "https://host:notaport"},
                "registry port must be a valid port number",
            ),
            (
                {"source": "npm", "package": "plugin", "registry": "https://registry.example.invalid:99999"},
                "registry port must be a valid port number",
            ),
            (
                {"source": "npm", "package": "plugin", "registry": "https://registry.example .invalid"},
                "registry must name a valid host",
            ),
            (
                {"source": "npm", "package": "plugin", "registry": "https://host:notaport/99999/space"},
                "registry port must be a valid port number",
            ),
            ({"source": "url", "url": "owner/.git"}, "supported git source"),
            ({"source": "url", "url": "owner/"}, "supported git source"),
            ({"source": "git-subdir", "url": "owner/.git", "path": "plugin"}, "supported git source"),
            (
                {"source": "npm", "package": "plugin", "registry": "https://registry.example%20.invalid"},
                "registry must name a valid host",
            ),
        )
        for source, message in cases:
            with self.subTest(source=source):
                # Do not use the fixture's default source for the deliberately empty object.
                catalog = {"name": "fixture", "plugins": [{"name": "fixture-plugin", "source": source}]}
                self.assert_invalid_catalog(catalog, message)

    def test_catalog_structural_failures(self) -> None:
        entry = self.catalog()["plugins"][0]
        cases: tuple[tuple[object, str], ...] = (
            ([], "catalog must be a JSON object"),
            ({"plugins": []}, "name must be a non-empty string"),
            ({"name": [], "plugins": []}, "name must be a non-empty string"),
            ({"name": "fixture"}, "plugins must be a list"),
            ({"name": "fixture", "plugins": {}}, "plugins must be a list"),
            ({"name": "fixture", "plugins": [None]}, "expected an object"),
            ({"name": "fixture", "plugins": [{"name": []}]}, "name must be a non-empty string"),
            ({"name": "fixture", "plugins": [entry, entry]}, "duplicate plugin name"),
            ({"name": "fixture", "plugins": [], "interface": []}, "interface must be an object"),
            ({"name": "fixture", "plugins": [], "interface": {"displayName": 2}}, "displayName.*non-empty string"),
            ({"name": "fixture", "plugins": [{**entry, "policy": []}]}, "policy must be an object"),
            (
                {"name": "fixture", "plugins": [{**entry, "policy": {"installation": []}}]},
                "invalid policy installation",
            ),
            (
                {"name": "fixture", "plugins": [{**entry, "policy": {"authentication": "INVALID"}}]},
                "invalid policy authentication",
            ),
            ({"name": "fixture", "plugins": [{**entry, "category": []}]}, "category.*non-empty string"),
        )
        for catalog, message in cases:
            with self.subTest(catalog=catalog):
                self.assert_invalid_catalog(catalog, message)

    def test_catalog_diagnostic_includes_path(self) -> None:
        with self.assertRaises(ValueError) as caught:
            validator.check_catalog_structure({"name": "fixture", "plugins": [{"name": "bad"}]}, self.path)
        self.assertIn(str(self.path), str(caught.exception))
        self.assertIn("bad", str(caught.exception))

    def test_emitted_builders_remain_valid_and_unchanged(self) -> None:
        catalog = generator.build_native_marketplace(load_package_model().packages)
        before = copy.deepcopy(catalog)
        validator.check_catalog_structure(catalog, self.path)
        self.assertEqual(catalog, before)

    def test_native_gate_checks_structure_before_model_equality(self) -> None:
        self.write_catalog({"name": "ycc", "plugins": [{"name": [], "source": {"source": "github"}}]})
        with self.assertRaisesRegex(ValueError, "name must be a non-empty string"):
            validator.check_catalog(self.root, ())

    def test_native_gate_still_requires_exact_model_catalog(self) -> None:
        self.write_catalog({"name": "ycc", "plugins": [], "unexpected": "drift"})
        with self.assertRaisesRegex(ValueError, "model-driven native catalog"):
            validator.check_catalog(self.root, ())

    @staticmethod
    def model_with_listed(*names: str) -> PackageModel:
        model = load_package_model()
        listed = set(names)
        packages = tuple(
            replace(
                package,
                runtimes=tuple(
                    replace(entry, listed=package.key in listed) if entry.runtime == "codex" else entry
                    for entry in package.runtimes
                ),
            )
            for package in model.packages
        )
        return replace(model, packages=packages)

    def test_validator_follows_listing_state(self) -> None:
        for listed in (("ycc", "ycc-mcp"), ("ycc",), ()):
            with self.subTest(listed=listed), tempfile.TemporaryDirectory() as tmp:
                repo = Path(tmp) / "repo"
                model = self.model_with_listed(*listed)
                with (
                    patch.object(generator, "load_package_model", return_value=model),
                    patch.object(validator, "load_package_model", return_value=model),
                ):
                    generator.write_all(repo, dry_run=False)
                    self.assertEqual(generator.run_check(repo), 0)
                    validator.validate(repo)
                catalog = validator.load_json(repo / generator.NATIVE_MARKETPLACE)
                self.assertEqual([entry["name"] for entry in catalog["plugins"]], list(listed))

    def test_validator_rejects_an_emitted_excluded_package(self) -> None:
        generator.write_all(self.root, dry_run=False)
        validator.validate(self.root)
        (self.root / ".codex-plugin/ycc-hooks").mkdir()
        with self.assertRaisesRegex(ValueError, "ineligible native package"):
            validator.validate(self.root)


if __name__ == "__main__":
    unittest.main()
