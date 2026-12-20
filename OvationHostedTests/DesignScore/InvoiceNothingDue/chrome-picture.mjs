// Draws the picture the built side of the invoice nothing due design score is framed in.
//
//     node OvationHostedTests/DesignScore/InvoiceNothingDue/chrome-picture.mjs
//
// WHY THERE IS A PICTURE AT ALL. This design's chrome is a captured page (pdf-chrome.html,
// the settled invoice page with its amount due box emptied), and a SwiftUI snapshot can
// only draw a picture's chrome. So the settled file's own frame is drawn here, by the same
// Chromium with the same rasterization the score's design side uses, with the amount due
// box emptied, and that picture is what the snapshot draws around the app's own page.
//
// THE SLOT IS MEASURED, NOT TYPED: the box of #dueslot, read from the drawn frame before it
// is emptied, and written into built.json beside the picture.
//
// Run it again whenever docs/design/settled/invoice-nothing-due.html is settled again. It
// reads that file and writes chrome.png and built.json in this folder, nothing else.
import { writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repo = resolve(here, "..", "..", "..");
const design = join(repo, "docs", "design", "settled", "invoice-nothing-due.html");
const tools = process.env.DESIGN_SCORE_TOOLS || join(homedir(), ".claude", "skills", "design-rounds", "score");
const web = await import(pathToFileURL(join(tools, "capture-web.mjs")).href);

const frame = "f1";
const width = 816;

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
    const due = document.getElementById("dueslot");
    if (!due) return null;
    // The box is as wide as the design's own words, so it falls between pixels, and the
    // app's words are not drawn to the same width: a slot cut to it clipped the app's
    // dollar sign. So it is taken out to whole pixels and 8 more each way, which are bare
    // page on both sides once it is emptied.
    const pad = 8;
    const box = due.getBoundingClientRect();
    const x = Math.floor(box.x + window.scrollX) - pad, y = Math.floor(box.y + window.scrollY) - pad;
    const at = [x, y, Math.ceil(box.right + window.scrollX) + pad - x, Math.ceil(box.bottom + window.scrollY) + pad - y];
    due.replaceChildren();
    return at;
  });
  if (!slot) throw new Error("the frame draws no #dueslot, so there is no slot to measure");
  await web.settle(page, width);
  writeFileSync(join(here, "chrome.png"),
    await page.screenshot({ fullPage: true, animations: "disabled", caret: "hide" }));
  const built = {
    chrome: {
      captured: "chrome.png",
      from: `frame ${frame} of docs/design/settled/invoice-nothing-due.html, drawn by chrome-picture.mjs at ${width} wide with the amount due box emptied`,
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
