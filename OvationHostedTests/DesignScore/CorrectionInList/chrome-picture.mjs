import { writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { windowCorner } from "../ChromePicture/window-corner.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const repo = resolve(here, "..", "..", "..");
const design = join(repo, "docs", "design", "settled", "correction-in-list.html");
const tools = process.env.DESIGN_SCORE_TOOLS || join(homedir(), ".claude", "skills", "design-rounds", "score");
const web = await import(pathToFileURL(join(tools, "capture-web.mjs")).href);

const width = 1120;
const pictures = [
  { name: "row", frame: "f1", slot: "rowslot" },
  { name: "foot", frame: "f3", slot: "footslot" },
];

const playwright = web.loadPlaywright(web.findPlaywright({ repo }));
const browser = await web.launchChrome(playwright, undefined, web.LAUNCH_ARGS);
try {
  const source = await browser.newPage({ viewport: { width: 1280, height: 900 } });
  await source.goto(pathToFileURL(design).href);
  for (const picture of pictures) {
    const doc = await source.evaluate((id) => window.designFrameDocument(id), picture.frame);
    const page = await browser.newPage({ viewport: { width, height: 900 } });
    await page.setContent(doc, { waitUntil: "load" });
    await web.settle(page, width);
    const measured = await page.evaluate((slotID) => {
      const boxOf = (element) => {
        const box = element.getBoundingClientRect();
        return [box.x + window.scrollX, box.y + window.scrollY, box.width, box.height];
      };
      const slot = document.getElementById(slotID);
      const drawn = slot && slot.firstElementChild;
      if (!drawn) return null;
      const win = slot.closest(".win");
      if (!win) return null;
      const at = {
        slot: boxOf(drawn).map(Math.round),
        exact: boxOf(drawn),
        window: boxOf(win).map(Math.round),
        corner: getComputedStyle(win).borderTopLeftRadius,
      };
      drawn.style.visibility = "hidden";
      return at;
    }, picture.slot);
    if (!measured) {
      throw new Error(`frame ${picture.frame} draws nothing in #${picture.slot} inside a .win, so there is no slot to measure`);
    }
    const radius = windowCorner(measured.corner, `frame ${picture.frame}'s window`);
    await web.settle(page, width);
    const png = `${picture.name}-chrome.png`;
    writeFileSync(join(here, png),
      await page.screenshot({ fullPage: true, animations: "disabled", caret: "hide" }));
    const built = {
      chrome: {
        captured: png,
        from: `frame ${picture.frame} of docs/design/settled/correction-in-list.html, drawn by chrome-picture.mjs at ${width} wide with what #${picture.slot} holds hidden; its box measured ${JSON.stringify(measured.exact)}, rounded to whole pixels`,
        slot: measured.slot,
        window: measured.window,
        windowRadius: radius,
        width,
      },
      fixture: "fixture.json",
    };
    writeFileSync(join(here, `built-${picture.name}.json`), JSON.stringify(built, null, 2) + "\n");
    console.log(`${png} written; the slot is ${JSON.stringify(measured.exact)} in the window ${JSON.stringify(measured.window)}`);
    await page.close();
  }
} finally {
  await browser.close();
}
