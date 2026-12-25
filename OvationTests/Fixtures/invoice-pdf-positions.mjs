import { createHash } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repo = resolve(here, "..", "..");
const design = join(repo, "docs", "design", "invoice-pdf.html");
const corrected = join(repo, "docs", "design", "settled", "edit-and-resend.html");
const tools = process.env.DESIGN_SCORE_TOOLS || join(homedir(), ".claude", "skills", "design-rounds", "score");
const web = await import(pathToFileURL(join(tools, "capture-web.mjs")).href);

const base = { number: "1131", issued: "March 6, 2027", due: "March 20, 2027", client: "Calder Street Theatre", exempt: false };
const shoot = (name, venue, date, hours, rate = 250) =>
  ({ kind: "Photography", shoot: name, venue, date, hours, rate, amount: Math.round(hours * rate * 100) / 100 });
const extra = (kind, amount) => ({ kind, amount });
const shoots = (count) => Array.from({ length: count }, (_, at) =>
  shoot(`Evening performance number ${at + 1}`, "Fairhaven Opera House", `March ${at + 1}, 2027`, 1.25));

const added = (most) => [
  { ...base, label: "Many shoots", lines: shoots(most) },
  {
    ...base, label: "Long names", client: "The Marrowbone Percussion Group Trust of Greater Fairhaven and Westfield",
    lines: [
      shoot("Spring Festival of New Percussion, Song and Dances, with the Marrowbone Junior Ensemble and Massed Choirs of Westfield, second night",
        "The Rothersay Memorial Concert Rooms and Annexe, Upper Gallery and Foyer, Westfield on the Water, North Side",
        "February 6, 2027", 2),
      extra("Rush turnaround", 150),
    ],
  },
  { ...base, label: "Below zero", credit: 500, lines: [shoot("Spring Recital", "Calder Street Theatre", "March 6, 2027", 1)] },
  {
    ...base, label: "Every element, part paid", discount: { percent: 10 }, credit: 250, paid: 100, paidOn: "February 12, 2027",
    lines: [shoot("Winter Gala Concert", "Westfield Hall", "December 5, 2026", 12.25, 1250), extra("Rush turnaround", 150), extra("Preview images", 75)],
  },
];
const correctedInput = {
  number: "1042", issued: "August 29, 2026", due: "September 12, 2026", client: "Cedar Hill Youth Orchestra", exempt: false,
  paid: 555.26, paidOn: "September 12, 2026",
  lines: [shoot("Side by Side concert", "Cedar Hill Arts Center", "August 29, 2026", 2), extra("Gallery prints", 60), extra("Album design", 75)],
};

function measure() {
  const page = document.querySelector(".page");
  const from = page.getBoundingClientRect();
  const lines = [];
  const words = document.createTreeWalker(page.querySelector(".pad"), NodeFilter.SHOW_TEXT);
  const ascents = new Map();
  const ascent = (element) => {
    const css = getComputedStyle(element);
    const key = `${css.fontFamily} ${css.fontWeight} ${css.fontSize} ${css.lineHeight}`;
    if (!ascents.has(key)) {
      const probe = document.createElement("div");
      for (const of of ["fontFamily", "fontWeight", "fontSize", "lineHeight"]) probe.style[of] = css[of];
      const mark = document.createElement("i");
      mark.style.cssText = "display: inline-block; width: 0; height: 0";
      probe.append("x", mark);
      page.append(probe);
      const text = document.createRange();
      text.selectNodeContents(probe.firstChild);
      ascents.set(key, mark.getBoundingClientRect().bottom - text.getBoundingClientRect().top);
      probe.remove();
    }
    return ascents.get(key);
  };
  for (let node = words.nextNode(); node; node = words.nextNode()) {
    const parent = node.parentElement;
    const css = getComputedStyle(parent);
    const right = Boolean(parent.closest(".due, .r, .num, .amt"));
    let line = null;
    for (let at = 0; at < node.data.length; at += 1) {
      const range = document.createRange();
      range.setStart(node, at);
      range.setEnd(node, at + 1);
      const box = range.getBoundingClientRect();
      if (!line || Math.abs(line.top - box.top) > 2) {
        line = { top: box.top, text: "", left: box.left - from.left, right: box.right - from.left };
        lines.push(line);
        line.baseline = Math.round(box.top - from.top + ascent(parent));
        line.size = parseFloat(css.fontSize);
        line.endsAt = right;
      }
      line.text += node.data[at];
      if (box.width) line.right = box.right - from.left;
    }
  }
  const rules = [];
  const rule = (element, side, up) => {
    const box = element.getBoundingClientRect();
    rules.push({ top: Math.round(box[side] - from.top - up), left: box.left - from.left, width: box.width });
  };
  rule(page.querySelector(".strip"), "top", 0);
  rule(page.querySelector(".strip"), "bottom", 1);
  for (const row of page.querySelectorAll("table.items tr")) rule(row, "bottom", 0.5);
  for (const row of page.querySelectorAll(".money .rule, .money .total")) rule(row, "top", 0);
  rule(page.querySelector(".foot"), "top", 0);
  const near = (value) => Math.round(value * 100) / 100;
  return {
    lines: lines.map((line) => ({
      text: line.text.trim(), size: line.size, baseline: line.baseline,
      [line.endsAt ? "right" : "left"]: near(line.endsAt ? line.right : line.left), width: near(line.right - line.left),
    })),
    rules: rules.map((drawn) => ({ top: drawn.top, left: near(drawn.left), width: near(drawn.width) })),
  };
}

