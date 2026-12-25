#!/usr/bin/env bash
set -euo pipefail

: "${CAPTURE_URL:?Set CAPTURE_URL to the exact preview URL to capture.}"
: "${CAPTURE_DIR:?Set CAPTURE_DIR to the evidence output directory.}"
/usr/bin/time -p mkdir -p "$CAPTURE_DIR"
/usr/bin/time -p node - "$CAPTURE_URL" "$CAPTURE_DIR" <<'NODE'
const fs = require('node:fs');
const path = require('node:path');
const { createRequire } = require('node:module');

const [url, output] = process.argv.slice(2);
let parsed;
try { parsed = new URL(url); }
catch (error) { console.error(`Invalid CAPTURE_URL: ${error.message}`); process.exit(1); }
if (!['http:', 'https:'].includes(parsed.protocol)) {
  console.error('CAPTURE_URL must use HTTP or HTTPS.');
  process.exit(1);
}

const runtime = path.join(process.env.HOME, '.local/share/omgithub-playwright');
let config, chromium;
try {
  config = JSON.parse(fs.readFileSync(path.join(runtime, process.platform === 'darwin' ? 'metal.json' : 'linux.json'), 'utf8'));
  const require = createRequire(path.join(runtime, 'package.json'));
  ({ chromium } = require('playwright'));
} catch (error) {
  console.error(`Browser automation setup unavailable: ${error.message}`);
  process.exit(75);
}
if (process.platform === 'linux') {
  try { process.env.DISPLAY ||= ':' + fs.readFileSync(path.join(runtime, 'display'), 'utf8').trim(); }
  catch (error) { console.error(`Browser display unavailable: ${error.message}`); process.exit(75); }
}

const temporaryNavigationError = error => {
  const message = String(error?.message || error);
  return /timeout|net::|navigation|target closed|browser.*closed|connection|crash|disconnected/i.test(message);
};
let browser;
let exitCode = 0;
(async () => {
  try {
    try {
      browser = await chromium.launch({ ...config.browser.launchOptions, timeout: 30000 });
    } catch (error) {
      console.error(`Temporary browser launch failure: ${error.message}`);
      exitCode = 75;
      return;
    }

    for (const [view, width, height] of [['desktop', 1440, 900], ['mobile', 390, 844]]) {
      let page;
      try {
        page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: 1 });
        page.setDefaultTimeout(30000);
        const pageErrors = [];
        page.on('pageerror', error => pageErrors.push(error.message));
        let response;
        try {
          response = await page.goto(url, { waitUntil: 'load', timeout: 45000 });
        } catch (error) {
          console.error(`Temporary ${view} navigation failure: ${error.message}`);
          exitCode = temporaryNavigationError(error) ? 75 : 1;
          return;
        }
        if (!response) {
          console.error(`No HTTP response while loading ${view} capture.`);
          exitCode = 75;
          return;
        }
        if (!response.ok()) {
          console.error(`HTTP ${response.status()} loading ${url}`);
          exitCode = [408, 429, 500, 502, 503, 504].includes(response.status()) ? 75 : 1;
          return;
        }
        await page.locator('body').waitFor({ state: 'visible', timeout: 30000 });
        await page.waitForFunction(() => document.readyState === 'complete' && document.body && document.body.getBoundingClientRect().height > 0, { timeout: 30000 });
        await page.evaluate(() => document.fonts?.ready);
        // Require visible, meaningful app content rather than accepting a blank page/canvas.
        const rendered = await page.evaluate(() => {
          const body = document.body;
          const text = (body.innerText || '').replace(/\s+/g, ' ').trim();
          const visible = [...body.querySelectorAll('canvas,button,[id],main,section')].some(element => {
            const rect = element.getBoundingClientRect();
            const style = getComputedStyle(element);
            return rect.width > 0 && rect.height > 0 && style.display !== 'none' && style.visibility !== 'hidden';
          });
          return { text, visible };
        });
        if (!rendered.visible || rendered.text.length < 20) {
          console.error(`Rendering defect in ${view}: app content is blank or not visible.`);
          exitCode = 1;
          return;
        }
        if (pageErrors.length) {
          console.error(`${view} page errors: ${pageErrors.join('; ')}`);
          exitCode = 1;
          return;
        }
        await page.waitForTimeout(500);
        const filename = path.join(output, `final-${view}.png`);
        await page.screenshot({ path: filename, fullPage: false, timeout: 30000 });
        console.log(`Captured ${view} (${width}x${height}): ${filename}`);
      } catch (error) {
        console.error(`${view} capture failed: ${error.message}`);
        exitCode = temporaryNavigationError(error) ? 75 : 1;
        return;
      } finally {
        await page?.close().catch(error => console.error(`Could not close ${view} page: ${error.message}`));
      }
    }
  } finally {
    await browser?.close().catch(error => {
      console.error(`Could not close capture browser: ${error.message}`);
      if (!exitCode) exitCode = 75;
    });
  }
})().then(() => { process.exitCode = exitCode; }).catch(error => {
  console.error(error);
  process.exitCode = 1;
});
NODE
