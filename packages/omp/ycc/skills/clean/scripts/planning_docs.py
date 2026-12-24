#!/usr/bin/env python3
"""Find completed or stale planning docs, and prune the ones already imported.

Deterministic core of the clean skill's `--planning-docs` mode. It never contacts Linear: the
skill does the import and records it in an imports file, and `prune` refuses any
doc that file does not cover.

Subcommands:
  scan   Read-only. Classify every tracked doc under the planning roots and print
         a dry-run report (markdown) or the same data as JSON.
  prune  Remove imported docs in one `docs(internal): ...` commit. Without
         --confirm it only prints what it would remove.

Exit 0 on success, 1 on invalid input or a failed safety check. Results go to
stdout, errors to stderr.
"""

from __future__ import annotations

import argparse
import fnmatch
import io
import json
import os
import posixpath
import re
import subprocess
import sys
import time
from collections.abc import Iterable
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Any
from urllib.parse import unquote

SCHEMA = 1
DEFAULT_ROOTS = ("docs/plans", "docs/prps", "docs/research", "docs/internal")
DAY = 86400
MARKER_LINES = 40
MAX_SOURCE_BYTES = 20_000_000
ARCHIVE_DIRS = frozenset({"completed", "archive", "archived", "done"})
# Directories that sort docs by type, above the feature name, and the document kind of each.
BUCKET_KINDS = {
    "internal": "note",
    "planning": "plan",
    "plans": "plan",
    "prds": "prd",
    "prps": "prp",
    "reports": "report",
    "research": "research",
    "reviews": "review",
    "specs": "spec",
}
# Records and entry points: they stay useful after the work ships.
LIVING_DIRS = frozenset({"adr", "adrs", "decisions"})
LIVING_NAMES = frozenset({"readme.md", "index.md"})
DONE_WORDS = frozenset({"complete", "completed", "done", "shipped", "implemented", "merged", "closed"})
DEAD_WORDS = frozenset({"superseded", "obsolete", "deprecated", "abandoned", "cancelled", "canceled", "rejected"})
LIVE_WORDS = frozenset({"accepted", "living", "current", "maintained", "evergreen"})
NOT_ISSUE_PREFIXES = frozenset(
    {"UTF", "ISO", "SHA", "RFC", "HTTP", "PHASE", "STEP", "TASK", "PART", "V", "GPT", "ES", "CSS", "WCAG"}
)

STATUS_RE = re.compile(r"^[\s>*-]*(?:\*\*|__)?(?:status|state)(?:\*\*|__)?\s*:\s*(?:\*\*|__)?\s*(.*)$", re.I)
STATUS_HEADING_RE = re.compile(r"^#{1,6}\s+(?:status|state)\s*#*\s*$", re.I)
# Any marker but x is open work: "[ ]", "[~]", "[-]". Lists may be numbered or quoted.
CHECKBOX_RE = re.compile(r"^[\s>]*(?:[-*+]|\d+[.)])\s+\[([^\]])\](?=\s|$)")
# Subjects that do not ship a feature, even when they name its issue.
NOT_SHIPPING_RE = re.compile(r"(docs|test|tests|chore|ci|style|build)[(:!]", re.I)
PARTIAL_RE = re.compile(r"\b(phase|part|step|stage|slice|batch|wip|partial)\b", re.I)
# "Implemented: parser. Pending: writer" and "Done except docs" are not done.
UNFINISHED_RE = re.compile(
    r"^\w+:|^(?!100\s*%)\d+\s*(?:%|/|of\b)"
    r"|\b(pending|remain\w*|partial\w*|partly|mostly|todo|except|not|open|wip|blocked|awaiting|in progress)\b",
    re.I,
)
DOC_SUFFIXES = (".md", ".mdx")
LINK_RE = re.compile(r"\]\(<?([^)>#\s]+)")
ISSUE_KEY_RE = re.compile(r"(?<![A-Za-z0-9])([A-Za-z][A-Za-z0-9]{0,9})-(\d+)(?![A-Za-z0-9])")
DATE_DIR_RE = re.compile(r"\d{4}(-\d{2}){0,2}")
DATE_PREFIX_RE = re.compile(r"^\d{4}-\d{2}-\d{2}-")
PATH_TOKEN_RE = re.compile(r"[\w.%~@+/-]+")
# Names every planning workflow writes: "report.md" in a script is not a link to
# one particular report.md. Any other unique name in code or a README is a reference.
GENERIC_NAMES = frozenset({"plan", "report", "shared", "spec", "prd", "objective", "research", "design", "notes"})
DISTINCT_NAME_RE = re.compile(r"\d|-[^-]+-")


