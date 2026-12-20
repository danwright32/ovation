// Draws the picture the built side of the delete test invoice panel's design score is framed in.
//
//     node OvationHostedTests/DesignScore/DeleteTestInvoice/chrome-picture.mjs
//
// WHY THERE IS A PICTURE AT ALL. This design's chrome is a captured page
// (chrome.html, the settled invoice window), and a SwiftUI snapshot can only draw a
// picture's chrome. So the settled file's own frame is drawn here, by the same
// Chromium with the same rasterization the score's design side uses, with the
// round's slot emptied, and that picture is what the snapshot draws around the real
// panel. Outside the slot the two sides are then the same pixels, and the score
// measures what the round decided: the veil and the panel.
//
// THE SLOT IS MEASURED, NOT TYPED. It is the box the design's veil covers, read
// from the drawn frame before the slot is emptied, and written into built.json
// beside the picture, so the snapshot dims and centers over exactly the area the
// design does.
//
// Run it again whenever docs/design/settled/delete-test-invoice.html is settled again. It reads
// that file and writes chrome.png and built.json in this folder, nothing else.
import { writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repo = resolve(here, "..", "..", "..");
const design = join(repo, "docs", "design", "settled", "delete-test-invoice.html");
const tools = process.env.DESIGN_SCORE_TOOLS || join(homedir(), ".claude", "skills", "design-rounds", "score");
const web = await import(pathToFileURL(join(tools, "capture-web.mjs")).href);

const frame = "f1";
const width = 1112;

const playwright = web.loadPlaywright(web.findPlaywright({ repo }));
const browser = await web.launchChrome(playwright, undefined, web.LAUNCH_ARGS);
try {
  const source = await browser.newPage({ viewport: { width: 1280, height: 900 } });
  await source.goto(pathToFileURL(design).href);
  const doc = await source.evaluate((id) => window.designFrameDocument(id), frame);
  const page = await browser.newPage({ viewport: { width, height: 900 } });
  await page.setContent(doc, { waitUntil: "load" });
  await web.settle(page, width);
  const slot = await page.evaluate(() => {
    const veil = document.querySelector("#askslot .newveil");
    if (!veil) return null;
    const box = veil.getBoundingClientRect();
    const at = [box.x + window.scrollX, box.y + window.scrollY, box.width, box.height];
    document.getElementById("askslot").replaceChildren();
    return at;
  });
  if (!slot) throw new Error("the frame draws no veil in #askslot, so there is no slot to measure");
  if (slot.some((n) => !Number.isInteger(n))) {
    throw new Error(`the veil's box ${JSON.stringify(slot)} is not on whole pixels, so a picture slot cannot name it`);
  }
  await web.settle(page, width);
  writeFileSync(join(here, "chrome.png"),
    await page.screenshot({ fullPage: true, animations: "disabled", caret: "hide" }));
  const built = {
    chrome: {
      captured: "chrome.png",
      from: `frame ${frame} of docs/design/settled/delete-test-invoice.html, drawn by chrome-picture.mjs at ${width} wide with the round's slot emptied`,
      slot,
      width,
    },
    fixture: "fixture.json",
  };
  writeFileSync(join(here, "built.json"), JSON.stringify(built, null, 2) + "\n");
  console.log(`chrome.png and built.json written; the slot is ${JSON.stringify(slot)}`);
} finally {
  await browser.close();
}
