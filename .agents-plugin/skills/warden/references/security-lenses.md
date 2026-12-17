# Security Lenses

## Contents

- Audit pre-pass
- Categories
- Severity guide
- Rejection checklist

Warden's scanner checklist. Put the selected categories (all, or `--focus`) and the
audit pre-pass results into each scanner brief, together with finding-hunt.md >
Finding schema. Categories follow the OWASP Top 10 and the CWE Top 25.

## Audit pre-pass

The parent runs these before Phase 2, from `REPO_ROOT`, only for manifests that exist
and tools that are installed. Each is read-only; never pass a fix flag.

| Ecosystem     | Read-only command                                                                                                                                                                                                                          |
| ------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Any           | `osv-scanner scan source --format json -r .` (or `osv-scanner --format json -r .` on older versions)                                                                                                                                       |
| npm/pnpm/yarn | `npm audit --json` / `pnpm audit --json` / `yarn npm audit --json`                                                                                                                                                                         |
| Python        | `pip-audit -r requirements.txt -f json` (no `--fix`)                                                                                                                                                                                       |
| Go            | `govulncheck -json ./...`                                                                                                                                                                                                                  |
| Rust          | `cargo audit --json`                                                                                                                                                                                                                       |
| Secrets       | `gitleaks detect --redact --report-format json --report-path "$WORKDIR/gitleaks.json"` (scans tracked files and history, values redacted). Never run a scanner that prints raw secret values (for example `trufflehog` without redaction). |

When no tool applies to a manifest (none installed for its ecosystem), say so in the
plan's Notes line (`Audit pre-pass: no tool for requirements.txt`) and fall back to the OSV API for direct dependencies: `POST
https://api.osv.dev/v1/query` with `{"package": {"name": …, "ecosystem": …},
"version": …}` (read-only). Without network access, list the skip only.

Without gitleaks, scanners review tracked files for secrets and the Notes line says
`git history not scanned for secrets`.

Keep only vulnerabilities in direct or reachable dependencies, and check whether the
vulnerable function is used when the tool reports it. One issue per package; list its
advisories (GHSA, CVE ids) in the body.

## Categories

The rule names in each row are the complete list for that category: use one of
them exactly, or `<category>-other` when none fits. Never coin a rule name; the
fingerprint depends on it.

| Category (`--focus` key) | Look for (**rules**: the closed list)                                                                                                                                                                                                                                                                    |
| ------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `injection`              | SQL, NoSQL, shell, LDAP, template, or header injection from untrusted input; string-built queries; `eval`; `exec` with a shell (`sql-injection`, `command-injection`, `template-injection`, `nosql-injection`, `ldap-injection`, `header-injection`, `code-eval`)                                        |
| `authn`                  | missing authentication on routes, weak password storage (not argon2/bcrypt/scrypt), session fixation, JWT `alg: none` or unverified signatures, long-lived tokens (`missing-authn`, `weak-password-hash`, `jwt-unverified`, `session-fixation`, `long-lived-token`)                                      |
| `authz`                  | missing ownership checks (IDOR), role checks only in the UI, privilege escalation, mass assignment (`idor`, `missing-authz`, `mass-assignment`, `privilege-escalation`, `ui-only-authz`)                                                                                                                 |
| `secrets`                | hardcoded credentials, keys, or tokens in code, config, tests, or history the scope covers; secrets in logs or error messages (`hardcoded-secret`, `secret-in-logs`). Redact values.                                                                                                                     |
| `crypto`                 | weak algorithms (MD5/SHA-1 for security, DES, ECB), static IVs, `Math.random` for tokens, disabled TLS verification (`weak-crypto`, `insecure-random`, `tls-verify-disabled`, `static-iv`, `ecb-mode`)                                                                                                   |
| `input-and-files`        | path traversal, unsafe archive extraction, unrestricted uploads, unsafe deserialization (pickle, YAML load, Java serialization), XXE (`path-traversal`, `unsafe-deserialization`, `xxe`, `unsafe-archive-extraction`, `unrestricted-upload`)                                                             |
| `web`                    | XSS (unescaped output, `dangerouslySetInnerHTML`, `v-html`), CSRF on state-changing routes, open redirects, permissive CORS with credentials, missing security headers (`xss`, `csrf`, `open-redirect`, `cors-wildcard-credentials`, `missing-security-headers`)                                         |
| `ssrf-and-network`       | server-side requests to user-controlled URLs, missing allowlists, cloud metadata exposure, binding admin services to `0.0.0.0` (`ssrf`, `exposed-admin-port`, `metadata-exposure`)                                                                                                                       |
| `dependencies`           | audit pre-pass hits; unmaintained security-critical packages; dependency confusion risk (unscoped internal names) (`vulnerable-dependency`, `dependency-confusion`, `unmaintained-security-package`)                                                                                                     |
| `supply-chain-ci`        | `pull_request_target` checking out PR code, unpinned third-party actions, `permissions: write-all`, secrets exposed to forks, script injection via `${{ github.event.* }}` (`pr-target-checkout`, `unpinned-action`, `workflow-injection`, `excessive-workflow-permissions`, `secrets-exposed-to-forks`) |
| `config-and-infra`       | debug mode in production, default credentials, public buckets, permissive security groups, containers running as root, Kubernetes privileged pods (`debug-enabled`, `public-bucket`, `container-root`, `default-credentials`, `permissive-security-group`, `privileged-pod`)                             |
| `dos-and-limits`         | ReDoS-prone regexes on input, no body or upload size limits, no rate limiting on auth endpoints, unbounded pagination (`redos`, `missing-rate-limit`, `unbounded-request`, `unbounded-pagination`)                                                                                                       |
| `privacy-and-logging`    | PII or tokens in logs, missing audit logs on security events, verbose errors leaking internals (`pii-in-logs`, `verbose-errors`, `missing-audit-log`)                                                                                                                                                    |
| `practices`              | advisory items: no `SECURITY.md`, no dependency update automation, no secret scanning or code scanning in CI, no lockfile. Always `low`, `extra.private: false` (`missing-security-policy`, `no-dependency-automation`, `no-lockfile`, `no-secret-scanning`, `no-code-scanning`)                         |

## Severity guide

| Severity   | Meaning                                                                                            |
| ---------- | -------------------------------------------------------------------------------------------------- |
| `critical` | remote, unauthenticated compromise: code execution, auth bypass, full data access, live secret     |
| `high`     | exploitable by an authenticated user or with moderate preconditions; sensitive data exposure       |
| `medium`   | needs unusual configuration or user interaction; limited impact; defense-in-depth gaps with a path |
| `low`      | hardening and best-practice advice with no direct exploit path                                     |

Lower the severity one step when the code is only reachable in development or tests;
reject it when it is test-only and never shipped.

## Rejection checklist

Verifiers reject a candidate when any of these hold:

- The input is not attacker-controlled (constant, validated, or from a trusted
  operator) all the way to the sink.
- A framework protection applies (parameterized ORM, auto-escaping templates, CSRF
  middleware) and is not bypassed.
- The "secret" is a placeholder, a public key, a test fixture with no real access, or
  is loaded from the environment. Placeholder signals: words like `example`, `dummy`,
  `changeme`, `xxx`, or `test` in the value; a length or prefix that does not match
  the credential type's real format; a documented sample key. Never try a credential
  against a service to check it. A value that looks real is treated as live
  (`critical`).
- The vulnerable dependency function is not reachable and the advisory needs it.
- The finding is a plain bug or feature (route to hound or scout).
