#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$PROJECT_DIR"
: "${CAPTURE_URL:?Set CAPTURE_URL to the exact preview URL}"
: "${CAPTURE_DIR:?Set CAPTURE_DIR to the evidence output directory}"
/usr/bin/time -p mkdir -p "$CAPTURE_DIR"

if /usr/bin/time -p node --input-type=module - "$CAPTURE_URL" "$CAPTURE_DIR" <<'CAPTURE'
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
const runtime = join(process.env.HOME, '.local/share/omgithub-playwright');
const require = createRequire(join(runtime, 'package.json'));
const { chromium } = require('playwright');
const config = JSON.parse(readFileSync(join(runtime, process.platform === 'darwin' ? 'metal.json' : 'linux.json'), 'utf8'));
if (process.platform === 'linux') process.env.DISPLAY ||= ':' + readFileSync(join(runtime, 'display'), 'utf8').trim();
const url = process.argv[2], output = process.argv[3];
let browser;
let exitCode = 1;
const temporary = error => Object.assign(error instanceof Error ? error : new Error(String(error)), { exitCode: 75 });
try {
  browser = await chromium.launch({ ...config.browser.launchOptions, timeout: 30000 }).catch(error => { throw temporary(error); });
  for (const [name, width, height] of [['desktop', 1280, 800], ['mobile', 390, 844]]) {
    const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: 1 }).catch(error => { throw temporary(error); });
    const pageErrors = [];
    page.on('pageerror', error => pageErrors.push(error.message));
    let response;
    try { response = await page.goto(url, { waitUntil: 'load', timeout: 45000 }); }
    catch (error) { throw temporary(error); }
    if (!response) throw temporary(new Error(`No response loading ${url}`));
    if (!response.ok()) {
      const status = response.status();
      throw Object.assign(new Error(`HTTP ${status} loading ${url}`), { exitCode: [408, 429, 500, 502, 503, 504].includes(status) ? 75 : 1 });
    }
    try {
      await page.waitForFunction(() => {
        const canvas = document.querySelector('#world canvas, canvas');
        const content = document.querySelector('main, #intro, body');
        return document.readyState === 'complete' && !!content && !!canvas && canvas.width > 0 && canvas.height > 0 && getComputedStyle(canvas).display !== 'none';
      }, null, { timeout: 20000 });
      await page.locator('#intro .card, body').first().waitFor({ state: 'visible', timeout: 10000 });
      await page.evaluate(() => document.fonts.ready);
      await page.waitForTimeout(1200);
    } catch (error) {
      throw new Error(`Rendered content was not ready for ${name}: ${error.message}`);
    }
    if (pageErrors.length) throw new Error(`JavaScript rendering error on ${name}: ${pageErrors.join('; ')}`);
    await page.screenshot({ path: join(output, `final-${name}.png`), fullPage: false, timeout: 30000 }).catch(error => {
      if (error.name === 'TimeoutError' || !browser.isConnected()) throw temporary(error);
      throw error;
    });
    console.log(`Captured ${name} at ${width}x${height}: ${join(output, `final-${name}.png`)}`);
    await page.close();
  }
  exitCode = 0;
} catch (error) {
  console.error(error);
  exitCode = error.exitCode || 1;
} finally {
  if (browser) {
    try { await browser.close(); }
    catch (error) { console.error(error); if (!exitCode) exitCode = 75; }
  }
}
process.exitCode = exitCode;
CAPTURE
then
  :
else
  status=$?
  exit "$status"
fi
