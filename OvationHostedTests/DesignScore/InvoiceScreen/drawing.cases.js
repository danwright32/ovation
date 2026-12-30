"use strict";

const fs = require("node:fs");

function standInNode(tag) {
  const node = {
    tagName: tag, className: "", children: [], attributes: {},
    append(...items) {
      items.forEach((item) => node.children.push(typeof item === "string" ? { text: item } : item));
    },
    replaceChildren(...items) { node.children = []; node.append(...items); },
    setAttribute(name, value) { node.attributes[name] = value; },
  };
  Object.defineProperty(node, "textContent", {
    get() { return words(node); },
    set(value) { node.children = [{ text: String(value) }]; },
  });
  return node;
}

const standInDocument = {
  createElement: standInNode,
  createTextNode: (text) => ({ text }),
};

function words(node) {
  if (node.text != null) return node.text;
  return (node.children || []).map(words).join("");
}

function all(node, cls) {
  const found = [];
  (function walk(at) {
    if (at.className && at.className.split(" ").includes(cls)) found.push(at);
    (at.children || []).forEach(walk);
  }(node));
  return found;
}

function ownWords(node) {
  return node.children.filter((child) => child.text != null).map((child) => child.text).join("");
}

function load(rulePath, drawingPath) {
  const source = fs.readFileSync(rulePath, "utf8") + "\n" + fs.readFileSync(drawingPath, "utf8")
    + "\nreturn InvoiceDrawing;";
  return new Function("document", source)(standInDocument);
}

const SENT = {
  number: "1042", client: "Cedar Hill Youth Orchestra", shootName: "Side by Side concert",
  shootDate: "29 Aug 2026", venue: "Cedar Hill Arts Center", ran: "Ran 7:00 PM to 9:00 PM",
  rate: "250.00", taxLabel: "Sales tax, 8.875%", dated: "29 Aug 2026", due: "12 Sep 2026",
  figures: { duration: "2h", hours: "2", amount: "500.00", subtotal: "500.00", tax: "44.38", total: "544.38" },
};

