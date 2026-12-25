import { writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { windowCorner } from "../ChromePicture/window-corner.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const repo = resolve(here, "..", "..", "..");
const settled = "docs/design/settled/lost-first-send.html";
const tools = process.env.DESIGN_SCORE_TOOLS || join(homedir(), ".claude", "skills", "design-rounds", "score");
const web = await import(pathToFileURL(join(tools, "capture-web.mjs")).href);

const pictures = [
  { name: "invoice", frame: "f1", width: 1112, slot: "#mainslot", hides: ["#mainslot > *"] },
  { name: "foot", frame: "f2", width: 1120, slot: ".lostsendfoot .fault", hides: [".lostsendfoot"], read: ".railpop" },
  { name: "row", frame: "f3", width: 1120, slot: ".row:has(#actslot)", hides: [".row:has(#actslot)"] },
];

const playwright = web.loadPlaywright(web.findPlaywright({ repo }));
const browser = await web.launchChrome(playwright, undefined, web.LAUNCH_ARGS);
try {
  const source = await browser.newPage({ viewport: { width: 1280, height: 900 } });
  await source.goto(pathToFileURL(join(repo, settled)).href);
  for (const picture of pictures) {
    const doc = await source.evaluate((id) => window.designFrameDocument(id), picture.frame);
    const page = await browser.newPage({ viewport: { width: picture.width, height: 900 } });
    await page.setContent(doc, { waitUntil: "load" });
    await web.settle(page, picture.width);
    const measured = await page.evaluate(({ slot, hides, read }) => {
      const boxOf = (element) => {
        const box = element.getBoundingClientRect();
        return [box.x + window.scrollX, box.y + window.scrollY, box.width, box.height];
      };
      const drawn = document.querySelector(slot);
      const win = drawn && drawn.closest(".win");
      if (!win) return null;
      const opened = read && document.querySelector(read);
      const at = {
        exact: boxOf(drawn),
        slot: boxOf(drawn).map(Math.round),
        window: boxOf(win).map(Math.round),
        corner: getComputedStyle(win).borderTopLeftRadius,
        ...(opened ? { read: boxOf(opened).map(Math.round) } : {}),
      };
      for (const hidden of hides) {
        document.querySelectorAll(hidden).forEach((element) => { element.style.visibility = "hidden"; });
      }
      return at;
    }, picture);
    if (!measured) {
      throw new Error(`frame ${picture.frame} draws nothing at ${picture.slot} inside a .win, so there is no slot to measure`);
    }
    const radius = windowCorner(measured.corner);
    await web.settle(page, picture.width);
    const png = `${picture.name}-chrome.png`;
    writeFileSync(join(here, png), await page.screenshot({ fullPage: true, animations: "disabled", caret: "hide" }));
    const built = {
      chrome: {
        captured: png,
        from: `frame ${picture.frame} of ${settled}, drawn by chrome-picture.mjs at ${picture.width} wide with what ${picture.slot} holds hidden; its box measured ${JSON.stringify(measured.exact)}, rounded to whole pixels`,
        slot: measured.slot,
        window: measured.window,
        windowRadius: radius,
        ...(measured.read ? { read: measured.read } : {}),
        width: picture.width,
      },
      fixture: "fixture.json",
    };
    writeFileSync(join(here, `built-${picture.name}.json`), JSON.stringify(built, null, 2) + "\n");
    console.log(`${png}: slot ${JSON.stringify(measured.exact)} window ${JSON.stringify(measured.window)} read ${JSON.stringify(measured.read)}`);
    await page.close();
  }
} finally {
  await browser.close();
}
