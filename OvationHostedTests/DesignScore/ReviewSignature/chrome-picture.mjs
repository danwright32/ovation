// Draws the pictures the built side of the review signature design score is framed in.
//
//     node OvationHostedTests/DesignScore/ReviewSignature/chrome-picture.mjs
//
// WHY THERE IS A PICTURE AT ALL. This design's chrome is a captured page
// (chrome.html, the settled review and send sheet), and a SwiftUI snapshot can only
// draw a picture's chrome. So each frame of the settled file is drawn here, by the
// same Chromium with the same rasterization the score's design side uses, with the
// round's slot hidden, and that picture is what the snapshot draws around the real
// message field. Outside the slot the two sides are then the same pixels, and the
// score measures what the round decided.
//
// ONE PICTURE A FRAME. The round's builder greys the sheet's Send in the loading and
// the did not load frames, and each state's signature is a different height, so the
// chrome and the slot differ from frame to frame. One picture for all three would
// score a frame against another frame's Send.
//
// THE SLOT IS HIDDEN, NOT EMPTIED. An emptied slot would collapse and the sheet
// under it would move up, so the picture would not be the frame's chrome any more.
// Hidden, it keeps its room and shows what is behind it.
//
// THE SLOT IS MEASURED, NOT TYPED: the box of #msgslot, read from the drawn frame
// and written into built-<frame>.json beside its picture, with `field`, the box of
// the one thing the round's builder draws in it. The slot keeps room under the
// field that belongs to the sheet, so the snapshot draws the message field in
// `field` and not over the whole slot. The sheet's layout puts both on part
// pixels, where the browser paints a box's edges on the nearest whole ones, so
// each box is written as the whole pixels it is painted on.
//
// THE MARK IS THE DESIGN'S OWN DRAWING. A signature's mark is a picture Gmail
// serves, and the design stands words in for it. mark.png is those words as the
// first frame draws them, cut out before the slot is hidden, and it is the picture
// the snapshot's signature holds. So the score measures where the build puts a
// signature's picture and how large, not whose artwork it is.
//
// Run it again whenever docs/design/settled/review-signature.html is settled again.
// It reads that file and writes chrome-<frame>.png, built-<frame>.json and mark.png
// in this folder, nothing else.
import { readFileSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repo = resolve(here, "..", "..", "..");
const design = join(repo, "docs", "design", "settled", "review-signature.html");
const tools = process.env.DESIGN_SCORE_TOOLS || join(homedir(), ".claude", "skills", "design-rounds", "score");
const web = await import(pathToFileURL(join(tools, "capture-web.mjs")).href);

const settled = JSON.parse(readFileSync(join(here, "settled.json"), "utf8"));
const slotNamed = settled.chrome.slot;

const playwright = web.loadPlaywright(web.findPlaywright({ repo }));
const browser = await web.launchChrome(playwright, undefined, web.LAUNCH_ARGS);
try {
  const source = await browser.newPage({ viewport: { width: 1280, height: 900 } });
  await source.goto(pathToFileURL(design).href);
  for (const frame of settled.frames) {
    const width = frame.width;
    const doc = await source.evaluate((id) => window.designFrameDocument(id), frame.id);
    const page = await browser.newPage({ viewport: { width, height: 900 } });
    await page.setContent(doc, { waitUntil: "load" });
    await web.settle(page, width);
    const mark = await page.evaluate(() => {
      const drawn = document.querySelector(".sigmark");
      if (!drawn || !drawn.lastElementChild) return null;
      const box = drawn.getBoundingClientRect();
      const x = Math.floor(box.x + window.scrollX);
      const y = Math.floor(box.y + window.scrollY);
      const right = drawn.lastElementChild.getBoundingClientRect().right + window.scrollX;
      return { x, y, width: Math.ceil(right) - x, height: Math.ceil(box.bottom + window.scrollY) - y };
    });
    if (mark) {
      writeFileSync(join(here, "mark.png"),
        await page.screenshot({ clip: mark, fullPage: true, animations: "disabled", caret: "hide" }));
      console.log(`mark.png written from frame ${frame.id}, ${mark.width} by ${mark.height}`);
    }
    const measured = await page.evaluate((selector) => {
      const painted = (element) => {
        const box = element.getBoundingClientRect();
        const left = Math.round(box.left + window.scrollX);
        const top = Math.round(box.top + window.scrollY);
        return [left, top, Math.round(box.right + window.scrollX) - left, Math.round(box.bottom + window.scrollY) - top];
      };
      const main = document.querySelector(selector);
      if (!main || main.childElementCount !== 1) return null;
      const at = { slot: painted(main), field: painted(main.firstElementChild) };
      main.style.visibility = "hidden";
      return at;
    }, slotNamed);
    if (!measured) throw new Error(`frame ${frame.id} draws no ${slotNamed} holding one thing, so there is no slot to measure`);
    const { slot, field } = measured;
    await web.settle(page, width);
    writeFileSync(join(here, `chrome-${frame.id}.png`),
      await page.screenshot({ fullPage: true, animations: "disabled", caret: "hide" }));
    const built = {
      chrome: {
        captured: `chrome-${frame.id}.png`,
        from: `frame ${frame.id} of docs/design/settled/review-signature.html, drawn by chrome-picture.mjs at ${width} wide with ${slotNamed} hidden`,
        slot,
        field,
        width,
      },
      fixture: settled.fixture,
    };
    writeFileSync(join(here, `built-${frame.id}.json`), JSON.stringify(built, null, 2) + "\n");
    console.log(`chrome-${frame.id}.png and built-${frame.id}.json written; the slot is ${JSON.stringify(slot)} and the field in it ${JSON.stringify(field)}`);
    await page.close();
  }
} finally {
  await browser.close();
}
