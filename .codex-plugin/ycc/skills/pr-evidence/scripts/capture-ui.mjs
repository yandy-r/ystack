#!/usr/bin/env node
// capture-ui.mjs — deterministic before/after UI evidence for pull requests.
//
// Subcommands:
//   shoot   --url <origin> --spec <spec.json> --label <before|after> --out <dir>
//           Screenshot every route x viewport in the spec (and record videos
//           for routes with "record": true) against one running app.
//   compose --before <dir> --after <dir> --out <dir> [--threshold <0-255>]
//           Pair same-named PNGs into one "Before | After | Diff" image each and
//           write summary.json with the changed-pixel ratio per pair.
//   render  --input <file.svg|file.html> --out <file.png> [--width <px>]
//           Render a local SVG/HTML file (e.g. a benchmark chart) to PNG.
//
// Playwright is resolved from the current project first, then globally.
// Exit codes: 0 success, 1 usage or runtime error.

import { createRequire } from 'node:module';
import { existsSync, mkdirSync, readFileSync, readdirSync, renameSync, statSync, writeFileSync } from 'node:fs';
import { basename, extname, join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const DEFAULT_VIEWPORTS = [
  { name: 'mobile', width: 375, height: 667, deviceScaleFactor: 2, isMobile: true, hasTouch: true },
  { name: 'tablet', width: 768, height: 1024, deviceScaleFactor: 2, isMobile: true, hasTouch: true },
  { name: 'laptop', width: 1366, height: 768 },
  { name: 'desktop', width: 1920, height: 1080 },
  { name: 'wide', width: 2560, height: 1440 },
];
const MAX_IMAGE_BYTES = 9.5 * 1024 * 1024; // GitHub attachments cap images at 10 MB.
const PANEL_CSS_WIDTH = 900; // each panel in a composite, before downscaling.

function die(msg) {
  process.stderr.write(`capture-ui.mjs: error: ${msg}\n`);
  process.exit(1);
}

function parseArgs(argv) {
  const [cmd, ...rest] = argv;
  const opts = {};
  for (let i = 0; i < rest.length; i += 1) {
    const key = rest[i];
    if (!key.startsWith('--')) die(`unexpected argument: ${key}`);
    const value = rest[i + 1];
    if (value === undefined || value.startsWith('--')) die(`${key} needs a value`);
    opts[key.slice(2)] = value;
    i += 1;
  }
  return { cmd, opts };
}

function need(opts, ...keys) {
  for (const k of keys) if (!opts[k]) die(`missing --${k}`);
}

async function loadPlaywright() {
  const attempts = [
    () => createRequire(join(process.cwd(), 'package.json'))('playwright'),
    () => createRequire(join(process.cwd(), 'package.json'))('@playwright/test'),
    () => createRequire(import.meta.url)('playwright'),
  ];
  for (const attempt of attempts) {
    try {
      return attempt();
    } catch {
      // try the next resolution strategy
    }
  }
  try {
    return await import('playwright');
  } catch {
    die('Playwright not found. Install it in the project (npm i -D playwright && npx playwright install chromium) or globally.');
  }
}

function slug(text) {
  return String(text).toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') || 'root';
}

async function runActions(page, actions = []) {
  for (const a of actions) {
    if (a.click) await page.locator(a.click).first().click();
    else if (a.hover) await page.locator(a.hover).first().hover();
    else if (a.fill) await page.locator(a.fill).first().fill(String(a.value ?? ''));
    else if (a.press) await page.keyboard.press(a.press);
    else if (a.waitFor) await page.locator(a.waitFor).first().waitFor({ state: 'visible' });
    else if (a.scroll) await page.locator(a.scroll).first().scrollIntoViewIfNeeded();
    else if (a.wait) await page.waitForTimeout(Number(a.wait));
    else die(`unknown action: ${JSON.stringify(a)}`);
  }
}

async function settle(page, route) {
  try {
    await page.waitForLoadState('networkidle', { timeout: 15000 });
  } catch {
    // long-polling apps never go idle; the load event already fired
  }
  if (route.waitFor) await page.locator(route.waitFor).first().waitFor({ state: 'visible' });
  await page.evaluate(() => document.fonts && document.fonts.ready);
}

async function shoot(opts) {
  need(opts, 'url', 'spec', 'label', 'out');
  const spec = JSON.parse(readFileSync(opts.spec, 'utf8'));
  if (!Array.isArray(spec.routes) || spec.routes.length === 0) die('spec.routes must be a non-empty array');
  const viewports = spec.viewports ?? DEFAULT_VIEWPORTS;
  const outDir = resolve(opts.out);
  mkdirSync(outDir, { recursive: true });
  const { chromium } = await loadPlaywright();
  const browser = await chromium.launch();
  const written = [];
  try {
    for (const route of spec.routes) {
      const name = slug(route.name ?? route.path);
      for (const vp of route.viewports ? viewports.filter((v) => route.viewports.includes(v.name)) : viewports) {
        const record = Boolean(route.record);
        const context = await browser.newContext({
          viewport: { width: vp.width, height: vp.height },
          deviceScaleFactor: vp.deviceScaleFactor ?? 1,
          isMobile: vp.isMobile ?? false,
          hasTouch: vp.hasTouch ?? false,
          colorScheme: spec.colorScheme ?? 'light',
          locale: spec.locale ?? 'en-US',
          timezoneId: spec.timezoneId ?? 'UTC',
          // Recordings exist to show motion, so only stills reduce it.
          reducedMotion: record ? 'no-preference' : 'reduce',
          storageState: spec.storageState,
          recordVideo: record ? { dir: outDir, size: { width: vp.width, height: vp.height } } : undefined,
        });
        const page = await context.newPage();
        if (spec.freezeTime !== false) await page.clock.setFixedTime(new Date(spec.freezeTime ?? '2024-01-01T12:00:00Z'));
        await page.goto(new URL(route.path, opts.url).toString(), { waitUntil: 'load' });
        await settle(page, route);
        if (record) {
          await page.waitForTimeout(500);
          await runActions(page, route.actions);
          await page.waitForTimeout(Number(route.tail ?? 800));
        } else {
          await runActions(page, route.actions);
          const css = spec.hideSelectors?.length
            ? `${spec.hideSelectors.join(',')}{visibility:hidden !important}`
            : undefined;
          const file = join(outDir, `${name}--${vp.name}.png`);
          await page.screenshot({
            path: file,
            fullPage: route.fullPage ?? spec.fullPage ?? true,
            animations: 'disabled',
            caret: 'hide',
            scale: 'device',
            mask: (spec.maskSelectors ?? []).map((s) => page.locator(s)),
            maskColor: '#FF00FF',
            style: css,
          });
          written.push(file);
        }
        const video = page.video();
        await context.close();
        if (video) {
          const target = join(outDir, `${name}--${vp.name}--${opts.label}.webm`);
          renameSync(await video.path(), target);
          written.push(target);
        }
      }
    }
  } finally {
    await browser.close();
  }
  process.stdout.write(`${JSON.stringify({ label: opts.label, files: written }, null, 2)}\n`);
}

function composeHtml() {
  return `<!doctype html><html><head><meta charset="utf-8"><style>
  body{margin:0;background:#f9f9f9;font:14px/1.4 -apple-system,Segoe UI,Helvetica,Arial,sans-serif;color:#191919}
  #wrap{display:inline-flex;gap:16px;padding:16px;background:#f9f9f9}
  figure{margin:0;background:#fff;border:1px solid rgba(11,11,11,.1);border-radius:6px;padding:8px}
  figcaption{font-weight:600;margin:0 0 6px;color:#666}
  canvas{display:block}
  </style></head><body><div id="wrap"></div></body></html>`;
}

async function composePair(page, beforeFile, afterFile, threshold) {
  const toData = (f) => `data:image/png;base64,${readFileSync(f).toString('base64')}`;
  return page.evaluate(
    async ({ a, b, threshold: t, panelWidth }) => {
      const load = (src) =>
        new Promise((ok, fail) => {
          const img = new Image();
          img.onload = () => ok(img);
          img.onerror = fail;
          img.src = src;
        });
      const [imgA, imgB] = await Promise.all([load(a), load(b)]);
      const w = Math.max(imgA.width, imgB.width);
      const h = Math.max(imgA.height, imgB.height);
      const pixels = (img) => {
        const c = document.createElement('canvas');
        c.width = w;
        c.height = h;
        const ctx = c.getContext('2d');
        ctx.fillStyle = '#ffffff';
        ctx.fillRect(0, 0, w, h);
        ctx.drawImage(img, 0, 0);
        return { c, data: ctx.getImageData(0, 0, w, h).data };
      };
      const A = pixels(imgA);
      const B = pixels(imgB);
      const diff = document.createElement('canvas');
      diff.width = w;
      diff.height = h;
      const dctx = diff.getContext('2d');
      const out = dctx.createImageData(w, h);
      let changed = 0;
      for (let y = 0; y < h; y += 1) {
        for (let x = 0; x < w; x += 1) {
          const i = (y * w + x) * 4;
          const outside = x >= imgA.width || y >= imgA.height || x >= imgB.width || y >= imgB.height;
          const delta = Math.max(
            Math.abs(A.data[i] - B.data[i]),
            Math.abs(A.data[i + 1] - B.data[i + 1]),
            Math.abs(A.data[i + 2] - B.data[i + 2]),
          );
          if (outside || delta > t) {
            changed += 1;
            out.data.set([220, 60, 61, 255], i); // changed pixel
          } else {
            const g = 200 + Math.round((B.data[i] + B.data[i + 1] + B.data[i + 2]) / 3 / 255 * 55);
            out.data.set([g, g, g, 255], i); // unchanged, faded
          }
        }
      }
      dctx.putImageData(out, 0, 0);
      const ratio = changed / (w * h);
      const wrap = document.getElementById('wrap');
      wrap.innerHTML = '';
      const scale = Math.min(1, panelWidth / w);
      for (const [label, canvas] of [
        ['Before (base)', A.c],
        ['After (this branch)', B.c],
        [`Diff: ${(ratio * 100).toFixed(2)}% of pixels changed`, diff],
      ]) {
        const fig = document.createElement('figure');
        const cap = document.createElement('figcaption');
        cap.textContent = label;
        canvas.style.width = `${Math.round(w * scale)}px`;
        canvas.style.height = `${Math.round(h * scale)}px`;
        fig.append(cap, canvas);
        wrap.append(fig);
      }
      return { width: w, height: h, changedPixels: changed, changedRatio: ratio };
    },
    { a: toData(beforeFile), b: toData(afterFile), threshold, panelWidth: PANEL_CSS_WIDTH },
  );
}

async function compose(opts) {
  need(opts, 'before', 'after', 'out');
  const threshold = Number(opts.threshold ?? 16);
  const outDir = resolve(opts.out);
  mkdirSync(outDir, { recursive: true });
  const pngs = (d) => new Set(readdirSync(d).filter((f) => extname(f) === '.png'));
  const before = pngs(opts.before);
  const after = pngs(opts.after);
  const names = [...new Set([...before, ...after])].sort();
  const { chromium } = await loadPlaywright();
  const browser = await chromium.launch();
  const summary = [];
  try {
    const page = await browser.newPage({ viewport: { width: 1280, height: 800 } });
    await page.setContent(composeHtml());
    for (const name of names) {
      if (!before.has(name) || !after.has(name)) {
        summary.push({ name, status: before.has(name) ? 'removed' : 'added' });
        continue;
      }
      const stats = await composePair(page, join(opts.before, name), join(opts.after, name), threshold);
      let file = join(outDir, name);
      await page.locator('#wrap').screenshot({ path: file });
      if (statSync(file).size > MAX_IMAGE_BYTES) {
        file = join(outDir, `${basename(name, '.png')}.jpg`);
        await page.locator('#wrap').screenshot({ path: file, type: 'jpeg', quality: 80 });
      }
      summary.push({ name, status: stats.changedPixels === 0 ? 'unchanged' : 'changed', composite: file, ...stats });
    }
  } finally {
    await browser.close();
  }
  writeFileSync(join(outDir, 'summary.json'), `${JSON.stringify(summary, null, 2)}\n`);
  process.stdout.write(`${JSON.stringify(summary, null, 2)}\n`);
}

async function render(opts) {
  need(opts, 'input', 'out');
  const input = resolve(opts.input);
  if (!existsSync(input)) die(`no such file: ${input}`);
  const { chromium } = await loadPlaywright();
  const browser = await chromium.launch();
  try {
    const page = await browser.newPage({ viewport: { width: Number(opts.width ?? 1000), height: 600 }, deviceScaleFactor: 2 });
    await page.goto(pathToFileURL(input).toString());
    const target = extname(input) === '.svg' ? page.locator('svg').first() : page.locator('body');
    await target.screenshot({ path: resolve(opts.out) });
  } finally {
    await browser.close();
  }
  process.stdout.write(`${resolve(opts.out)}\n`);
}

const { cmd, opts } = parseArgs(process.argv.slice(2));
const commands = { shoot, compose, render };
if (!commands[cmd]) die('usage: capture-ui.mjs <shoot|compose|render> [--options]; see the header of this file');
commands[cmd](opts).catch((err) => die(err?.stack ?? String(err)));