class InputError(ValueError):
    """Raised for invalid arguments, files, or repository state."""


@dataclass
class Doc:
    """One tracked file under a planning root and the verdict on it."""

    path: str
    sha: str
    size: int
    slug: str
    kind: str
    first: int = 0
    last: int = 0
    verdict: str = "keep"
    reasons: list[str] = field(default_factory=list)

    @property
    def candidate(self) -> bool:
        """Whether the doc may be imported and pruned."""
        return self.verdict in {"completed", "stale"}


def git(repo: Path, *args: str) -> str:
    """Run git in `repo` and return stdout; raise InputError on failure."""
    proc = subprocess.run(
        ["git", "-C", str(repo), "-c", "log.showSignature=false", *args], capture_output=True, check=False
    )
    if proc.returncode != 0:
        raise InputError(f"git {args[0]} failed: {proc.stderr.decode('utf-8', 'replace').strip()}")
    return proc.stdout.decode("utf-8", "surrogateescape")


def repo_slug(repo: Path) -> str:
    """Return `owner/repo` from origin, else the main checkout's directory name."""
    try:
        url = git(repo, "remote", "get-url", "origin").strip()
    except InputError:
        common = git(repo, "rev-parse", "--path-format=absolute", "--git-common-dir").strip()
        parent = Path(common)
        return parent.parent.name if parent.name == ".git" else parent.name
    parts = re.split(r"[/:]", url.removesuffix("/").removesuffix(".git"))
    return "/".join(parts[-2:])


def _slugify(text: str) -> str:
    return re.sub(r"[^a-z0-9._]+", "-", text.lower()).strip("-._") or "untitled"


def _stem(name: str) -> str:
    return re.sub(r"\.(md|mdx)$", "", name, flags=re.I)


def _feature_stem(name: str) -> str:
    stem = re.sub(r"\.(plan|prd|spec|doc)$", "", _stem(name))
    return DATE_PREFIX_RE.sub("", stem)


def split_feature(path: str, root: str) -> tuple[list[str], str, list[str]]:
    """Split a path into (leading sorting directories, bucket, feature-relative parts).

    `docs/prps/plans/completed/x/plan.md` gives (`docs/prps/plans/completed`, `plans`, `x/plan.md`).
    """
    head, rest = root.split("/"), path[len(root) + 1 :].split("/")
    bucket = head[-1].lower()
    while len(rest) > 1:
        name = rest[0].lower()
        if name in BUCKET_KINDS:
            bucket = name
        elif name not in ARCHIVE_DIRS and not DATE_DIR_RE.fullmatch(name):
            break
        head.append(rest.pop(0))
    return head, bucket, rest


def name_doc(path: str, root: str) -> tuple[str, str]:
    """Map a doc path to its (feature slug, document kind) for `<slug> · <kind>`."""
    head, bucket, rest = split_feature(path, root)
    if len(rest) == 1:
        kind = BUCKET_KINDS.get(bucket, "doc")
        return _slugify(_feature_stem(rest[0])), "prp-plan" if kind == "plan" and "prps" in head else kind
    kind = "-".join([*rest[1:-1], _stem(rest[-1])])
    if bucket == "research" and not kind.startswith(("research", "feature-spec")):
        kind = f"research-{kind}"
    return _slugify(DATE_PREFIX_RE.sub("", rest[0])), _slugify(kind)


def _paths(repo: Path, *args: str) -> list[str]:
    return [p for p in git(repo, *args).split("\0") if p]


def _read_source(file: Path) -> str:
    """Return a file's text, a symlink's target, or '' for binary and missing files."""
    if file.is_symlink():
        return str(file.readlink())
    if not file.is_file() or file.stat().st_size > MAX_SOURCE_BYTES:
        return ""
    raw = file.read_bytes()
    return "" if b"\0" in raw[:8192] else raw.decode("utf-8", "replace")


