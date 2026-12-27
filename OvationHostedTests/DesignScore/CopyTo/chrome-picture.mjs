import { readFileSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { windowCorner } from "../ChromePicture/window-corner.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const repo = resolve(here, "..", "..", "..");
const ringReach = 4;
const file = "docs/design/settled/copy-to.html";
const tools = process.env.DESIGN_SCORE_TOOLS || join(homedir(), ".claude", "skills", "design-rounds", "score");
const web = await import(pathToFileURL(join(tools, "capture-web.mjs")).href);
const settled = JSON.parse(readFileSync(join(here, "settled.json"), "utf8"));
const playwright = web.loadPlaywright(web.findPlaywright({ repo }));
const browser = await web.launchChrome(playwright, undefined, web.LAUNCH_ARGS);

function measureAndHide(selector) {
  const slot = document.querySelector(selector);
  if (!slot || slot.childElementCount !== 1) return null;
  const box = slot.getBoundingClientRect();
  const [left, top, right, bottom] = [box.left + scrollX, box.top + scrollY, box.right + scrollX, box.bottom + scrollY]
    .map(Math.round);
  const corner = getComputedStyle(slot).borderTopLeftRadius;
  slot.style.visibility = "hidden";
  return { slot: [left, top, right - left, bottom - top], corner };
}

try {
  const source = await browser.newPage({ viewport: { width: settled.chrome.width, height: 900 } });
  await source.goto(pathToFileURL(join(repo, file)).href);
  for (const { id, width } of settled.frames) {
    const page = await browser.newPage({ viewport: { width, height: 900 } });
    await page.setContent(await source.evaluate((frame) => window.designFrameDocument(frame), id), { waitUntil: "load" });
    await web.settle(page, width);
    const measured = await page.evaluate(measureAndHide, settled.chrome.slot);
    if (!measured) throw new Error(`frame ${id} draws no ${settled.chrome.slot} holding one thing, so there is no slot to measure`);
    const { slot, corner } = measured;
    const windowRadius = windowCorner(corner, `frame ${id}'s slot`);
    await web.settle(page, width);
    const captured = `chrome-${id}.png`;
    writeFileSync(join(here, captured), await page.screenshot({ fullPage: true, animations: "disabled", caret: "hide" }));
    const around = [slot[0] - ringReach, slot[1], slot[2] + 2 * ringReach, slot[3]];
    const from = `frame ${id} of ${file}, drawn by chrome-picture.mjs at ${width} wide with ${settled.chrome.slot} hidden`;
    writeFileSync(join(here, `built-${id}.json`),
      JSON.stringify({ chrome: { captured, from, slot, width, window: around, windowRadius }, fixture: settled.fixture }, null, 2) + "\n");
    console.log(`${captured} written, its slot ${JSON.stringify(slot)}`);
    await page.close();
  }
} finally {
  await browser.close();
}
