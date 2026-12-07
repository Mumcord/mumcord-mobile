// SPDX-License-Identifier: AGPL-3.0-only
//
// Exports every *-<width>x<height>.html creative asset in this folder to a PNG of the same name and
// exact size (e.g. header-3840x1646.html → header-3840x1646.png), then writes the safe-area check
// sheets to preview/ (see preview.html).
//
// App Store Connect refuses images with an alpha channel. Chromium writes opaque pages as 8-bit RGB
// PNGs; the check below stops the export if a Chromium version ever writes anything else.
//
// Usage: node render.mjs
// Needs playwright-core and a Chromium build; point to them with PLAYWRIGHT_CORE (module path) and
// CHROMIUM (executable path) if they are not resolvable / installed by Playwright. The font is
// bundled in docs/store/fonts/, so no network access is needed.
import { mkdirSync, readdirSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import process from "node:process";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const { chromium } = await import(process.env.PLAYWRIGHT_CORE ?? "playwright-core");

// Bytes 24 and 25 of a PNG are the bit depth and colour type of its IHDR chunk; 8 and 2 mean
// 8-bit RGB without alpha.
function assertRgbWithoutAlpha(png, name) {
  if (png[24] !== 8 || png[25] !== 2) {
    throw new Error(`${name}: expected an 8-bit RGB PNG, got depth ${png[24]}, colour type ${png[25]}`);
  }
}

async function shoot(browser, url, width, height, path, fullPage = false) {
  const page = await browser.newPage({ viewport: { width, height }, deviceScaleFactor: 1 });
  await page.goto(url, { waitUntil: "networkidle" });
  await page.evaluate(() => document.fonts.ready);
  const png = await page.screenshot({ fullPage });
  assertRgbWithoutAlpha(png, path);
  writeFileSync(path, png);
  await page.close();
}

const browser = await chromium.launch({
  executablePath: process.env.CHROMIUM,
  args: ["--allow-file-access-from-files"],
});
try {
  const assets = readdirSync(here)
    .filter((f) => /-\d+x\d+\.html$/.test(f))
    .sort();
  for (const file of assets) {
    const [, width, height] = /-(\d+)x(\d+)\.html$/.exec(file).map(Number);
    const out = join(here, file.replace(/\.html$/, ".png"));
    await shoot(browser, pathToFileURL(join(here, file)).href, width, height, out);
    console.log(`rendered ${file}`);
  }
  mkdirSync(join(here, "preview"), { recursive: true });
  const previewUrl = pathToFileURL(join(here, "preview.html")).href;
  for (const file of assets) {
    const name = file.replace(/\.html$/, "");
    const out = join(here, "preview", `${name}-safe-area.png`);
    await shoot(browser, `${previewUrl}?asset=${name}`, 1600, 400, out, true);
    console.log(`previewed ${name}`);
  }
} finally {
  await browser.close();
}