def _root_of(path: str, roots: list[str]) -> str:
    """Return the most specific planning root holding `path`, or ''."""
    return max((r for r in roots if path.startswith(f"{r}/")), key=len, default="")


def _load_docs(repo: Path, roots: list[str]) -> list[Doc]:
    docs: list[Doc] = []
    entries = _paths(repo, "ls-tree", "-r", "-l", "-z", "HEAD", "--", *roots)
    paths = [entry.split("\t", 1)[1] for entry in entries]
    # Natural names first, so a suffix never takes the name of a real "plan-2.md".
    natural = {name_doc(p, root) for p in paths if (root := _root_of(p, roots))}
    used: set[tuple[str, str]] = set()
    for entry in entries:
        meta, path = entry.split("\t", 1)
        mode, _type, sha, size = meta.split()
        if not (root := _root_of(path, roots)):
            continue  # --root named a file
        slug, kind = name_doc(path, root)
        base, count = kind, 1
        while (slug, kind) in used or (count > 1 and (slug, kind) in natural):
            count += 1
            kind = f"{base}-{count}"
        used.add((slug, kind))
        doc = Doc(path, sha, int(size) if size.isdigit() else 0, slug, kind)
        if mode not in {"100644", "100755"}:
            doc.reasons.append("not a regular file")
        docs.append(doc)
    return docs


def _load_ages(repo: Path, roots: list[str], docs: dict[str, Doc]) -> None:
    stamp = 0
    log = git(repo, "-c", "core.quotePath=off", "log", "--format=%x01%ct", "--name-only", "--no-renames", "--", *roots)
    for line in log.split("\n"):
        if line.startswith("\x01"):
            stamp = int(line[1:])
        elif doc := docs.get(line):
            doc.last = max(doc.last, stamp)
            doc.first = min(doc.first or stamp, stamp)


def issue_keys(text: str) -> set[str]:
    """Return tracker keys (upper-cased) named in a path or subject, such as YAN-1158."""
    return {f"{p.upper()}-{n}" for p, n in ISSUE_KEY_RE.findall(text) if p.upper() not in NOT_ISSUE_PREFIXES}


def _shipped(repo: Path, roots: list[str], docs: list[Doc]) -> dict[str, tuple[int, str]]:
    """Map issue keys to (time, short sha) of the newest commit that shipped code."""
    wanted = {key for doc in docs for key in issue_keys(doc.path)}
    found: dict[str, tuple[int, str]] = {}
    closed: set[str] = set()
    if not wanted:
        return found
    for line in filter(None, git(repo, "log", "--no-merges", "--format=%h%x09%ct%x09%s").split("\n")):
        sha, stamp, subject = line.split("\t", 2)
        keys = issue_keys(subject) & (wanted - closed)
        if not keys or NOT_SHIPPING_RE.match(subject) or PARTIAL_RE.search(subject):
            continue
        if subject.lower().startswith("revert"):
            closed |= keys  # The newest word on this issue is a revert, so nothing shipped.
            continue
        changed = git(repo, "diff-tree", "--root", "--no-commit-id", "--name-only", "-r", "-z", sha).split("\0")
        if any(p and not p.startswith(tuple(f"{r}/" for r in roots)) for p in changed):
            closed |= keys
            found.update(dict.fromkeys(keys, (int(stamp), sha)))
    return found


def _first_word(text: str) -> str:
    found = re.search(r"[a-z]+", text.lower())
    return found[0] if found else ""


def _clean_status(text: str) -> str:
    """Strip decoration such as "**" or an emoji, and flag a partly done status."""
    status = re.sub(r"^\W+", "", text).rstrip(" *_`\"'.")
    if _first_word(status) in DONE_WORDS and UNFINISHED_RE.search(status):
        return f"mixed: {status}"
    return status