const drawnBy = (path) =>
  createHash("sha256").update(readFileSync(path, "utf8").replace(/<section class="record">[\s\S]*?<\/section>/, "")).digest("hex");

const playwright = web.loadPlaywright(web.findPlaywright({ repo }));
const browser = await web.launchChrome(playwright, undefined, web.LAUNCH_ARGS);
try {
  const page = await browser.newPage({ viewport: { width: 900, height: 1400 } });
  await page.goto(pathToFileURL(design).href);
  await web.settle(page, 900);
  const longest = await page.evaluate(({ start, line }) => {
    const fits = (count) => {
      const lines = Array.from({ length: count }, (_, at) => ({ ...line, shoot: `Evening performance number ${at + 1}` }));
      const drawn = buildPage({ ...start, lines });
      hold.replaceChildren(drawn);
      return drawn.querySelector(".pad").getBoundingClientRect().height <= drawn.getBoundingClientRect().height;
    };
    let count = 1;
    while (fits(count + 1)) count += 1;
    return count;
  }, { start: base, line: shoots(1)[0] });
  const more = added(longest);
  await page.evaluate((cases) => { FIXTURES.push(...cases); }, more);
  const labels = await page.evaluate(() => FIXTURES.map((fixture) => fixture.label));
  const cases = [];
  for (const [at, label] of labels.entries()) {
    await page.evaluate((index) => { hold.replaceChildren(buildPage(FIXTURES[index])); }, at);
    await web.settle(page, 900);
    const { label: _, ...input } = more.find((one) => one.label === label) ?? {};
    cases.push({ label, ...(Object.keys(input).length ? { input } : {}), ...await page.evaluate(measure) });
  }
  await page.goto(pathToFileURL(corrected).href);
  const frame = await page.evaluate(() => window.designFrameDocument("f12"));
  await page.setContent(frame, { waitUntil: "load" });
  await web.settle(page, 900);
  cases.push({ label: "Corrected", input: correctedInput, correctedOn: "October 6, 2026", ...await page.evaluate(measure) });
  const row = (value) => JSON.stringify(value);
  const text = `{
  "about": "Where docs/design/invoice-pdf.html and frame f12 of docs/design/settled/edit-and-resend.html draw every line of text and every rule, in the page's pixels. Written by node OvationTests/Fixtures/invoice-pdf-positions.mjs, never by hand.",
  "design": "${drawnBy(design)}",
  "correctedDesign": "${drawnBy(corrected)}",
  "mostShootsOnOnePage": ${longest},
  "cases": [
${cases.map(({ lines, rules, ...rest }) => `    {
      ${Object.entries(rest).map(([key, value]) => `${row(key)}: ${row(value)}`).join(",\n      ")},
      "lines": [
${lines.map((line) => `        ${row(line)}`).join(",\n")}
      ],
      "rules": [
${rules.map((drawn) => `        ${row(drawn)}`).join(",\n")}
      ]
    }`).join(",\n")}
  ]
}
`;
  JSON.parse(text);
  writeFileSync(join(here, "invoice-pdf-positions.json"), text);
  console.log(`invoice-pdf-positions.json: ${cases.length} invoices, at most ${longest} shoots on one page`);
} finally {
  await browser.close();
}
