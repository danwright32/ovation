// Draws the pictures the built side of the past addresses design score is framed in.
//
//     node OvationHostedTests/DesignScore/ClientPastAddresses/chrome-picture.mjs
//
// WHY THERE IS A PICTURE AT ALL. This design's chrome is a captured page
// (chrome.html, the Clients screen with Drayton open), and a SwiftUI snapshot can
// only draw a picture's chrome. So each frame of the settled file is drawn here, by
// the same Chromium with the same rasterization the score's design side uses, with
// the round's Used before fact hidden, and that picture is what the snapshot draws
// around the app's own fact. Outside the slot the two sides are then the same
// pixels, and the score measures what the round decided: the fact.
//
// ONE PICTURE A FRAME. The second frame's line asks the question, so its fact is a
// different height and the facts under it sit lower; one picture for both would
// score a frame against the other's chrome.
//
// THE FACT IS HIDDEN, NOT REMOVED, so nothing around it moves.
//
// THE SLOT IS MEASURED, NOT TYPED: the box of .pastfact, read from the drawn frame
// and written into built-<frame>.json beside its picture, each edge on the whole
// pixel the browser paints it on.
//
// Run it again whenever docs/design/settled/client-past-addresses.html is settled
// again. It reads that file and writes chrome-<frame>.png and built-<frame>.json in
// this folder, nothing else.
import { readFileSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repo = resolve(here, "..", "..", "..");
const design = join(repo, "docs", "design", "settled", "client-past-addresses.html");
const tools = process.env.DESIGN_SCORE_TOOLS || join(homedir(), ".claude", "skills", "design-rounds", "score");
const web = await import(pathToFileURL(join(tools, "capture-web.mjs")).href);

const settled = JSON.parse(readFileSync(join(here, "settled.json"), "utf8"));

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
    const slot = await page.evaluate(() => {
      const fact = document.querySelector(".pastfact");
      if (!fact || !fact.querySelector(".pastline")) return null;
      const box = fact.getBoundingClientRect();
      const left = Math.round(box.left + window.scrollX);
      const top = Math.round(box.top + window.scrollY);
      const at = [left, top, Math.round(box.right + window.scrollX) - left,
        Math.round(box.bottom + window.scrollY) - top];
      fact.style.visibility = "hidden";
      return at;
    });
    if (!slot) throw new Error(`frame ${frame.id} draws no .pastfact with a line, so there is no slot to measure`);
    await web.settle(page, width);
    writeFileSync(join(here, `chrome-${frame.id}.png`),
      await page.screenshot({ fullPage: true, animations: "disabled", caret: "hide" }));
    const built = {
      chrome: {
        captured: `chrome-${frame.id}.png`,
        from: `frame ${frame.id} of docs/design/settled/client-past-addresses.html, drawn by chrome-picture.mjs at ${width} wide with .pastfact hidden`,
        slot,
        width,
      },
      fixture: settled.fixture,
    };
    writeFileSync(join(here, `built-${frame.id}.json`), JSON.stringify(built, null, 2) + "\n");
    console.log(`chrome-${frame.id}.png and built-${frame.id}.json written; the slot is ${JSON.stringify(slot)}`);
    await page.close();
  }
} finally {
  await browser.close();
}