def read_markers(text: str) -> tuple[str, int, int]:
    """Return (status text, ticked boxes, open boxes), ignoring fenced code."""
    status, ticked, unticked, fence, heading = "", 0, 0, "", False
    for number, line in enumerate(text.splitlines()):
        mark = re.match(r"\s*(`{3,}(?=[^`]*$)|~{3,})(.*)$", line)
        if mark and not fence:
            fence = mark[1]
            continue
        if fence:
            if mark and mark[1].startswith(fence) and not mark[2].strip():
                fence = ""
            continue
        if not status and number < MARKER_LINES:
            if hit := STATUS_RE.match(line):
                status = _clean_status(hit[1])
            elif heading and line.strip():
                status, heading = _clean_status(line), False
                # A subheading or free text covers only part of the doc.
                if _first_word(status) in DONE_WORDS and (" " in status or line.lstrip().startswith("#")):
                    whole = re.fullmatch(r"100\s*%\s+\w+", status)
                    status = status if whole else f"mixed: {status}"
            elif STATUS_HEADING_RE.match(line):
                heading = True
        if box := CHECKBOX_RE.match(line):
            if box[1] in "xX":
                ticked += 1
            else:
                unticked += 1
    return status, ticked, unticked


def classify(doc: Doc, text: str, shipped: dict[str, tuple[int, str]], options: dict[str, Any], now: int) -> None:
    """Set the verdict and reasons from the path, status markers, and git history."""
    stale_days, grace = options["stale_days"], options["grace_days"]
    parts = [p.lower() for p in doc.path.split("/")]
    status, ticked, unticked = read_markers(text)
    word = _first_word(status)
    age = (now - doc.last) // DAY
    if parts[-1] in LIVING_NAMES or LIVING_DIRS & set(parts[:-1]):
        doc.reasons.append("index or decision record")
        return
    if word in LIVE_WORDS:
        doc.reasons.append(f"status: {status[:60]}")
        return

    done: list[str] = []
    if ARCHIVE_DIRS & set(parts[:-1]):
        done.append("in an archive directory")
    if word in DONE_WORDS:
        done.append(f"status: {status[:60]}")
    # Any other explicit status ("draft", "in progress") outranks inferred evidence.
    inferred = not word or word in DONE_WORDS
    if inferred and ticked and not unticked:
        done.append(f"all {ticked} checkboxes ticked")
    # An older commit for the same key predates the doc, so it is not proof.
    keys = sorted(k for k in issue_keys(doc.path) if inferred and k in shipped and shipped[k][0] >= doc.first)
    code = [f"{key} shipped in {shipped[key][1]}" for key in keys]
    if not unticked:
        done += code

    if done and age >= grace:
        doc.verdict, doc.reasons = "completed", done
    elif done:
        doc.reasons = [*done, f"changed {age}d ago, inside the {grace}d grace period"]
    elif word in DEAD_WORDS:
        doc.verdict, doc.reasons = "stale", [f"status: {status[:60]}"]
    elif code and age >= grace:
        # One commit can be one phase of many: open boxes make it a human's call.
        doc.verdict, doc.reasons = "review", [*code, f"{unticked} checkboxes still open"]
    elif age < stale_days:
        doc.reasons.append(f"changed {age}d ago")
    elif split_feature(doc.path, _root_of(doc.path, options["roots"]))[1] == "internal":
        # Reference notes live here too, and age alone does not make those stale.
        doc.verdict, doc.reasons = "review", [f"unchanged for {age}d, no status marker"]
    else:
        doc.verdict, doc.reasons = "stale", [f"unchanged for {age}d"]


def _feature_dirs(path: str, roots: list[str]) -> list[str]:
    """Return the feature directory of a doc path and every directory below it."""
    head, _, rest = split_feature(path, _root_of(path, roots))
    return ["/".join([*head, *rest[:n]]) for n in range(1, len(rest))]


