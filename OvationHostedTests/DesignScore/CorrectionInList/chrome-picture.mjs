// Draws the two pictures the built side of the correction in the list design score is
// framed in.
//
//     node OvationHostedTests/DesignScore/CorrectionInList/chrome-picture.mjs
//
// This design's chromes are captured pages (list-chrome.html and foot-chrome.html,
// the invoice list's own screen), and a SwiftUI snapshot can only draw a picture's
// chrome. So the settled file's own frames are drawn here, by the same Chromium the
// score's design side uses: f1 for the row chrome and f3 for the foot chrome, each
// with what the round drew in its slot hidden, and that picture is what the snapshot
// draws around the real row or foot line.
//
// THE SLOT IS HIDDEN, NOT EMPTIED. Each slot is `display: contents`, so emptying it
// would close the gap and move every row below it up into the slot. Hiding what the
// round drew keeps its box, and that box, measured before it is hidden, is the slot.
// The window is the mock window's own box and corner.
//
// Run it again whenever docs/design/settled/correction-in-list.html is settled again.
// It reads that file and writes row-chrome.png, foot-chrome.png, built-row.json and
// built-foot.json in this folder, nothing else.
import { writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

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
        radius: parseFloat(getComputedStyle(win).borderTopLeftRadius) || 0,
      };
      drawn.style.visibility = "hidden";
      return at;
    }, picture.slot);
    if (!measured) {
      throw new Error(`frame ${picture.frame} draws nothing in #${picture.slot} inside a .win, so there is no slot to measure`);
    }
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
        windowRadius: measured.radius,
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
