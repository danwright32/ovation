import { writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { windowCorner } from "../ChromePicture/window-corner.mjs";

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
      corner: getComputedStyle(win).borderTopLeftRadius,
      list: boxOf(list).slice(0, 2).map(Math.round),
    };
    main.replaceChildren();
    return at;
  });
  if (!measured) throw new Error("the frame draws no #mainslot inside a .win holding the empty client list, so there is nothing to measure");
  const radius = windowCorner(measured.corner);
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
      windowRadius: radius,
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
