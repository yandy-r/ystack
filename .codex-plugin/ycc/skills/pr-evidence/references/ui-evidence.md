# UI Evidence

## Contents

- Goal
- Pick what to show
- Run base and branch
- Capture spec
- Shoot and compose
- Determinism checklist
- Motion and interaction
- Non-web interfaces
- Manifest

## Goal

The reviewer checks alignment, spacing, overflow and responsiveness at a glance.
Every changed screen appears at small, medium and large sizes, base next to branch,
with the pixels that changed highlighted.

## Pick what to show

Read the diff and list the screens and states the change affects: the page that
renders a changed component, plus the states that exercise it (empty, loading,
error, long text, hover, open menu, dark mode when themes changed). Prefer three
to six well-chosen states over every route in the app. Add one unaffected
neighbour screen when the change touches shared styles, to show nothing else moved.

## Run base and branch

Build and serve each checkout the same way, one after the other on the **same
port** so origin-dependent behaviour matches:

1. Install and start the base worktree (`npm ci && npm run build && npm run preview`,
   `npm run dev`, Storybook, or the project's own command). Wait until it answers.
2. Shoot with `--label before`, then stop the server.
3. Start the branch the same way, shoot with `--label after`, stop it.

Use production builds when the project has them; dev overlays and hot-reload
banners add noise. Seed the same data on both sides. Use the project's test
login or `storageState` file, never a real user's session.

## Capture spec

`capture-ui.mjs` reads a JSON spec:

```json
{
  "routes": [
    { "name": "settings", "path": "/settings", "waitFor": "[data-testid=settings-form]" },
    {
      "name": "settings-error",
      "path": "/settings",
      "actions": [
        { "fill": "#email", "value": "not-an-email" },
        { "click": "button[type=submit]" },
        { "waitFor": ".field-error" }
      ]
    },
    {
      "name": "menu-open",
      "path": "/",
      "record": true,
      "viewports": ["mobile", "desktop"],
      "actions": [{ "click": "[aria-label=Menu]" }, { "wait": 400 }]
    }
  ],
  "maskSelectors": ["[data-testid=avatar]", ".timestamp"],
  "hideSelectors": ["#intercom-container"],
  "colorScheme": "light",
  "freezeTime": "2024-01-01T12:00:00Z"
}
```

Actions: `click`, `hover`, `fill` + `value`, `press`, `waitFor`, `scroll`, `wait`
(milliseconds, last resort). Omit `viewports` to use the defaults:

| Name    | Size        | Why                                 |
| ------- | ----------- | ----------------------------------- |
| mobile  | 375 x 667   | small phone, touch, 2x density      |
| tablet  | 768 x 1024  | breakpoint edge, touch, 2x density  |
| laptop  | 1366 x 768  | common low-resolution laptop        |
| desktop | 1920 x 1080 | standard monitor                    |
| wide    | 2560 x 1440 | large screen, max-width and stretch |

Override `viewports` in the spec when the project defines its own breakpoints
(test one pixel each side of a breakpoint that the change touches). Add a dark
`colorScheme` run when theme tokens changed.

## Shoot and compose

```bash
node capture-ui.mjs shoot --url http://localhost:3000 --spec spec.json --label before --out "$EVIDENCE/ui/before"
node capture-ui.mjs shoot --url http://localhost:3000 --spec spec.json --label after  --out "$EVIDENCE/ui/after"
node capture-ui.mjs compose --before "$EVIDENCE/ui/before" --after "$EVIDENCE/ui/after" --out "$EVIDENCE/ui/compare"
```

`compose` writes one image per route and viewport with three panels (Before,
After, Diff in red) and `summary.json` with the share of changed pixels. Attach
the composites, not the raw shots. Playwright resolves from the project first;
if missing, install it in a scratch directory, not the project's manifest.

Before handing back, open every composite and check:

- The change is visible where expected, and nothing unexpected moved.
- Nothing overflows, truncates, overlaps or wraps badly at mobile and tablet.
- Content does not stretch awkwardly or leave empty gutters at wide.
- Masks cover only dynamic content (they show as magenta).

Report any layout bug you see in the summary; that is the point of the evidence.

## Determinism checklist

The script already freezes the clock, pins locale and timezone, reduces motion,
disables CSS animations and transitions, hides the caret, waits for network idle
and fonts. Two runs of the same build should give a 0% diff. When they do not:

- Mask or hide what still changes: timestamps, avatars, ads, maps, charts with
  live data, random IDs, carousels, third-party widgets.
- Wait for the real ready signal (`waitFor`) instead of adding `wait`.
- Stub or seed network data; never point both runs at a live API whose data moves.
- Use the same machine and browser build for both runs; fonts and antialiasing
  differ across operating systems.

## Motion and interaction

Use a recording when the change is an animation, transition, drag, scroll effect,
loading sequence or multi-step flow. Set `"record": true` on the route; the script
saves `<route>--<viewport>--before.webm` and `--after.webm` with reduced motion
off. Keep each clip under 10 seconds. GitHub renders `.webm` and `.mp4` inline
(10 MB on free plans, 100 MB on paid). For a looping preview, convert to GIF and
keep it under 10 MB:

```bash
ffmpeg -y -i in.webm -vf "fps=12,scale=800:-1:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse" out.gif
```

## Non-web interfaces

- **Terminal output (CLI, TUI):** record with `vhs` (a `.tape` file per state) or
  capture the before/after output as text in a fenced block.
- **Native or mobile apps:** use the platform's simulator screenshot command
  (`xcrun simctl io booted screenshot`, `adb exec-out screencap -p`) at the same
  device profile for both builds, then `compose` the PNGs.
- **Email or PDF output:** render to PNG and compose the same way.

## Manifest

Write `$EVIDENCE/ui/manifest.json` (contract in the skill) and
`$EVIDENCE/ui/evidence-section.md`: the UI part of the Evidence section, with
image references as absolute local paths, changed viewports first and unchanged
ones inside `<details>`. Return only the manifest path and a two-sentence summary.
