import { writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repo = resolve(here, "..", "..", "..");
const design = join(repo, "docs", "design", "settled", "correction-referral-credit.html");
const tools = process.env.DESIGN_SCORE_TOOLS || join(homedir(), ".claude", "skills", "design-rounds", "score");
const web = await import(pathToFileURL(join(tools, "capture-web.mjs")).href);

const width = 1112;
const pictures = [
  { frame: "f1", slot: "reviewslot", emptiesMain: true },
  { frame: "f2", slot: "mainslot", emptiesMain: false },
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
    const measured = await page.evaluate(({ slotID, emptiesMain }) => {
      const boxOf = (element) => {
        const box = element.getBoundingClientRect();
        return [box.x + window.scrollX, box.y + window.scrollY, box.width, box.height];
      };
      const slot = document.getElementById(slotID);
      if (!slot || !slot.firstElementChild) return null;
      const win = slot.closest(".win") || document.querySelector(".win");
      const main = win && win.querySelector(".main");
      if (!win || (emptiesMain && !main)) return null;
      const at = {
        slot: emptiesMain ? boxOf(main) : boxOf(slot),
        window: boxOf(win),
        radius: parseFloat(getComputedStyle(win).borderTopLeftRadius),
      };
      slot.replaceChildren();
      if (emptiesMain) main.replaceChildren();
      return at;
    }, { slotID: picture.slot, emptiesMain: picture.emptiesMain });
    if (!measured) {
      throw new Error(`frame ${picture.frame} draws nothing in #${picture.slot}, or no .win holds it, or no .main to empty, so there is no slot to measure`);
    }
    if (!Number.isInteger(measured.radius)) {
      throw new Error(`frame ${picture.frame}'s window corner radius reads ${measured.radius}, not a whole number of pixels a picture can name`);
    }
    for (const [name, box] of [["slot", measured.slot], ["window", measured.window]]) {
      if (box.some((n) => !Number.isInteger(n))) {
        throw new Error(`frame ${picture.frame}'s ${name} box ${JSON.stringify(box)} is not on whole pixels, so a picture cannot name it`);
      }
    }
    await web.settle(page, width);
    const png = `chrome-${picture.frame}.png`;
    writeFileSync(join(here, png),
      await page.screenshot({ fullPage: true, animations: "disabled", caret: "hide" }));
    const built = {
      chrome: {
        captured: png,
        from: `frame ${picture.frame} of docs/design/settled/correction-referral-credit.html, drawn by chrome-picture.mjs at ${width} wide with #${picture.slot}${picture.emptiesMain ? " and the window's main area" : ""} emptied`,
        slot: measured.slot,
        window: measured.window,
        windowRadius: measured.radius,
        width,
      },
      fixture: "fixture.json",
    };
    writeFileSync(join(here, `built-${picture.frame}.json`), JSON.stringify(built, null, 2) + "\n");
    console.log(`${png} written; the slot is ${JSON.stringify(measured.slot)} in the window ${JSON.stringify(measured.window)}`);
    await page.close();
  }
} finally {
  await browser.close();
}
