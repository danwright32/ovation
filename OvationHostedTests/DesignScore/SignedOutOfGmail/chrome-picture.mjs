import { readFileSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { windowCorner } from "../ChromePicture/window-corner.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const repo = resolve(here, "..", "..", "..");
const settled = "docs/design/settled/signed-out-of-gmail.html";
const tools = process.env.DESIGN_SCORE_TOOLS || join(homedir(), ".claude", "skills", "design-rounds", "score");
const web = await import(pathToFileURL(join(tools, "capture-web.mjs")).href);
const frames = JSON.parse(readFileSync(join(here, "settled.json"), "utf8")).frames;
const slot = ".signedoutfoot .fault";

const playwright = web.loadPlaywright(web.findPlaywright({ repo }));
const browser = await web.launchChrome(playwright, undefined, web.LAUNCH_ARGS);
try {
  const source = await browser.newPage({ viewport: { width: 1280, height: 900 } });
  await source.goto(pathToFileURL(join(repo, settled)).href);
  let first = null;
  const read = {};
  for (const frame of frames) {
    const doc = await source.evaluate((id) => window.designFrameDocument(id), frame.id);
    const page = await browser.newPage({ viewport: { width: frame.width, height: 900 } });
    await page.setContent(doc, { waitUntil: "load" });
    await web.settle(page, frame.width);
    const measured = await page.evaluate((at) => {
      const boxOf = (element) => {
        const box = element.getBoundingClientRect();
        return [box.x + window.scrollX, box.y + window.scrollY, box.width, box.height];
      };
      const drawn = document.querySelector(at);
      const opened = document.querySelector(".signedoutfoot .railpop");
      const win = drawn && drawn.closest(".win");
      if (!win || !opened) return null;
      const boxes = {
        exact: boxOf(drawn),
        slot: boxOf(drawn).map(Math.round),
        window: boxOf(win).map(Math.round),
        corner: getComputedStyle(win).borderTopLeftRadius,
        read: boxOf(opened).map(Math.round),
      };
      document.querySelector(".signedoutfoot").style.visibility = "hidden";
      return boxes;
    }, slot);
    if (!measured) {
      throw new Error(`frame ${frame.id} draws no foot line and panel inside a .win, so there is nothing to measure`);
    }
    await web.settle(page, frame.width);
    const picture = await page.screenshot({ fullPage: true, animations: "disabled", caret: "hide" });
    read[frame.id] = measured.read;
    if (!first) {
      first = { ...measured, picture, width: frame.width, id: frame.id };
    } else if (!picture.equals(first.picture) || JSON.stringify(measured.slot) !== JSON.stringify(first.slot)) {
      throw new Error(`frame ${frame.id} is drawn on a different screen from ${first.id}, so one picture cannot stand for both`);
    }
    console.log(`${frame.id}: slot ${JSON.stringify(measured.exact)} read ${JSON.stringify(measured.read)}`);
    await page.close();
  }
  const windowRadius = windowCorner(first.corner);
  writeFileSync(join(here, "foot-chrome.png"), first.picture);
  const built = {
    chrome: {
      captured: "foot-chrome.png",
      from: `every frame of ${settled}, drawn by chrome-picture.mjs at ${first.width} wide with the first line and its panel hidden, and the same picture in each; the line's box measured ${JSON.stringify(first.exact)}, rounded to whole pixels`,
      slot: first.slot,
      window: first.window,
      windowRadius,
      read,
      width: first.width,
    },
    fixture: "fixture.json",
  };
  writeFileSync(join(here, "built-foot.json"), JSON.stringify(built, null, 2) + "\n");
} finally {
  await browser.close();
}
