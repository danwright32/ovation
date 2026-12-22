// Draws the pictures the built side of the invoice nothing due design score is framed in.
//
//     node OvationHostedTests/DesignScore/InvoiceNothingDue/chrome-picture.mjs
//
// WHY THERE ARE PICTURES AT ALL. This design's chromes are captured pages (pdf-chrome.html,
// the settled invoice page with its amount due box emptied, and below-chrome.html, a page
// whose total is below zero with its money block emptied), and a SwiftUI snapshot can only
// draw a picture's chrome. So each settled frame is drawn here, by the same Chromium with
// the same rasterization the score's design side uses, with its slot hidden, and that
// picture is what the snapshot draws around the app's own page.
//
// THE SLOT IS MEASURED, NOT TYPED: the box of the slot, read from the drawn frame, and
// written into the built spec beside the picture.
//
// WHAT THE SLOT HOLDS IS HIDDEN, NEVER REMOVED: the money block sets the height of the page
// below it, and removing its rows pulled the foot up into the box the app's page is cut
// into, so the built side drew the foot twice (ovation#1102).
//
// Run it again whenever docs/design/settled/invoice-nothing-due.html is settled again. It
// reads that file and writes chrome.png, built.json, below-chrome.png and built-below.json
// in this folder, nothing else.
import { writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repo = resolve(here, "..", "..", "..");
const design = join(repo, "docs", "design", "settled", "invoice-nothing-due.html");
const tools = process.env.DESIGN_SCORE_TOOLS || join(homedir(), ".claude", "skills", "design-rounds", "score");
const web = await import(pathToFileURL(join(tools, "capture-web.mjs")).href);

const width = 816;
const pictures = [
  { frame: "f1", slot: "dueslot", png: "chrome.png", spec: "built.json", emptied: "the amount due box" },
  { frame: "f2", slot: "moneyslot", png: "below-chrome.png", spec: "built-below.json", emptied: "the money block" },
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
    const slot = await page.evaluate((id) => {
      const box = document.getElementById(id);
      if (!box) return null;
      // The box is as wide as the design's own words, so it falls between pixels, and the
      // app's words are not drawn to the same width: a slot cut to it clipped the app's
      // dollar sign. So it is taken out to whole pixels and 8 more each way, which are bare
      // page on both sides once it is hidden.
      const pad = 8;
      const at = box.getBoundingClientRect();
      const x = Math.floor(at.x + window.scrollX) - pad, y = Math.floor(at.y + window.scrollY) - pad;
      const measured = [x, y, Math.ceil(at.right + window.scrollX) + pad - x, Math.ceil(at.bottom + window.scrollY) + pad - y];
      for (const drawn of box.children) drawn.style.visibility = "hidden";
      return measured;
    }, picture.slot);
    if (!slot) throw new Error(`frame ${picture.frame} draws no #${picture.slot}, so there is no slot to measure`);
    await web.settle(page, width);
    writeFileSync(join(here, picture.png),
      await page.screenshot({ fullPage: true, animations: "disabled", caret: "hide" }));
    const built = {
      chrome: {
        captured: picture.png,
        from: `frame ${picture.frame} of docs/design/settled/invoice-nothing-due.html, drawn by chrome-picture.mjs at ${width} wide with ${picture.emptied} hidden`,
        slot,
        width,
      },
      fixture: "fixture.json",
    };
    writeFileSync(join(here, picture.spec), JSON.stringify(built, null, 2) + "\n");
    console.log(`${picture.png} and ${picture.spec} written; the slot is ${JSON.stringify(slot)}`);
    await page.close();
  }
} finally {
  await browser.close();
}
