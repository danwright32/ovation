// Draws the picture the built side of the sent invoice actions design score is framed in.
//
//     node OvationHostedTests/DesignScore/SentInvoiceActions/chrome-picture.mjs
//
// WHY THERE IS A PICTURE AT ALL. This design's chrome is a captured page, the settled
// invoice window edit and resend captured, and a SwiftUI snapshot can only draw a
// picture's chrome. So the settled file's own frame is drawn here, by the same Chromium
// with the same rasterization the score's design side uses, with the window's main area
// emptied, and that picture is what the snapshot draws around the real invoice screen.
// Outside the main area the two sides are then the same pixels, and the score measures
// what the round decided.
//
// THE SLOT AND THE WINDOW ARE MEASURED, NOT TYPED. The slot is the box of #mainslot, the
// invoice screen below the title bar and beside the rail, read from the drawn frame
// before it is emptied. The window is the mock window's own box and corner. Both are
// written into built.json beside the picture.
//
// Run it again whenever docs/design/settled/sent-invoice-actions.html is settled again.
// It reads that file and writes chrome.png and built.json in this folder, nothing else.
import { writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repo = resolve(here, "..", "..", "..");
const design = join(repo, "docs", "design", "settled", "sent-invoice-actions.html");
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
  const measured = await page.evaluate(() => {
    const boxOf = (element) => {
      const box = element.getBoundingClientRect();
      return [box.x + window.scrollX, box.y + window.scrollY, box.width, box.height];
    };
    const main = document.getElementById("mainslot");
    if (!main || !main.firstElementChild) return null;
    const win = main.closest(".win");
    if (!win) return null;
    const at = {
      slot: boxOf(main),
      window: boxOf(win),
      radius: parseFloat(getComputedStyle(win).borderTopLeftRadius) || 0,
    };
    main.replaceChildren();
    return at;
  });
  if (!measured) throw new Error("the frame draws nothing in #mainslot, or no .win holds it, so there is no slot to measure");
  for (const [name, box] of [["slot", measured.slot], ["window", measured.window]]) {
    if (box.some((n) => !Number.isInteger(n))) {
      throw new Error(`the ${name}'s box ${JSON.stringify(box)} is not on whole pixels, so a picture cannot name it`);
    }
  }
  await web.settle(page, width);
  writeFileSync(join(here, "chrome.png"),
    await page.screenshot({ fullPage: true, animations: "disabled", caret: "hide" }));
  const built = {
    chrome: {
      captured: "chrome.png",
      from: `frame ${frame} of docs/design/settled/sent-invoice-actions.html, drawn by chrome-picture.mjs at ${width} wide with the window's main area emptied`,
      slot: measured.slot,
      window: measured.window,
      windowRadius: measured.radius,
      width,
    },
    fixture: "fixture.json",
  };
  writeFileSync(join(here, "built.json"), JSON.stringify(built, null, 2) + "\n");
  console.log(`chrome.png and built.json written; the slot is ${JSON.stringify(measured.slot)} in the window ${JSON.stringify(measured.window)}`);
} finally {
  await browser.close();
}