function cases(Drawing) {
  const failures = [];
  let ran = 0;
  function same(what, got, expected) {
    ran += 1;
    if (JSON.stringify(got) !== JSON.stringify(expected)) {
      failures.push(what + ": drew " + JSON.stringify(got) + ", expected " + JSON.stringify(expected));
    }
  }

  const sent = Drawing.screen(Drawing.of(SENT, "sent"));
  same("the head ends with Back to the list, after History",
    all(sent, "hdright")[0].children.map(words), ["Invoice 1042", "History", "Back to the list"]);
  same("the venue and the date run under the shoot's name",
    all(sent, "lbeneath").map(words), ["Cedar Hill Arts Center, 29 Aug 2026"]);
  same("the first line carries the shoot's name",
    ownWords(all(all(sent, "lrow")[0], "ldesc")[0]), "Side by Side concert");
  same("two hours are written 2.0 in the table",
    words(all(all(sent, "lrow")[0], "fig")[0]), "2.0");
  same("two hours are written 2.0 in the sentence",
    words(all(sent, "derived")[0]), "2h, billed as 2.0 hours, rounded to the nearest quarter");

  const quarter = Drawing.screen(Drawing.of(Object.assign({}, SENT, {
    figures: Object.assign({}, SENT.figures, { duration: "1h 15m", hours: "1.25" }),
  }), "sent"));
  same("a quarter hour keeps its two places, 1.25 and never 1.3 or 2.0",
    [words(all(all(quarter, "lrow")[0], "fig")[0]), words(all(quarter, "derived")[0])],
    ["1.25", "1h 15m, billed as 1.25 hours, rounded to the nearest quarter"]);

  const model = Drawing.of(SENT, "sent");
  model.shootRows = true;
  model.shoots.push(Object.assign({}, model.shoots[0], { name: "Side by Side matinee", date: "30 Aug 2026" }));
  const many = Drawing.screen(model);
  same("each of two shoots has its own line, its venue beneath it and 2.0 hours in its row",
    [all(many, "lbeneath").map(words), all(many, "derived").map(words)],
    [["Cedar Hill Arts Center, 29 Aug 2026", "Cedar Hill Arts Center, 30 Aug 2026"],
     ["2h, billed as 2.0 hours", "2h, billed as 2.0 hours"]]);

  const waiting = Drawing.screen(Drawing.of(Object.assign({}, SENT, {
    figures: {}, needsHours: "Needs hours", reviewWaitsOn: "Waiting on the times.",
  }), "draft"));
  same("a draft with no times shows no hours figure, and says what it needs where the amount goes",
    all(all(waiting, "lrow")[0], "fig").map(words), ["", "250.00", "Needs hours"]);
  same("its head says the same Needs hours where the billed hours go, the one phrase for it",
    all(waiting, "derived").map(words), ["Needs hours"]);
  same("and both of its times are drawn empty, whatever start time the fixture gives",
    all(waiting, "tseg").map(words), ["--", "--", "--", "--", "--", "--"]);
  same("a draft's head ends with Back to the list too",
    all(waiting, "hdright")[0].children.map(words), ["Draft", "History", "Back to the list"]);

  const scratch = Drawing.screen({
    client: "No client", scratch: { choose: "Choose", words: ["Set the date of the work"] },
    state: "Draft", addLine: true, foot: { dated: "Due ", due: "Set a date", primary: "Review" },
  });
  same("a draft from scratch has no History and still has Back to the list",
    all(scratch, "hdright")[0].children.map(words), ["Draft", "Back to the list"]);
  same("and says nothing under the client but its date",
    all(scratch, "invshoot").map(words), ["Set the date of the work"]);
  same("with no line being added, Add a line is beneath the table",
    [all(scratch, "newrow").length, all(scratch, "laddbtn").map(words)], [0, ["Add a line"]]);

  function adding(line) { return Drawing.screen({ client: "Cedar Hill Youth Orchestra", state: "Draft", adding: line,
    addLine: true, scratch: { choose: "Change", words: [] }, foot: { dated: "Due ", due: "Set a date", primary: "Review" } }); }
  function fieldsOf(drawn) {
    return all(drawn, "lamt").map((field) => [field.attributes["aria-label"], field.value]);
  }
  const hourly = adding({ type: "Photography", hours: "2", rate: "$250.00", workedOut: "$500.00" });
  same("a Photography line being added types its hours and its rate and is told its amount",
    [fieldsOf(hourly), words(all(all(hourly, "newrow")[0], "fig")[2])],
    [[["Hours", "2"], ["Rate", "$250.00"]], "$500.00"]);
  same("with Cancel in Add a line's place", all(hourly, "laddbtn").map(words), ["Cancel"]);
  same("a flat type takes an amount and nothing else", fieldsOf(adding({ type: "Print sale", amount: "" })), [["Amount", ""]]);
  const choosing = adding({ list: ["Photography", "Print sale"] });
  same("before a type is chosen there is no figure to type, and the list ends with New type...",
    [fieldsOf(choosing), all(choosing, "typebtn").map(words), all(choosing, "typelist")[0].children.map(words)],
    [[], ["Choose a type"], ["Photography", "Print sale", "", "New type..."]]);

  function footWords(drawn) { return all(drawn, "acts")[0].children.map(words); }
  function footIsNarrow(drawn) { return all(drawn, "narrowfoot").length === 1; }
  function withHistoryOpen(invoice) { invoice.history.open = true; return Drawing.screen(invoice); }

  same("a sent invoice's foot offers Edit and resend and Cancel this invoice ahead of Remind and Record a payment",
    footWords(sent), ["Edit and resend", "Cancel this invoice", "Remind", "Record a payment"]);
  same("with the history closed its foot keeps the wide gap", footIsNarrow(sent), false);
  const beside = withHistoryOpen(Drawing.of(SENT, "sent"));
  same("with the history open the first two go behind More",
    footWords(beside), ["More", "Remind", "Record a payment"]);
  same("and the foot takes the narrow gap", footIsNarrow(beside), true);
  const TIMED = Object.assign({}, SENT, {
    start: ["7", "00", "PM"], figures: Object.assign({}, SENT.figures, { endHour: "9", endMin: "00" }),
  });
  const CORRECTED = Object.assign({}, TIMED, { sentOn: "29 Aug", sentTotal: "544.38", attemptOn: "6 Oct" });
  same("while a correction waits the foot holds both back, with no More in their place",
    [footWords(Drawing.screen(Drawing.of(CORRECTED, "waiting"))),
     footWords(withHistoryOpen(Drawing.of(CORRECTED, "waiting")))],
    [["Discard correction", "Review"], ["Discard correction", "Review"]]);
  same("and holds them back while a correction may have gone out",
    footWords(withHistoryOpen(Drawing.of(CORRECTED, "maybe"))), ["It did not go out", "It went out"]);
  const draftBeside = withHistoryOpen(Drawing.of(TIMED, "draft"));
  same("a draft's foot has neither, nor the narrow gap, with the history open",
    [footWords(draftBeside), footIsNarrow(draftBeside)], [["Record a payment", "Review"], false]);
  same("a draft's Record a payment is drawn quiet, beside Review, and so it is on a draft waiting on its times",
    [draftBeside, waiting].map((drawn) => [all(drawn, "actsecond").map(words), all(drawn, "invact").map(words)]),
    [[["Record a payment"], ["Review"]], [["Record a payment"], ["Review"]]]);
  same("a draft whose deposit covers all of it offers no Record a payment",
    footWords(Drawing.screen(Drawing.of(Object.assign({}, TIMED, {
      paid: { on: "28 Sep", method: "Zelle", amount: "544.38" }, owedOnceSent: "0.00",
    }), "draft"))), ["Review"]);
  const holding = Drawing.screen(Drawing.of(Object.assign({}, TIMED, {
    paid: { on: "28 Sep", method: "Zelle", amount: "300.00" }, owedOnceSent: "244.38",
  }), "draft"));
  same("a draft holding a deposit reads the payment under the Total and Outstanding beneath it",
    all(holding, "sline").slice(-3).map((row) => words(row)),
    ["Total544.38", "Paid 28 Sep by Zelle-300.00", "Outstanding244.38"]);
  same("the due date has a box only where it can be changed: a draft and a correction being written",
    ["draft", "waiting", "sent", "maybe", "unanswered"].map((kind) =>
      [kind, all(Drawing.screen(Drawing.of(CORRECTED, kind)), "duebtn").map(words)]),
    [["draft", ["12 Sep 2026"]], ["waiting", ["12 Sep 2026"]], ["sent", []], ["maybe", []], ["unanswered", []]]);
  same("and where it has none the foot still says it, as plain text",
    ["sent", "maybe", "unanswered"].map((kind) => words(all(Drawing.screen(Drawing.of(CORRECTED, kind)), "invwhen")[0])),
    ["Dated 29 Aug 2026, due 12 Sep 2026", "Dated 29 Aug 2026, due 12 Sep 2026", "Dated 29 Aug 2026, due 12 Sep 2026"]);
  same("a time field reads its hour, a colon, its minutes and its half of the day",
    all(draftBeside, "tsegs").map((field) => field.children.map(words)),
    [["7", ":", "00", "PM"], ["9", ":", "00", "PM"]]);

  const byTheHour = Drawing.screen(Drawing.of(Object.assign({}, CORRECTED, {
    extra: { name: "Gallery prints", amount: "60.00" },
    second: { name: "Editing", amount: "150.00", hours: "2", rate: "75.00" },
  }), "waiting"));
  same("a written line billed by the hour keeps its hours and its rate, and a flat one has neither",
    all(byTheHour, "lrow").slice(1).map((row) => all(row, "fig").map(words)),
    [["", "", "60.00"], ["2.0", "75.00", "150.00"]]);

  const UNANSWERED = Object.assign({}, SENT, { attemptOn: "30 Aug", whatTheLookSays: "It has not looked yet." });
  const unanswered = Drawing.screen(Drawing.of(UNANSWERED, "unanswered"));
  same("a first send that may have gone out reads Invoice N at the top right, never Draft",
    all(unanswered, "hdright")[0].children.map(words), ["Invoice 1042", "History", "Back to the list"]);
  same("its band says when it may have gone out, then what the look showed",
    all(unanswered, "corrband").map(words),
    ["Invoice 1042 may have gone out on 30 Aug; Ovation lost touch with Gmail before learning whether it went. "
     + "It has not looked yet."]);
  same("its foot offers Mark unsent alone, drawn quiet, with no main word",
    [footWords(unanswered), all(unanswered, "actsecond").map(words), all(unanswered, "invact").length],
    [["Mark unsent"], ["Mark unsent"], 0]);
  same("and nothing on it can be changed: no time field, due date control, Add a line or Change",
    [all(unanswered, "tfield").length, all(unanswered, "duebtn").length, all(unanswered, "laddbtn").length,
     all(unanswered, "heldback").length, words(all(unanswered, "hdrpair")[0]).indexOf("Ran 7:00 PM to 9:00 PM")],
    [0, 0, 0, 0, 0]);
  const moneyRows = (drawn) => all(drawn, "sline").map((row) => words(row.children[0]));
  const OWED = Object.assign({}, UNANSWERED, { owedOnceSent: "544.38" });
  same("nor does it say anything is outstanding, which the same invoice does once it is sent",
    [moneyRows(Drawing.screen(Drawing.of(OWED, "unanswered"))), moneyRows(Drawing.screen(Drawing.of(OWED, "sent")))],
    [["Subtotal", "Sales tax, 8.875%", "Total"], ["Subtotal", "Sales tax, 8.875%", "Total", "Outstanding"]]);

  const dated = Drawing.datePanel("When the shoot was", "Shoot date", { year: 2026, month: 8, day: 29 });
  same("a date panel is titled, names its field, and holds the date in parts",
    [words(all(dated, "calleft")[0].children[0]), words(all(dated, "calleft")[0].children[1]), all(dated, "tseg").map(words)],
    ["When the shoot was", "Shoot date", ["08", "29", "2026"]]);
  same("its calendar is headed by the month and picks the day the field holds, and no other",
    [words(all(dated, "calmonth")[0]), all(dated, "pick").map(words)], ["August 2026", ["29"]]);
  same("its calendar runs the month's own days in whole weeks, filled from the months either side",
    [all(dated, "calday").length % 7, all(dated, "calday").filter((day) => !day.className.includes("out")).length,
     all(dated, "out").map(words)],
    [0, 31, ["26", "27", "28", "29", "30", "31", "1", "2", "3", "4", "5"]]);
  const february = Drawing.datePanel("When the shoot was", "Shoot date", { year: 2026, month: 2, day: 1 });
  same("a month that fills its weeks has no days from either side",
    [words(all(february, "calmonth")[0]), all(february, "calday").length, all(february, "out").length],
    ["February 2026", 28, 0]);
  same("its words are Cancel and Save, under both halves",
    all(dated, "panelacts").map((acts) => acts.children.map(words)), [["Cancel", "Save"]]);

  return { ran, failures };
}

function main(argv) {
  if (argv.length !== 2) {
    console.log("CASES FAULT: usage: node drawing.cases.js <hours rule> <drawing>");
    return 4;
  }
  let Drawing;
  try {
    Drawing = load(argv[0], argv[1]);
  } catch (error) {
    console.log("CASES FAULT: the drawing could not be read or run (" + error.message + ")");
    return 4;
  }
  let result;
  try {
    result = cases(Drawing);
  } catch (error) {
    console.log("FAILED: the drawing threw while drawing a case (" + error.message + ")");
    return 1;
  }
  result.failures.forEach((failure) => console.log("FAILED: " + failure));
  console.log("drawing cases: " + result.ran + " ran, " + result.failures.length + " failed");
  return result.failures.length ? 1 : 0;
}

process.exitCode = main(process.argv.slice(2));
