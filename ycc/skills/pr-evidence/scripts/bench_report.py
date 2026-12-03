#!/usr/bin/env python3
"""Compare base vs head benchmark samples and render PR evidence.

Reads benchmark samples, computes per-benchmark statistics, a bootstrap 95%
confidence interval for the change, and a verdict (improved / regressed /
no change / noisy). Writes a Markdown table, a JSON summary and an SVG chart
that shows what improved and what regressed. Standard library only.

Inputs (repeatable, mixable):
  --hyperfine FILE   hyperfine --export-json output. Commands must be named
                     "base:<bench>" and "head:<bench>" (hyperfine -n).
  --samples FILE     JSON: {"benchmarks": [{"name": str, "unit": str,
                     "lower_is_better": bool, "base": [float], "head": [float]}]}

Outputs:
  --md FILE          Markdown table (default: stdout)
  --json FILE        machine-readable summary
  --svg FILE         chart (render to PNG with capture-ui.mjs render)
  --noise-floor PCT  smallest change treated as real (default 2.0)

Exit codes: 0 success, 1 usage or input error.
"""

from __future__ import annotations

import argparse
import json
import random
import statistics
import sys
from dataclasses import asdict, dataclass
from html import escape
from pathlib import Path
from typing import Any

BOOTSTRAP_ROUNDS = 2000
NOISY_CV = 0.10  # coefficient of variation above which a sample is flagged noisy


@dataclass
class Bench:
    name: str
    unit: str
    lower_is_better: bool
    base: list[float]
    head: list[float]


@dataclass
class Result:
    name: str
    unit: str
    lower_is_better: bool
    n_base: int
    n_head: int
    base_median: float
    head_median: float
    base_mean: float
    head_mean: float
    base_stdev: float
    head_stdev: float
    base_cv: float
    head_cv: float
    change_pct: float  # signed so that positive always means "better"
    ci_low_pct: float
    ci_high_pct: float
    verdict: str


def fail(msg: str) -> None:
    print(f"bench-report.py: error: {msg}", file=sys.stderr)
    raise SystemExit(1)


def hyperfine_series(result: dict[str, Any]) -> dict[str, list[float]]:
    """Wall-time samples (hyperfine 1.x 'times', 2.x 'measurements') plus peak RSS when present."""
    series: dict[str, list[float]] = {}
    if isinstance(result.get("times"), list):
        series["s"] = [float(t) for t in result["times"]]
    measurements = result.get("measurements")
    if isinstance(measurements, list) and measurements:
        series["s"] = [float(m["time_wall_clock"]["value"]) for m in measurements if "time_wall_clock" in m]
        rss = [float(m["memory_peak_resident"]["value"]) for m in measurements if "memory_peak_resident" in m]
        if rss:
            series["B"] = rss
    return series


def load_hyperfine(path: Path) -> list[Bench]:
    data = json.loads(path.read_text(encoding="utf-8"))
    pairs: dict[tuple[str, str], dict[str, list[float]]] = {}
    for result in data.get("results", []):
        label = str(result.get("name") or result.get("command", ""))
        side, sep, name = label.partition(":")
        if not sep or side not in ("base", "head") or not name:
            fail(f"{path}: command {label!r} must be named base:<bench> or head:<bench> (hyperfine -n)")
        series = hyperfine_series(result)
        if not series.get("s"):
            fail(f"{path}: {label!r} has no timing samples; rerun hyperfine with --export-json")
        for unit, samples in series.items():
            pairs.setdefault((name, unit), {})[side] = samples
    benches = []
    for (name, unit), sides in pairs.items():
        if set(sides) != {"base", "head"}:
            fail(f"{path}: benchmark {name!r} needs both base: and head: commands")
        label = name if unit == "s" else f"{name} (peak memory)"
        benches.append(Bench(label, unit, True, sides["base"], sides["head"]))
    return benches


def load_samples(path: Path) -> list[Bench]:
    data = json.loads(path.read_text(encoding="utf-8"))
    benches = []
    for item in data.get("benchmarks", []):
        try:
            bench = Bench(
                name=str(item["name"]),
                unit=str(item.get("unit", "")),
                lower_is_better=bool(item.get("lower_is_better", True)),
                base=[float(v) for v in item["base"]],
                head=[float(v) for v in item["head"]],
            )
        except (KeyError, TypeError, ValueError) as exc:
            fail(f"{path}: malformed benchmark entry {item!r}: {exc}")
        benches.append(bench)
    return benches


def signed_change(base: float, head: float, lower_is_better: bool) -> float:
    """Percent change where positive means better."""
    if base == 0:
        return 0.0
    raw = (head - base) / base * 100.0
    return -raw if lower_is_better else raw


