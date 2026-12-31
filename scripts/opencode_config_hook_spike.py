"""Shared OpenCode V2 server helpers for the npm package and sensitive guard smoke tests."""

from __future__ import annotations

import base64
import json
import subprocess
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

from opencode_config_hook_checks import PASSWORD, free_port, stop, track


class Api:
    """Direct HTTP equivalent of `opencode api --server <private URL>`."""

    def __init__(self, port: int, directory: Path) -> None:
        """Bind to the private server port and the resolved scenario location."""
        self.base = f"http://127.0.0.1:{port}"
        self.directory = directory
        self.headers = {"Authorization": "Basic " + base64.b64encode(f"opencode:{PASSWORD}".encode()).decode()}

    def request(
        self, path: str, body: dict[str, Any] | None = None, scoped: bool = False, method: str | None = None
    ) -> Any:
        """Fetch JSON or submit a JSON body to the private OpenCode server.

        The method defaults to GET, or POST when a body is given.
        """
        query = "?" + urllib.parse.urlencode({"location[directory]": str(self.directory)}) if scoped else ""
        data = json.dumps(body).encode() if body is not None else None
        request = urllib.request.Request(
            self.base + path + query,
            data=data,
            headers={**self.headers, "Content-Type": "application/json"},
            method=method,
        )
        try:
            with urllib.request.urlopen(request, timeout=15) as response:
                raw = response.read()
                return json.loads(raw) if raw else None
        except urllib.error.HTTPError as error:
            raise SystemExit(f"FAIL {path}: HTTP {error.code}: {error.read()[:500]!r}") from error

    def items(self, component: str) -> list[dict[str, Any]]:
        """List one registry from the location-scoped response envelope."""
        response = self.request(f"/api/{component}", scoped=True)
        if response.get("location", {}).get("directory") != str(self.directory):
            raise SystemExit(f"FAIL wrong location: {response.get('location')}")
        if not isinstance(response.get("data"), list):
            raise SystemExit(f"FAIL invalid {component} envelope")
        data: list[dict[str, Any]] = response["data"]
        return data


def run_env(lab: Path) -> dict[str, str]:
    """Return the allowlisted environment for CLI probes and scenario servers."""
    env = {
        "PATH": "/usr/local/bin:/usr/bin:/bin",
        "HOME": str(lab / "home"),
        "TMPDIR": str(lab / "tmp"),
        "OPENCODE_DB": str(lab / "data/opencode.db"),
        "OPENCODE_SERVER_PASSWORD": PASSWORD,
        "OPENCODE_DISABLE_MODELS_FETCH": "1",
        "OPENCODE_DISABLE_FFF": "1",
        "OPENCODE_FILEWATCHER_DISABLE": "1",
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_CONFIG_GLOBAL": "/dev/null",
        "GIT_TERMINAL_PROMPT": "0",
    }
    for name in ("CONFIG", "DATA", "STATE", "CACHE", "RUNTIME"):
        env[f"XDG_{name}_HOME" if name != "RUNTIME" else "XDG_RUNTIME_DIR"] = str(lab / name.lower())
    return env


class Scenario:
    """Fresh process/config/project for each scenario; bounded process group."""

    def __init__(self, lab: Path, binary: str, name: str, config: dict[str, Any]) -> None:
        """Write scenario config files and start its private server process group."""
        self.lab, self.name = lab, name
        self.work = lab / "work" / name
        self.work.mkdir(parents=True)
        target = lab / "config/opencode/opencode.json"
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(json.dumps({"update": "disable", "snapshots": False, **config}, indent=2))
        # Retain a fixture-only config copy; no user config is copied.
        (self.work / "config-used.json").write_text(target.read_text())
        self.api = Api(free_port(), self.work)
        self.log = (lab / f"server-{name}.log").open("wb")
        self.process = subprocess.Popen(
            [
                "timeout",
                "-k",
                "3",
                "120",
                binary,
                "serve",
                "--hostname",
                "127.0.0.1",
                "--port",
                self.api.base.rsplit(":", 1)[1],
                "--print-logs",
            ],
            cwd=self.work,
            env=run_env(lab),
            stdout=self.log,
            stderr=subprocess.STDOUT,
            start_new_session=True,
        )
        track(lab, self.process.pid, True)

    def ready(self) -> None:
        """Wait for the scenario's built-in skill config plugin to appear."""
        deadline = time.monotonic() + 35
        while time.monotonic() < deadline:
            if self.process.poll() is not None:
                raise SystemExit(f"FAIL {self.name} server exited")
            try:
                # HTTP readiness is not plugin readiness. V2 initially serves empty arrays.
                plugins = self.api.items("plugin")
                if any(p.get("id") == "opencode.config.skill" for p in plugins):
                    return
            except (OSError, TimeoutError):
                pass
            time.sleep(0.25)
        raise SystemExit(f"FAIL {self.name}: runtime did not finish booting")

    def close(self) -> None:
        """Terminate the scenario process group and close its server log."""
        stop(self.lab, self.process)
        self.log.close()

    def capture(self) -> dict[str, Any]:
        """Capture plugin, agent, command, skill, and MCP inventories."""
        data = {key: self.api.items(key) for key in ("plugin", "agent", "command", "skill", "mcp")}
        (self.lab / f"{self.name}.json").write_text(json.dumps(data, indent=2))
        return data