class RefIndex:
    """Resolves path mentions in the repository to the planning docs they name."""

    def __init__(self, repo: Path, docs: list[Doc], roots: list[str], ignore: Iterable[Path] = ()) -> None:
        self.roots = roots
        self.paths = {d.path for d in docs}
        self.dirs: dict[str, set[str]] = {}
        for path in self.paths:
            for directory in _feature_dirs(path, roots):
                self.dirs.setdefault(directory, set()).add(path)
        tracked = _paths(repo, "ls-files", "-z")
        names: dict[str, list[str]] = {}
        for path in tracked:
            names.setdefault(posixpath.basename(path), []).append(path)
        self.names = {n: p[0] for n, p in names.items() if len(p) == 1 and p[0] in self.paths}
        self.nested = [p for p in self.paths if not p.startswith("docs/")]
        self.odd = [p for p in self.paths if not PATH_TOKEN_RE.fullmatch(p)]
        self.refs: dict[str, set[str]] = {}
        # An edited file counts twice, as committed and as edited: the prune commit
        # must not break either version. New untracked files count too.
        for source in _paths(repo, "diff", "--name-only", "--no-renames", "--diff-filter=a", "-z", "HEAD"):
            if git(repo, "ls-tree", "HEAD", "--", f":(literal){source}").startswith("100"):
                self._add(source, git(repo, "show", f"HEAD:{source}"))
        # This tool's own report and imports files name every doc.
        skip = {os.path.realpath(path) for path in ignore}
        for source in [*tracked, *_paths(repo, "ls-files", "--others", "--exclude-standard", "-z")]:
            if skip and os.path.realpath(repo / source) in skip:
                continue
            self._add(source, _read_source(repo / source))

    def _add(self, source: str, text: str) -> None:
        plain = unquote(text)
        hits = {p for p in self.odd if p in plain or posixpath.basename(p) in plain}
        for token in set(PATH_TOKEN_RE.findall(text)):
            if "/" in token or token.rstrip("._").endswith(DOC_SUFFIXES):
                hits |= self.resolve(source, token)
        for link in set(LINK_RE.findall(text)):
            hits |= self.resolve(source, link)
        for target in hits - {source}:
            self.refs.setdefault(target, set()).add(source)

    def resolve(self, source: str, token: str) -> set[str]:
        """Return the docs one path-like token in `source` refers to."""
        token = unquote(token).rstrip("./")
        # Prose wraps paths in "_" or "@", but both are legal in file names: try each form.
        forms = {token, token.rstrip("_"), token.lstrip("_@"), token.lstrip("_@").rstrip("_./")}
        return set().union(*(self._resolve(source, form) for form in forms if form))

    def _resolve(self, source: str, token: str) -> set[str]:
        hits: set[str] = set()
        # Prose names files generically, so it needs a more distinctive name than code does.
        prose = source.lower().endswith(DOC_SUFFIXES) and posixpath.basename(source).lower() != "readme.md"
        stem = _stem(token)
        named = DISTINCT_NAME_RE.search(stem) if prose else stem.lower() not in GENERIC_NAMES
        if token in self.names and named:
            hits.add(self.names[token])
        # A package's own files write "docs/plans/a.md" for packages/x/docs/plans/a.md.
        if token.startswith("docs/"):
            hits |= {p for p in self.nested if p.endswith(f"/{token}") or f"/{token}/" in p}
        here = posixpath.dirname(source)
        guesses = {posixpath.normpath(posixpath.join(here, token)), posixpath.normpath(f"docs/{token}")}
        for root in self.roots:
            at = token.find(f"{root}/")
            if at >= 0:
                guesses.add(posixpath.normpath(token[at:]))
        for guess in guesses:
            if guess in self.paths:
                hits.add(guess)
            hits |= self.dirs.get(guess, set())
        return hits

    def held(self, removing: Iterable[str]) -> dict[str, str]:
        """Return docs in `removing` that a surviving file references, with one source.

        A held doc survives, so what it links to is held too: repeat until stable.
        """
        gone, held = set(removing), {}
        changed = True
        while changed:
            changed = False
            for path in sorted(gone):
                if sources := sorted(self.refs.get(path, set()) - gone):
                    held[path] = sources[0]
                    gone.discard(path)
                    changed = True
        return held


def _matches(path: str, patterns: list[str]) -> bool:
    return any(fnmatch.fnmatchcase(path, p) or path.startswith(f"{p.rstrip('/')}/") for p in patterns)


