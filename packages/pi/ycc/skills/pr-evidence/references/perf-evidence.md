# Performance Evidence

## Contents

- Goal
- Choose what to measure
- Conditions
- Run the benchmarks
- Framework benchmarks
- Report and graph
- Manifest

## Goal

Show, with real runs of base and branch on the same machine, what got faster or
slower, by how much, and how sure we are. One graph, one table, honest verdicts.

## Choose what to measure

Measure the thing the PR claims to improve, plus one or two neighbours it could
hurt (the same code path with other inputs, memory, startup, bundle size). Use
the project's existing benchmarks first. When none cover the change, write a
small, repeatable benchmark in the evidence directory (not in the branch), run
it against both checkouts, and say so in the PR.

Typical measures: wall time of a command, request latency or throughput,
function time from the language's bench harness, peak memory, binary or bundle
size, build time.

## Conditions

- Same machine, same session, nothing heavy running. Note CPU, OS and runtime
  versions in the report.
- Release or production builds on both sides, built the same way. Build first;
  never time the build unless build time is the subject.
- Warm up before measuring (`--warmup 3` or the harness's warmup) and take at
  least 10 samples per side; 30 or more when the effect is under 5%.
- Interleave or alternate base and head runs so drift (thermal throttling,
  background load) hits both. hyperfine runs commands in sequence; repeat the
  whole comparison twice and check the verdicts agree.
- Same inputs and data sets on both sides. Reset state between runs with
  `--prepare` (caches, temp files, databases).
- Wall-clock CI runners are noisy. Prefer a local or dedicated machine; when only
  CI is available, raise the sample count and say so.

## Run the benchmarks

Command-level, with hyperfine (`-n` names must be `base:<bench>` / `head:<bench>`):

```bash
hyperfine -N --warmup 3 --runs 20 --export-json "$EVIDENCE/perf/hyperfine.json" \
  -n base:parse-large "$BASE_SRC/target/release/tool parse fixtures/large.json" \
  -n head:parse-large "./target/release/tool parse fixtures/large.json"
```

`-N` skips the intermediate shell for commands without pipes. hyperfine 2.x also
records peak memory, which the report shows as its own row. Use
`--prepare 'cmd'` to reset state before each run.

HTTP services: start base, load it with a fixed request mix (`oha`, `k6`, `wrk`,
`autocannon`) for a fixed duration after a warm-up period, save per-run
latency percentiles and throughput, stop it, repeat for head. Run at least 5
rounds per side and use the per-round numbers as samples.

## Framework benchmarks

Run the harness in each checkout and convert per-sample numbers into the samples
JSON that `bench_report.py --samples` reads:

```json
{
  "benchmarks": [
    { "name": "parse/large", "unit": "s", "lower_is_better": true, "base": [0.0121, 0.0119], "head": [0.0098, 0.0101] }
  ]
}
```

- **Rust (criterion):** `cargo bench -- --save-baseline base` in the base worktree,
  then `cargo bench -- --baseline base` on the branch. Read per-sample times from
  `target/criterion/<bench>/{base,new}/sample.json` (`times[i] / iters[i]`, in ns;
  divide by 1e9 for seconds).
- **Go:** `go test -run='^$' -bench=. -count=10 -benchmem ./... > base.txt` on each
  side; `benchstat base.txt head.txt` for the text table; parse `ns/op` lines into
  samples for the graph.
- **Python:** `pytest --benchmark-only --benchmark-json=base.json` per side; use
  each benchmark's `stats.data` list.
- **JavaScript:** `vitest bench --outputJson` or tinybench; use the per-sample
  arrays when exposed, else run the bench 10+ times and use each run's mean.
- **Bundle or binary size:** one sample per side is exact, so report the bytes
  directly in the table and skip the CI columns.

## Report and graph

```bash
python3 bench_report.py --hyperfine "$EVIDENCE/perf/hyperfine.json" \
  [--samples "$EVIDENCE/perf/samples.json"] \
  --md "$EVIDENCE/perf/table.md" --json "$EVIDENCE/perf/report.json" \
  --svg "$EVIDENCE/perf/chart.svg" --title "<what was measured>"
node capture-ui.mjs render --input "$EVIDENCE/perf/chart.svg" --out "$EVIDENCE/perf/chart.png" --width 1100
```

The table shows median ± standard deviation per side, the change (positive is
better), a 95% bootstrap confidence interval, run counts and a verdict:
improved, regressed, no change, or noisy (coefficient of variation over 10%).
A change counts only when its interval excludes zero and it beats the noise
floor (`--noise-floor`, default 2%). Report regressions as prominently as
improvements; a hidden regression costs more than a missing graph.

When `node` with Playwright is unavailable, attach `chart.svg` (GitHub renders
SVG attachments). When a result is noisy, rerun with more samples before
reporting; if it stays noisy, say so.

## Manifest

Write `$EVIDENCE/perf/manifest.json` (contract in the skill) and
`$EVIDENCE/perf/evidence-section.md` with the chart reference (absolute local
path), the table, the exact commands, sample counts and the machine line. Return
only the manifest path and a two-sentence summary naming the biggest improvement
and any regression.
