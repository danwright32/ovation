// Draws the picture the built side of the client history design score is framed in.
//
//     node OvationHostedTests/DesignScore/ClientHistory/chrome-picture.mjs
//
// WHY THERE IS A PICTURE AT ALL. This design's chrome is a captured page
// (chrome.html, the Clients screen with a client open), and a SwiftUI snapshot can
// only draw a picture's chrome. So the settled file's own frame is drawn here, by
// the same Chromium with the same rasterization the score's design side uses, with
// the round's invoice rows hidden, and that picture is what the snapshot draws
// around the real rows. Outside the slot the two sides are then the same pixels,
// and the score measures what the round decided: the rows.
//
// THE ROWS ARE HIDDEN, NOT REMOVED, so nothing around them moves and the picture
// is the frame with one thing taken out of it.
//
// THE SLOT IS MEASURED, NOT TYPED. It is the box the frame's rows are drawn in,
// read from the drawn frame before they are hidden, and written into built.json
// beside the picture, so the snapshot draws the app's rows where the design draws
// its own.
//
// ITS EDGES ARE ROUNDED TO THE NEAREST WHOLE PIXEL, because a picture's slot names
// whole pixels and this one does not start on one: the heading above the rows is
// a fraction of a pixel tall. The nearest edge moves the rows by less than half a
// pixel, and the measured box is written beside the rounded one so the difference
// can be read. A box that moved an edge by half a pixel or more is refused.
//
// Run it again whenever docs/design/settled/client-history.html is settled again.
// It reads that file and writes chrome.png and built.json in this folder, nothing
// else.
import { writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repo = resolve(here, "..", "..", "..");
const design = join(repo, "docs", "design", "settled", "client-history.html");
const tools = process.env.DESIGN_SCORE_TOOLS || join(homedir(), ".claude", "skills", "design-rounds", "score");
const web = await import(pathToFileURL(join(tools, "capture-web.mjs")).href);

const frame = "f1";
const width = 1168;

const playwright = web.loadPlaywright(web.findPlaywright({ repo }));
const browser = await web.launchChrome(playwright, undefined, web.LAUNCH_ARGS);
try {
  const source = await browser.newPage({ viewport: { width: 1280, height: 900 } });
  await source.goto(pathToFileURL(design).href);
  const doc = await source.evaluate((id) => window.designFrameDocument(id), frame);
  const page = await browser.newPage({ viewport: { width, height: 900 } });
  await page.setContent(doc, { waitUntil: "load" });
  await web.settle(page, width);
  const measured = await page.evaluate(() => {
    const slot = document.getElementById("ivslot");
    if (!slot || !slot.querySelector(".drow")) return null;
    const box = slot.getBoundingClientRect();
    const at = [box.x + window.scrollX, box.y + window.scrollY, box.width, box.height];
    slot.style.visibility = "hidden";
    return at;
  });
  if (!measured) throw new Error("the frame draws no invoice rows in #ivslot, so there is no slot to measure");
  const left = Math.round(measured[0]);
  const top = Math.round(measured[1]);
  const right = Math.round(measured[0] + measured[2]);
  const bottom = Math.round(measured[1] + measured[3]);
  const slot = [left, top, right - left, bottom - top];
  const moved = Math.max(
    Math.abs(left - measured[0]), Math.abs(top - measured[1]),
    Math.abs(right - (measured[0] + measured[2])), Math.abs(bottom - (measured[1] + measured[3])));
  if (!(moved < 0.5)) {
    throw new Error(`the rows' box ${JSON.stringify(measured)} is half a pixel or more from any whole pixel box, so a picture slot cannot name it`);
  }
  await web.settle(page, width);
  writeFileSync(join(here, "chrome.png"),
    await page.screenshot({ fullPage: true, animations: "disabled", caret: "hide" }));
  const built = {
    chrome: {
      captured: "chrome.png",
      from: `frame ${frame} of docs/design/settled/client-history.html, drawn by chrome-picture.mjs at ${width} wide with the round's invoice rows hidden`,
      slot,
      slotMeasured: measured,
      width,
    },
    fixture: "fixture.json",
  };
  writeFileSync(join(here, "built.json"), JSON.stringify(built, null, 2) + "\n");
  console.log(`chrome.png and built.json written; the slot is ${JSON.stringify(slot)}, measured as ${JSON.stringify(measured)}`);
} finally {
  await browser.close();
}