def scan(
    repo: Path, options: dict[str, Any], now: int, ignore: Iterable[Path] = ()
) -> tuple[dict[str, Any], list[Doc], RefIndex]:
    """Classify all planning docs at HEAD. Read-only."""
    roots: list[str] = options["roots"]
    if git(repo, "rev-parse", "--is-shallow-repository").strip() == "true":
        raise InputError("shallow clone: doc ages are unknown. Run `git fetch --unshallow` first.")
    # Lowercase and S tags: assume-unchanged and sparse files, which Git hides from us.
    if any(entry[0] == "S" or entry[0].islower() for entry in _paths(repo, "ls-files", "-v", "-z")):
        raise InputError("sparse checkout or assume-unchanged files: references there cannot be checked")
    docs = _load_docs(repo, roots)
    by_path = {d.path: d for d in docs}
    _load_ages(repo, roots, by_path)
    shipped = _shipped(repo, roots, docs)
    dirty = set(_paths(repo, "diff", "--name-only", "--no-renames", "-z", "HEAD", "--", *roots))
    for doc in docs:
        if doc.reasons:
            continue
        if doc.path in dirty:
            doc.reasons.append("uncommitted changes")
        elif _matches(doc.path, options["keep"]):
            doc.reasons.append("kept by --keep")
        elif not doc.last:
            doc.verdict = "review"
            doc.reasons.append("no git history found")
        elif not doc.path.lower().endswith(DOC_SUFFIXES):
            doc.verdict = "review"
            doc.reasons.append("not Markdown, so it cannot be a Linear Document")
        else:
            text = (repo / doc.path).read_text(encoding="utf-8", errors="replace")
            classify(doc, text, shipped, options, now)
            if doc.verdict == "review" and _matches(doc.path, options["include"]):
                doc.verdict = "stale"
                doc.reasons.append("chosen with --include")
    index = RefIndex(repo, docs, roots, ignore)
    for path, source in index.held(d.path for d in docs if d.candidate).items():
        by_path[path].verdict = "keep"
        by_path[path].reasons.append(f"still referenced from {source}")
    report = {
        "schema": SCHEMA,
        "repo": repo_slug(repo),
        "head": git(repo, "rev-parse", "HEAD").strip(),
        "options": options,
        "docs": [asdict(d) for d in docs],
        "projects": _projects(docs),
    }
    return report, docs, index


def _projects(docs: list[Doc]) -> list[dict[str, Any]]:
    """Group candidates by feature. Archive only when every doc of the feature is completed."""
    groups: dict[str, list[Doc]] = {}
    for doc in docs:
        groups.setdefault(doc.slug, []).append(doc)
    out = []
    for slug, members in sorted(groups.items()):
        picked = [d for d in members if d.candidate]
        if picked:
            archive = len(picked) == len(members) and all(d.verdict == "completed" for d in picked)
            out.append({"name": slug, "archive": archive, "documents": [d.path for d in picked]})
    return out


def _size(docs: Iterable[Doc]) -> str:
    return f"{sum(d.size for d in docs) / 1024:.1f} KB"


def _cell(text: str) -> str:
    return text.replace("|", "\\|")


def render(report: dict[str, Any], docs: list[Doc]) -> str:
    """Render the dry-run report as Markdown."""
    options = report["options"]
    titles = {
        "completed": "Completed: import, then remove",
        "stale": "Stale: import, then remove",
        "review": "Needs your call: not touched unless chosen with --include",
        "keep": "Kept",
    }
    lines = [
        f"# Planning docs dry run: {report['repo']} @ {report['head'][:8]}",
        "",
        f"Nothing was changed. Stale after {options['stale_days']} days, grace period {options['grace_days']} days.",
        "",
        "| Verdict | Docs | Size |",
        "| --- | --- | --- |",
    ]
    groups = {v: [d for d in docs if d.verdict == v] for v in titles}
    lines += [f"| {v} | {len(g)} | {_size(g)} |" for v, g in groups.items()]
    lines.append(f"| **total** | {len(docs)} | {_size(docs)} |")
    for verdict, group in groups.items():
        if group:
            lines += ["", f"## {titles[verdict]}", "", "| Doc | Last change | Why |", "| --- | --- | --- |"]
            for d in group:
                last = time.strftime("%Y-%m-%d", time.gmtime(d.last)) if d.last else "unknown"
                lines.append(f"| `{_cell(d.path)}` | {last} | {_cell('; '.join(d.reasons))} |")
    if report["projects"]:
        by_path = {d.path: d for d in docs}
        lines += ["", "## Linear import plan", "", "| Project | Archive | Documents |", "| --- | --- | --- |"]
        for project in report["projects"]:
            names = ", ".join(f"{project['name']} · {by_path[p].kind}" for p in project["documents"])
            lines.append(f"| {project['name']} | {'yes' if project['archive'] else 'no'} | {names} |")
    return "\n".join(lines) + "\n"


def _read_json(path: Path) -> dict[str, Any]:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise InputError(f"cannot read {path}: {exc}") from exc
    if not isinstance(data, dict):
        raise InputError(f"{path}: expected a JSON object")
    return data


