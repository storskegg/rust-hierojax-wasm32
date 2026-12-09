#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-only
// DJE-79: opens multicol-reflow.html in each engine and prints what it shows.
//   node run.mjs [--engines firefox,chromium,webkit]
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';
import { launch } from '../lib/engines.mjs';

const { values: v } = parseArgs({ options: { engines: { type: 'string', default: 'firefox,chromium,webkit' } } });
const url = new URL('./multicol-reflow.html', import.meta.url).href;
void fileURLToPath;
for (const engine of v.engines.split(',')) {
  const browser = await launch(engine);
  const page = await (await browser.newContext({ viewport: { width: 1000, height: 700 }, deviceScaleFactor: 1 })).newPage();
  await page.goto(url);
  await page.waitForFunction(() => window.__done === true);
  console.log(`== ${engine}\n` + await page.textContent('#out'));
  await browser.close();
}
