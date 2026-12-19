// Draws the picture the built side of the empty pickers design score is framed in.
//
//     node OvationHostedTests/DesignScore/EmptyPickers/chrome-picture.mjs
//
// WHY THERE IS A PICTURE AT ALL. This design's chrome is a captured page
// (invoice-chrome.html, the settled invoice window), and a SwiftUI snapshot can
// only draw a picture's chrome. So the settled file's own first frame is drawn here,
// by the same Chromium with the same rasterization the score's design side uses,
// with the window's main area emptied, and that picture is what the snapshot draws
// around the real invoice screen. Outside the main area the two sides are then the
// same pixels, and the score measures what the round decided.
//
// THE SLOT, THE WINDOW AND THE LIST ARE MEASURED, NOT TYPED. The slot is the box of
// #mainslot, the invoice screen below the title bar and beside the rail. The window
// is the mock window's own box and corner. The list is the top left corner of the
// open client list, where the design hangs it under Choose: in the app the list is
// a popover, a window of its own that macOS places, so the built side hangs it at
// the design's corner rather than guessing where macOS would. All three are read
// from the drawn frame before the slot is emptied and written into built.json.
//
// Run it again whenever docs/design/settled/empty-pickers.html is settled again.
// It reads that file and writes chrome.png and built.json in this folder, nothing
// else.
import { writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repo = resolve(here, "..", "..", "..");
const design = join(repo, "docs", "design", "settled", "empty-pickers.html");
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
    if (!main) return null;
    const win = main.closest(".win");
    const list = main.querySelector(".emptylist");
    if (!win || !list) return null;
    const at = {
      slot: boxOf(main),
      window: boxOf(win),
      radius: parseFloat(getComputedStyle(win).borderTopLeftRadius) || 0,
      list: boxOf(list).slice(0, 2).map(Math.round),
    };
    main.replaceChildren();
    return at;
  });
  if (!measured) throw new Error("the frame draws no #mainslot inside a .win holding the empty client list, so there is nothing to measure");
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
      from: `frame ${frame} of docs/design/settled/empty-pickers.html, drawn by chrome-picture.mjs at ${width} wide with the window's main area emptied`,
      slot: measured.slot,
      window: measured.window,
      windowRadius: measured.radius,
      width,
    },
    list: measured.list,
    fixture: "fixture.json",
  };
  writeFileSync(join(here, "built.json"), JSON.stringify(built, null, 2) + "\n");
  console.log(`chrome.png and built.json written; the slot is ${JSON.stringify(measured.slot)}, the list hangs at ${JSON.stringify(measured.list)}`);
} finally {
  await browser.close();
}