def _check_branch(repo: Path) -> None:
    try:
        branch = git(repo, "symbolic-ref", "--short", "HEAD").strip()
    except InputError as exc:
        raise InputError("detached HEAD: switch to a topic branch first") from exc
    protected = {"main", "master", "develop", "trunk"}
    try:
        protected.add(git(repo, "symbolic-ref", "--short", "refs/remotes/origin/HEAD").strip().removeprefix("origin/"))
    except InputError:
        pass  # No origin/HEAD; the common names above still apply.
    if branch in protected:
        raise InputError(f"refusing to commit on {branch}: switch to a topic branch first")
    for state in ("MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD"):
        if Path(git(repo, "rev-parse", "--path-format=absolute", "--git-path", state).strip()).exists():
            raise InputError(f"{state} exists: finish or abort that operation first")
    if git(repo, "diff", "--cached", "--name-only"):
        raise InputError("the index has staged changes: commit or unstage them first")


def plan_prune(repo: Path, report_file: Path, imports_file: Path, now: int) -> tuple[dict[str, str], list[str]]:
    """Return ({path to remove: blob}, notes on imported docs that stay). Read-only."""
    report, imports = _read_json(report_file), _read_json(imports_file)
    if report.get("schema") != SCHEMA or not isinstance(report.get("options"), dict):
        raise InputError("the report was not written by this version of `scan --save`")
    if report["repo"] != repo_slug(repo):
        raise InputError(f"the report is for {report['repo']}, not {repo_slug(repo)}")
    # Rescan rather than trust the report: files may have changed since.
    _, docs, index = scan(repo, report["options"], now, (report_file, imports_file))
    by_path = {d.path: d for d in docs}
    remove, notes = [], []
    for path, record in sorted(imports.items()):
        doc = by_path.get(path)
        if not isinstance(record, dict) or not record.get("document"):
            raise InputError(f"imports: {path} has no Linear document id")
        if doc is None:
            notes.append(f"{path}: not a planning doc at HEAD")
        elif record.get("sha") != doc.sha:
            notes.append(f"{path}: changed since it was imported")
        elif not doc.candidate:
            notes.append(f"{path}: {'; '.join(doc.reasons)}")
        else:
            remove.append(path)
    # Docs that were not imported survive, so their links count now.
    held = index.held(remove)
    notes += [f"{path}: still referenced from {source}" for path, source in held.items()]
    return {p: by_path[p].sha for p in remove if p not in held}, notes


def _undo_if_raced(repo: Path, head: str, remove: Iterable[str]) -> str:
    """Return the prune commit, or undo it when its parent is not the checked `head`.

    `git commit` runs the user's hooks but cannot be told which parent to expect, so
    the parent is checked afterwards. A raced commit may delete a newer version.
    """
    # Found by what it deletes: a hook may edit the message, and no second commit can
    # delete the same docs.
    commits = git(repo, "rev-list", f"{head}..HEAD").split()
    deleted = ("diff-tree", "--no-commit-id", "--name-only", "--diff-filter=D", "-r", "-z")
    ours = next((sha for sha in commits if set(_paths(repo, *deleted, sha)) == set(remove)), "")
    parent = git(repo, "rev-parse", f"{ours}^").strip() if ours else ""
    if parent == head:
        return ours
    if not ours or commits[0] != ours:
        raise InputError(
            f"other commits landed during the prune: review {ours or 'the branch'} and revert it if needed"
        )
    git(repo, "update-ref", "HEAD", parent, ours)  # Fails if HEAD has moved yet again.
    raise InputError("another commit landed during the prune: nothing was removed, run it again")