def analyse(bench: Bench, noise_floor: float, rng: random.Random) -> Result:
    if len(bench.base) < 2 or len(bench.head) < 2:
        fail(f"{bench.name}: need at least 2 samples per side (use 10+ for real evidence)")
    b_med, h_med = statistics.median(bench.base), statistics.median(bench.head)
    b_mean, h_mean = statistics.fmean(bench.base), statistics.fmean(bench.head)
    b_sd, h_sd = statistics.stdev(bench.base), statistics.stdev(bench.head)
    b_cv = b_sd / b_mean if b_mean else 0.0
    h_cv = h_sd / h_mean if h_mean else 0.0
    boots = sorted(
        signed_change(
            statistics.median(rng.choices(bench.base, k=len(bench.base))),
            statistics.median(rng.choices(bench.head, k=len(bench.head))),
            bench.lower_is_better,
        )
        for _ in range(BOOTSTRAP_ROUNDS)
    )
    lo = boots[int(0.025 * BOOTSTRAP_ROUNDS)]
    hi = boots[int(0.975 * BOOTSTRAP_ROUNDS) - 1]
    change = signed_change(b_med, h_med, bench.lower_is_better)
    if lo > 0 and change >= noise_floor:
        verdict = "improved"
    elif hi < 0 and change <= -noise_floor:
        verdict = "regressed"
    elif max(b_cv, h_cv) > NOISY_CV:
        verdict = "noisy"
    else:
        verdict = "no change"
    return Result(
        bench.name,
        bench.unit,
        bench.lower_is_better,
        len(bench.base),
        len(bench.head),
        b_med,
        h_med,
        b_mean,
        h_mean,
        b_sd,
        h_sd,
        b_cv,
        h_cv,
        change,
        lo,
        hi,
        verdict,
    )


def fmt(value: float, unit: str) -> str:
    if unit == "s":
        for scale, label in ((1.0, "s"), (1e-3, "ms"), (1e-6, "µs"), (1e-9, "ns")):
            if abs(value) >= scale or label == "ns":
                return f"{value / scale:.3g} {label}"
    if unit == "B":
        for scale, label in ((1 << 30, "GiB"), (1 << 20, "MiB"), (1 << 10, "KiB"), (1, "B")):
            if abs(value) >= scale or label == "B":
                return f"{value / scale:.3g} {label}"
    return f"{value:.4g} {unit}".strip()


ICON = {"improved": "🟢 improved", "regressed": "🔴 regressed", "no change": "⚪ no change", "noisy": "🟡 noisy"}


def markdown(results: list[Result], noise_floor: float) -> str:
    lines = [
        "| Benchmark | Base (median ± sd) | Head (median ± sd) | Change | 95% CI | Runs | Verdict |",
        "| --- | --- | --- | --- | --- | --- | --- |",
    ]
    for r in results:
        lines.append(
            f"| {r.name} | {fmt(r.base_median, r.unit)} ± {fmt(r.base_stdev, r.unit)} "
            f"| {fmt(r.head_median, r.unit)} ± {fmt(r.head_stdev, r.unit)} "
            f"| {r.change_pct:+.1f}% | {r.ci_low_pct:+.1f}% … {r.ci_high_pct:+.1f}% "
            f"| {r.n_base}/{r.n_head} | {ICON[r.verdict]} |"
        )
    lines.append("")
    lines.append(
        f"Change is signed so **positive = better** (faster, less memory, or higher throughput). "
        f"Verdicts need the 95% bootstrap CI to exclude 0 and |change| ≥ {noise_floor:g}%; "
        f"🟡 marks samples with CV > {NOISY_CV:.0%}."
    )
    return "\n".join(lines) + "\n"


COLORS = {"improved": "#0aac23", "regressed": "#dc3c3d", "no change": "#c2c2c2", "noisy": "#fbb315"}


