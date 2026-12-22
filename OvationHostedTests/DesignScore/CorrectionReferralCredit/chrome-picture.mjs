// Draws the two pictures the built side of the referral credit correction design score
// is framed in.
//
//     node OvationHostedTests/DesignScore/CorrectionReferralCredit/chrome-picture.mjs
//
// This design's chromes are captured pages (sheet-chrome.html, the settled review and
// send sheet's window, and invoice-chrome.html, the settled invoice window), and a
// SwiftUI snapshot can only draw a picture's chrome. So the settled file's own frames
// are drawn here, by the same Chromium the score's design side uses: f1 for the sheet
// chrome and f2 for the invoice chrome, each with what the round drew in its slot
// emptied, and that picture is what the snapshot draws around the app's own sheet or
// screen.
//
// THE SHEET'S SLOT IS THE WHOLE WINDOW. The round's root holds the scrim and the sheet,
// which place themselves against the window, as the app floats its review sheet over
// the whole window. So with #reviewslot emptied the slot is the mock window's box.
// The invoice's slot is #mainslot, below the title bar and beside the rail, measured
// before it is emptied. Both windows are the mock window's own box and corner.
//
// Run it again whenever docs/design/settled/correction-referral-credit.html is settled
// again. It reads that file and writes chrome-f1.png, chrome-f2.png, built-f1.json and
// built-f2.json in this folder, nothing else.
import { writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repo = resolve(here, "..", "..", "..");
const design = join(repo, "docs", "design", "settled", "correction-referral-credit.html");
const tools = process.env.DESIGN_SCORE_TOOLS || join(homedir(), ".claude", "skills", "design-rounds", "score");
const web = await import(pathToFileURL(join(tools, "capture-web.mjs")).href);

const width = 1112;
const pictures = [
  { frame: "f1", slot: "reviewslot", wholeWindow: true },
  { frame: "f2", slot: "mainslot", wholeWindow: false },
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
    const measured = await page.evaluate(({ slotID, wholeWindow }) => {
      const boxOf = (element) => {
        const box = element.getBoundingClientRect();
        return [box.x + window.scrollX, box.y + window.scrollY, box.width, box.height];
      };
      const slot = document.getElementById(slotID);
      if (!slot || !slot.firstElementChild) return null;
      const win = slot.closest(".win") || document.querySelector(".win");
      if (!win) return null;
      const at = {
        slot: wholeWindow ? boxOf(win) : boxOf(slot),
        window: boxOf(win),
        radius: parseFloat(getComputedStyle(win).borderTopLeftRadius) || 0,
      };
      slot.replaceChildren();
      return at;
    }, { slotID: picture.slot, wholeWindow: picture.wholeWindow });
    if (!measured) {
      throw new Error(`frame ${picture.frame} draws nothing in #${picture.slot}, or no .win holds it, so there is no slot to measure`);
    }
    for (const [name, box] of [["slot", measured.slot], ["window", measured.window]]) {
      if (box.some((n) => !Number.isInteger(n))) {
        throw new Error(`frame ${picture.frame}'s ${name} box ${JSON.stringify(box)} is not on whole pixels, so a picture cannot name it`);
      }
    }
    await web.settle(page, width);
    const png = `chrome-${picture.frame}.png`;
    writeFileSync(join(here, png),
      await page.screenshot({ fullPage: true, animations: "disabled", caret: "hide" }));
    const built = {
      chrome: {
        captured: png,
        from: `frame ${picture.frame} of docs/design/settled/correction-referral-credit.html, drawn by chrome-picture.mjs at ${width} wide with #${picture.slot} emptied`,
        slot: measured.slot,
        window: measured.window,
        windowRadius: measured.radius,
        width,
      },
      fixture: "fixture.json",
    };
    writeFileSync(join(here, `built-${picture.frame}.json`), JSON.stringify(built, null, 2) + "\n");
    console.log(`${png} written; the slot is ${JSON.stringify(measured.slot)} in the window ${JSON.stringify(measured.window)}`);
    await page.close();
  }
} finally {
  await browser.close();
}