def prune(repo: Path, args: argparse.Namespace) -> None:
    """Print the removal plan and, with a matching --confirm, commit it."""
    slug = repo_slug(repo)
    if args.confirm is not None and args.confirm != slug:
        raise InputError(f"--confirm {args.confirm} does not match this repository ({slug})")
    # Read before the scan, so any commit that lands during it is noticed below.
    head = git(repo, "rev-parse", "HEAD").strip()
    remove, notes = plan_prune(repo, args.report, args.imports, int(time.time()))
    for note in notes:
        print(f"kept    {note}")
    if args.confirm is None:
        for path in remove:
            print(f"would remove {path}")
        print(f"Dry run: {len(remove)} docs. Rerun with --confirm {slug} to remove them.")
        return
    if not remove:
        print("Nothing to remove.")
        return
    _check_branch(repo)
    specs = [f":(literal){p}" for p in remove]
    noun = "doc" if len(remove) == 1 else "docs"
    git(repo, "rm", "-q", "--", *specs)
    try:
        # HEAD may have moved since the rescan: only the imported versions may go.
        for entry in _paths(repo, "ls-tree", "-r", "-z", head, "--", *remove):
            meta, path = entry.split("\t", 1)
            if path in remove and meta.split()[2] != remove[path]:
                raise InputError(f"{path} changed during the prune: nothing was removed")
        message = f"docs(internal): remove {len(remove)} planning {noun} imported into Linear"
        git(repo, "commit", "-q", "-m", message, "--", *specs)
        commit = _undo_if_raced(repo, head, remove)
    except InputError:
        # After a race that could not be undone, HEAD no longer holds the docs.
        if left := _paths(repo, "ls-tree", "-r", "--name-only", "-z", "HEAD", "--", *remove):
            git(repo, "restore", "--staged", "--worktree", "--source=HEAD", "--", *(f":(literal){p}" for p in left))
        raise
    for path in remove:
        print(f"removed {path}")
    print(f"Committed {commit[:8]}: {len(remove)} {noun} removed.")


def _days(value: str) -> int:
    days = int(value)
    if days < 0:
        raise argparse.ArgumentTypeError("must be 0 or more")
    return days


def _root(value: str) -> str:
    root = posixpath.normpath(value)
    if root.startswith(("/", "..")) or root == ".":
        raise argparse.ArgumentTypeError("must be a directory inside the repository")
    return root


def main(argv: list[str] | None = None) -> int:
    """Run the command line."""
    parser = argparse.ArgumentParser(description="Find and prune completed or stale planning docs.")
    sub = parser.add_subparsers(dest="command", required=True)
    find = sub.add_parser("scan", help="print a dry-run report; changes nothing")
    find.add_argument("--root", action="append", type=_root, help="planning root (repeatable)")
    find.add_argument("--stale-days", type=_days, default=90)
    find.add_argument("--grace-days", type=_days, default=14, help="leave completed docs alone this long")
    find.add_argument("--keep", action="append", default=[], metavar="GLOB")
    find.add_argument(
        "--include", action="append", default=[], metavar="GLOB", help="treat matching review docs as stale"
    )
    find.add_argument("--save", type=Path, metavar="FILE", help="also write the same scan as JSON, for prune")
    find.add_argument("--format", choices=("markdown", "json"), default="markdown")
    cut = sub.add_parser("prune", help="remove imported docs; a dry run without --confirm")
    cut.add_argument("--report", type=Path, required=True, help="file written by scan --save")
    cut.add_argument("--imports", type=Path, required=True, help='{"<path>": {"document": "<id>", "sha": "<blob>"}}')
    cut.add_argument("--confirm", metavar="OWNER/REPO", help="the repository the user confirmed")
    for command in (find, cut):
        command.add_argument("--repo", type=Path, default=Path())
    args = parser.parse_args(argv)
    if isinstance(sys.stdout, io.TextIOWrapper):
        sys.stdout.reconfigure(errors="backslashreplace")  # file names need not be UTF-8
    try:
        repo = Path(git(args.repo, "rev-parse", "--show-toplevel").rstrip("\n"))
        if repo.resolve() != args.repo.resolve():
            raise InputError(f"{args.repo} is not a repository root: use {repo}, with --root for nested docs")
        if args.command == "prune":
            prune(repo, args)
            return 0
        options = {
            "roots": args.root or list(DEFAULT_ROOTS),
            "stale_days": args.stale_days,
            "grace_days": args.grace_days,
            "keep": args.keep,
            "include": args.include,
        }
        report, docs, _ = scan(repo, options, int(time.time()), [args.save] if args.save else [])
        if args.save:
            args.save.write_text(json.dumps(report, indent=2), encoding="utf-8")
        print(json.dumps(report, indent=2) if args.format == "json" else render(report, docs), end="")
    except (InputError, OSError) as exc:
        print(f"planning_docs: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