def svg_chart(results: list[Result], title: str) -> str:
    """Diverging horizontal bars of % change (right = better) with CI whiskers."""
    width, label_w, value_w, row_h, top, bottom = 1100, 240, 330, 40, 70, 56
    plot_w = width - label_w - value_w - 40
    height = top + row_h * len(results) + bottom
    extent = max([5.0] + [max(abs(r.ci_low_pct), abs(r.ci_high_pct), abs(r.change_pct)) for r in results])
    step = next((s for s in (1, 2, 5, 10, 20, 25, 50, 100, 200, 500, 1000) if s * 2 >= extent), 5000)
    extent = step * 2.2
    ticks = [-2 * step, -step, 0, step, 2 * step]
    x0 = label_w + plot_w / 2

    def x(pct: float) -> float:
        return x0 + pct / extent * (plot_w / 2)

    out = [
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" '
        f'viewBox="0 0 {width} {height}" font-family="-apple-system,Segoe UI,Helvetica,Arial,sans-serif">',
        f'<rect width="{width}" height="{height}" fill="#ffffff"/>',
        f'<text x="20" y="30" font-size="18" font-weight="600" fill="#191919">{escape(title)}</text>',
        '<text x="20" y="52" font-size="13" fill="#666666">Median change vs base, 95% bootstrap CI. '
        "Right of 0 = better, left = worse.</text>",
    ]
    for tick in ticks:
        tx = x(tick)
        color = "#c2c2c2" if tick == 0 else "#e7e7e7"
        out.append(
            f'<line x1="{tx:.1f}" y1="{top - 6}" x2="{tx:.1f}" y2="{height - bottom + 6}" '
            f'stroke="{color}" stroke-width="1"/>'
        )
        out.append(
            f'<text x="{tx:.1f}" y="{height - bottom + 24}" font-size="12" fill="#666666" '
            f'text-anchor="middle">{tick:+.0f}%</text>'
        )
    out.append(
        f'<text x="{x(-2 * step):.1f}" y="{height - 10}" font-size="12" fill="#666666">◀ worse</text>'
        f'<text x="{x(2 * step):.1f}" y="{height - 10}" font-size="12" fill="#666666" '
        f'text-anchor="end">better ▶</text>'
    )
    for i, r in enumerate(results):
        cy = top + i * row_h + row_h / 2
        bar_h = 16
        left, right = sorted((x(0), x(r.change_pct)))
        out.append(
            f'<text x="{label_w - 12}" y="{cy + 4:.1f}" font-size="13" fill="#191919" '
            f'text-anchor="end">{escape(r.name[:34])}</text>'
        )
        out.append(
            f'<rect x="{left:.1f}" y="{cy - bar_h / 2:.1f}" width="{max(right - left, 2):.1f}" '
            f'height="{bar_h}" rx="4" fill="{COLORS[r.verdict]}"/>'
        )
        out.append(
            f'<line x1="{x(r.ci_low_pct):.1f}" y1="{cy:.1f}" x2="{x(r.ci_high_pct):.1f}" y2="{cy:.1f}" '
            f'stroke="#191919" stroke-width="2"/>'
        )
        for edge in (r.ci_low_pct, r.ci_high_pct):
            out.append(
                f'<line x1="{x(edge):.1f}" y1="{cy - 6:.1f}" x2="{x(edge):.1f}" y2="{cy + 6:.1f}" '
                f'stroke="#191919" stroke-width="2"/>'
            )
        summary = f"{r.change_pct:+.1f}%  {fmt(r.base_median, r.unit)} → {fmt(r.head_median, r.unit)}  {r.verdict}"
        out.append(
            f'<text x="{label_w + plot_w + 16}" y="{cy + 4:.1f}" font-size="12" fill="#191919">{escape(summary)}</text>'
        )
    out.append("</svg>")
    return "\n".join(out) + "\n"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--hyperfine", action="append", default=[], type=Path)
    parser.add_argument("--samples", action="append", default=[], type=Path)
    parser.add_argument("--md", type=Path)
    parser.add_argument("--json", type=Path)
    parser.add_argument("--svg", type=Path)
    parser.add_argument("--title", default="Benchmarks: this branch vs base")
    parser.add_argument("--noise-floor", type=float, default=2.0)
    parser.add_argument("--seed", type=int, default=1)
    args = parser.parse_args(argv)

    benches: list[Bench] = []
    for path in args.hyperfine:
        if not path.is_file():
            fail(f"no such file: {path}")
        benches.extend(load_hyperfine(path))
    for path in args.samples:
        if not path.is_file():
            fail(f"no such file: {path}")
        benches.extend(load_samples(path))
    if not benches:
        fail("no benchmarks; pass --hyperfine or --samples")

    rng = random.Random(args.seed)
    results = [analyse(b, args.noise_floor, rng) for b in benches]
    table = markdown(results, args.noise_floor)
    if args.md:
        args.md.write_text(table, encoding="utf-8")
    else:
        sys.stdout.write(table)
    if args.json:
        payload: dict[str, Any] = {"noise_floor_pct": args.noise_floor, "results": [asdict(r) for r in results]}
        args.json.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    if args.svg:
        args.svg.write_text(svg_chart(results, args.title), encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
