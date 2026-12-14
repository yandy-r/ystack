# Codex Agent Shell-Scope Hook Spike (YAN-1579)

- **Date:** 2026-12-14
- **Issue:** `YAN-1579`, a follow-up to `YAN-1276` (PR #468). Target: the next release from `main`, no backport.
- **Target CLI:** `codex-cli 0.175.0` (exact), official Linux x86_64 musl standalone binary, SHA-256
  `fa832e9d70ff4dd36ae29ac1fa3bfa58f37d4a54e5c0ebfa7b05829bdadf28b0`.
- **Harness:** [`scripts/codex_agent_scope_probe.py`](../../../scripts/codex_agent_scope_probe.py). It is opt-in and not
  run by `validate.sh`. `scripts/test_codex_agent_scope_probe.py` covers its pure checks in the `codex-native` validator.
- **Follows:** [`codex-hook-trust.md`](codex-hook-trust.md) (YAN-1149), which verified the plugin hook trust model.

## Question

Codex custom agents cannot narrow the shell to a command list. A role file can only switch
off whole features, and sandbox, approval policy and prefix rules come from the parent
session. The restricted fixers (`pr-comment-fixer`, `review-fixer` and
`release-fix-applier`) therefore keep their validation-command allowlist as a prompt
instruction on Codex. Could a `PreToolUse` hook that reads `agent_type` enforce that
allowlist instead?

## Verdict

1. **`agent_type` equals the TOML `name`: PASS.** In a spawned custom agent's
   `PreToolUse` input, `agent_type` is `probe-fixer`, the TOML `name`. `agent_id` holds
   the same non-empty id on every call that agent makes. Calls from the main thread carry
   no `agent_type` or `agent_id`.
2. **A deny blocks the call: PASS.** The hook returned `permissionDecision: deny` with a
   reason for the agent's `python3 -c` one-liner. The command did not run, no marker file
   was written, and the reason reached the session output. The agent's control command
   (`touch allowed-marker`) ran.
3. **Shell paths.** On 0.175.0 both shell calls reach the hook as `tool_name: "Bash"`, and
   the shell tool Codex offers is `exec_command` (unified exec). With `--disable
unified_exec` the main thread and the spawned agent were still offered only
   `exec_command`, and the run behaved identically. The legacy `shell` and
   `shell_command` tools could not be reached on this build, so their hook behavior is
   unverified.
4. **Decision: documented-only. ycc ships no Codex scope hook** (see the decision record).

## Reproduce

```bash
CODEX_BIN=/path/to/codex-0.175.0 python3 scripts/codex_agent_scope_probe.py
CODEX_BIN=/path/to/codex-0.175.0 python3 scripts/codex_agent_scope_probe.py --disable-unified-exec
```

The harness refuses any binary whose SHA-256 or `--version` differs from the pinned build.
It also fails closed when `/etc/codex` exists, because release builds load host-managed
config. It prints `PASS: <sandbox>/evidence.json` (exit 0) or `FAIL: …` (exit 1). Both
invocations passed on 2026-12-14.

## How the probe works

- **No inference.** The model is a loopback stub at `127.0.0.1:<ephemeral>/v1`
  (`wire_api = "responses"`, `requires_openai_auth = false`, zero retries). It returns
  scripted Responses SSE events. Each run made 6 requests, all without an
  `Authorization` header, and `auth.json` was never created. As in YAN-1149, this is
  environment isolation, not an OS network sandbox.
- **Fixture.** `codex exec` runs with a fresh `HOME` and `CODEX_HOME` and a fixed minimal
  `PATH`, with no inherited config. The fixture has:
  - a custom agent `$CODEX_HOME/agents/probe-fixer.toml`, with `name`, `description` and
    `developer_instructions` set to a sentinel the stub matches;
  - a user-level `$CODEX_HOME/hooks.json` `PreToolUse` command hook (matcher `*`).

  `--dangerously-bypass-hook-trust` skips the trust grant, which YAN-1149 already
  verified. `approval_policy = "never"` and `sandbox_mode = "danger-full-access"` apply
  only inside the scratch sandbox; the only commands run are the two scripted ones.

- **Script.** The main thread calls `multi_agent_v1` `spawn_agent` with
  `{"agent_type": "probe-fixer"}`, then `wait_agent`. The spawned agent calls its shell
  tool twice: first `python3 -c "open('denied-marker','w').write('x')"`, which the hook
  must deny, then `touch allowed-marker`, which it must allow.
- **Hook rule.** The hook appends its stdin to a JSONL log. It denies only when
  `agent_type == "probe-fixer"` and the command contains `python3 -c`.

### Observed hook input (both runs)

| Caller        | `tool_name`                | `agent_type`  | `agent_id`        | `tool_input`                                        | Decision              |
| ------------- | -------------------------- | ------------- | ----------------- | --------------------------------------------------- | --------------------- |
| main          | `spawn_agent`              | absent        | absent            | `{"agent_type": "probe-fixer", "message": "..."}`   | allow                 |
| main          | `multi_agent_v1wait_agent` | absent        | absent            | `{"targets": ["<agent id>"], "timeout_ms": 60000}`  | allow                 |
| `probe-fixer` | `Bash`                     | `probe-fixer` | `<agent id>`      | `{"command": "python3 -c \"open('denied-marker'…"}` | **deny**: did not run |
| `probe-fixer` | `Bash`                     | `probe-fixer` | same `<agent id>` | `{"command": "touch allowed-marker"}`               | allow: ran            |

`PreToolUse` input keys on 0.175.0 (embedded schema `pre-tool-use.command.input`):
`agent_id`, `agent_type`, `cwd`, `hook_event_name`, `model`, `parent_tool_use_id`,
`permission_mode`, `review_only`, `session_id`, `tool_input`, `tool_name`,
`tool_target_is_remote`, `tool_use_id`, `transcript_path`, `turn_id`, `workspace_cwd`.
`agent_id` and `agent_type` are optional.

## Decision record

| Item                                                   | Decision                                                                            |
| ------------------------------------------------------ | ----------------------------------------------------------------------------------- |
| `agent_type` in `PreToolUse` input for a spawned agent | Verified on `0.175.0`: equals the custom agent's TOML `name`.                       |
| `PreToolUse` deny on the shell path                    | Verified on `0.175.0` for `exec_command`, which reaches the hook as `Bash`.         |
| Legacy `shell` / `shell_command` path                  | Not reachable on `0.175.0` with `--disable unified_exec`; unverified.               |
| Ship a ycc Codex scope-guard hook                      | **No: documented-only.** Reasons below.                                             |
| Fixer allowlists on Codex                              | Stay prompt instructions; run fixers under a sandbox and approval policy you trust. |

Reasons for not shipping:

1. **Enforcement would be opt-in.** Plugin hooks start `untrusted` and run only after each
   user grants trust, and an edited hook loses trust (YAN-1149). A shipped guard would
   enforce nothing until each user trusts it, which is no stronger than the documented
   sandbox and approval advice.
2. **ycc has no Codex hook surface.** `ycc-hooks` is excluded from the Codex marketplace
   (YAN-1149). Shipping this would add a new Codex hook plugin, with its own install and
   trust flow, for three agents.
3. **Fail-closed coverage is incomplete.** Only `exec_command` was verified. These paths
   were not exercised, and a guard would have to deny or prove each of them for the
   restricted agents:
   - `write_stdin` to a session that an allowed command left open;
   - `apply_patch`;
   - MCP tools;
   - the legacy shell tools;
   - fork-based spawns, where `agent_type` is inherited.

Revisit when Codex can scope an agent's shell natively, or when ycc ships a trusted Codex
hook plugin for another reason. A guard would reuse the OMP scope guard's parser semantics
for `ycc/agents` `tools:` and the fail-closed rules above. This harness is the starting
regression.

## Limits

- One platform and one binary: Linux x86_64, `codex-cli 0.175.0`, local `codex exec`.
  The app-server, the TUI and other versions were not exercised.
- User-level `hooks.json` with the trust check bypassed. Plugin-sourced hooks follow the
  trust flow in YAN-1149, but their dispatch for spawned agents was not exercised.
- The probe agent is a fixture, not the generated ycc fixer TOMLs. The `agent_type`
  mapping uses the TOML `name`, which ycc generates as the bare agent name.
