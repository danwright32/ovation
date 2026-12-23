function el(tag, cls, text) {
  var e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
}
function button(text, cls) { var b = el("button", cls, text); b.type = "button"; return b; }
function linePanel(F) {
  var holder = el("div");
  holder.append(el("div", "newveil"));
  var panel = el("div", "newpanel askpanel corrlinepanel");
  panel.append(el("h6", null, "Change " + F.extra.name));
  var wrap = el("span", "popwrap");
  var chooser = button(null, "typebtn chosen");
  chooser.append(el("span", null, F.extra.name), el("span", "tri"));
  wrap.append(chooser);
  var input = el("input"); input.type = "text"; input.value = F.extra.amount;
  var acts = el("div", "panelacts");
  acts.append(button("Remove the line", "harm corrleft"), button("Cancel"), button("Save", "go"));
  panel.append(el("label", null, "Type"), wrap, el("label", null, "Amount"), input, acts);
  holder.append(panel);
  return holder;
}

function hourPanel(F) {
  var L = F.second;
  var holder = el("div");
  holder.append(el("div", "newveil"));
  var panel = el("div", "newpanel askpanel corrlinepanel");
  panel.append(el("h6", null, "Change " + L.name));
  var wrap = el("span", "popwrap");
  var chooser = button(null, "typebtn chosen");
  chooser.append(el("span", null, L.name), el("span", "tri"));
  wrap.append(chooser);
  panel.append(el("label", null, "Type"), wrap);
  function field(label, value) {
    var f = el("div", "hourfield");
    var input = el("input"); input.type = "text"; input.value = value;
    f.append(el("label", null, label), input);
    return f;
  }
  {
    var pair = el("div", "hourpair");
    pair.append(field("Hours", L.hours), field("Rate", L.rate));
    panel.append(pair, el("p", "hourderived", "Amount " + L.amount));
  }
  var acts = el("div", "panelacts");
  acts.append(button("Remove the line", "harm corrleft"), button("Cancel"), button("Save", "go"));
  panel.append(acts);
  holder.append(panel);
  return holder;
}

function datePanel(F) {
  var holder = el("div");
  holder.append(el("div", "newveil"));
  var panel = el("div", "newpanel duepanel");
  var input = el("input"); input.type = "text"; input.value = F.shootDate;
  var acts = el("div", "panelacts");
  acts.append(button("Cancel"), button("Save", "go"));
  panel.append(el("h6", null, "When the shoot was"), el("label", null, "Shoot date"), input, acts);
  holder.append(panel);
  return holder;
}
var PAD = '<div class="head"><div class="ident"><div class="logo"></div></div><div class="due"><div class="lbl">Amount due</div><div class="big">$136.10</div><div class="muted">by September 12, 2026</div></div></div><div class="strip"><div><div class="lbl">Bill to</div><div>Cedar Hill Youth Orchestra</div></div><div><div class="lbl">Invoice</div><div>1042</div></div><div><div class="lbl">Issued</div><div>August 29, 2026</div></div></div><div class="doctitle">Invoice</div>@NOTE@<div style="height: 18px;"></div><table class="items"><colgroup><col><col class="qty"><col class="rate"><col class="amt"></colgroup><thead><tr><th>Description</th><th class="r">Hours</th><th class="r">Rate</th><th class="r">Amount</th></tr></thead><tbody><tr><td><span class="desc">Side by Side concert</span><span class="sub2">Cedar Hill Arts Center, August 29, 2026</span></td><td class="r">2.0 hrs</td><td class="r">$250.00</td><td class="r">$500.00</td></tr><tr><td><span class="desc">Gallery prints</span></td><td class="r"></td><td class="r"></td><td class="r">$60.00</td></tr><tr><td><span class="desc">Album design</span></td><td class="r"></td><td class="r"></td><td class="r">$75.00</td></tr></tbody></table><div style="height: 20px;"></div><div class="money" data-one-edge=".num, .amt"><div class="row"><span>Subtotal</span><span class="num">$635.00</span></div><div class="row"><span>Sales tax (8.875%)</span><span class="num">$56.36</span></div><div class="row"><span>Total</span><span class="num">$691.36</span></div><div class="row"><span>Payments received</span><span class="num">-$555.26</span></div><div class="row total"><span>Balance due</span><span class="amt">$136.10</span></div></div><div style="height: 30px;"></div><div class="foot"><div><div class="lbl">Payment</div><p>Payment instructions available upon request.</p><p>Payment due within 14 days of the invoice date.</p></div><div><div class="lbl">Note</div><p>Thank you for having me at your performance. Galleries are delivered within two weeks after the shoot.</p></div><div><div class="lbl">Contact</div><p>dan@danwrightphotography.com</p></div></div>';

function correctedPDF(F) {
  var holder = el("div");
  var note = el("div", "muted corrtitle", "Corrected " + F.correctedOn);
  holder.innerHTML = PAD.replace("@NOTE@", note.outerHTML);
  return holder;
}

function withMany(F, model) {
  var G = JSON.parse(JSON.stringify(F));
  G.sentTotal = F.many.sentTotal; G.paid.amount = F.many.paid; G.owedOnceSent = F.many.owed;
  var many = InvoiceDrawing.of(Object.assign(G, { corrected: Object.assign(G.corrected, F.many.corrected) }), model);
  many.summary = F.many.shoots[0].name + ", " + F.many.shoots[0].date + " and " + (F.many.shoots.length - 1) + " more";
  many.changeDay = false;
  many.shootRows = true;
  many.shoots = F.many.shoots.map(function (s) {
    return { name: s.name, date: s.date, venue: s.venue, start: s.start, end: s.end, duration: s.duration,
             hours: s.hours, rate: F.rate, amount: s.amount, remove: true };
  });
  many.written.forEach(function (line) { line.change = true; });
  many.addLine = true;
  return many;
}

function hourly(line) {
  return { name: line.name, amount: line.amount, hours: line.hours, rate: line.rate, change: true };
}

function removing(F, sentence) {
  var M = F.many.shoots[1];
  return "Its line, " + M.hours + " hours for " + M.amount + ", comes off " + sentence + F.many.afterRemoval + ".";
}

function draftFrame(variant) {
  var F = window.DESIGN_FIXTURE;
  var M = F.many.shoots[1];
  var draft = withMany(F, "draft");
  draft.sums = { owed: false, rows: draft.sums.rows.slice(0, 3) };
  switch (variant.draft) {
    case "shoots": break;
    case "ask":
      draft.overlay = InvoiceDrawing.asking("Remove " + M.name + ", " + M.date + "?",
        "It came from a booking. " + removing(F, "this draft, and the total becomes ")
        + " Its booking is then billed nowhere unless you say so.",
        [["Keep it"], ["Bill it on its own invoice"], ["Never bill it", "go harm"]]);
      break;
    case "hourpanel":
      draft.written[1] = hourly(F.hourly.line);
      draft.sums.rows.forEach(function (row, at) {
        row.figure = [F.draftHourly.corrected.subtotal, F.draftHourly.corrected.tax, F.draftHourly.corrected.total][at];
      });
      draft.overlay = hourPanel(Object.assign({}, F, { second: F.hourly.line }));
      break;
    default: throw new Error("No draft frame called " + variant.draft);
  }
  return InvoiceDrawing.screen(draft);
}

function pdfTrouble(F, entries) {
  entries.forEach(function (entry) {
    if (!entry.pdf) return;
    entry.pdf = entry.when === F.sentOn ? { said: F.pdfTrouble.notKept, quiet: true } : { said: F.pdfTrouble.absent };
  });
}

function buildScreen(variant) {
  var F = window.DESIGN_FIXTURE;
  var N = F.number;
  if (variant.draft) return draftFrame(variant);
  if (variant.frame === "pdf") return correctedPDF(F);
  var model;
  switch (variant.frame) {
    case "waiting": model = InvoiceDrawing.of(F, "waiting"); break;
    case "linepanel": model = InvoiceDrawing.of(F, "waiting"); model.overlay = linePanel(F); break;
    case "datepanel": model = InvoiceDrawing.of(F, "waiting"); model.overlay = datePanel(F); break;
    case "discard":
      model = InvoiceDrawing.of(F, "waiting");
      model.overlay = InvoiceDrawing.asking("Discard the correction to invoice " + N + "?",
        "Invoice " + N + " stays as the client has it, for " + F.sentTotal + ".",
        [["Keep editing"], ["Discard it", "go harm"]]);
      break;
    case "cancelrefused":
      model = InvoiceDrawing.of(F, "waiting");
      model.overlay = InvoiceDrawing.asking("Cancel invoice " + N + "?",
        "A correction to this invoice is waiting, so it is not canceled. Discard the correction first, then cancel it. Nothing has been changed.",
        [["Close", "go"]]);
      break;
    case "taxyear":
      var Y = JSON.parse(JSON.stringify(F).replace(/2026/g, "2025"));
      Y.correctedOn = F.correctedOn;
      model = InvoiceDrawing.of(Y, "waiting");
      model.overlay = InvoiceDrawing.asking("Send the correction to invoice " + N + "?",
        "This invoice belongs to the " + Y.taxYear + " tax year, and that year's income has already been reported. "
        + "This correction changes its income, so it cannot be sent. A change to the wording or the due date can be.",
        [["Close", "go"]]);
      break;
    case "hourpanel":
      var H = JSON.parse(JSON.stringify(F));
      H.second = F.hourly.line; Object.assign(H.corrected, F.hourly.corrected);
      H.owedOnceSent = F.hourly.owed;
      model = InvoiceDrawing.of(H, "waiting");
      model.overlay = hourPanel(H);
      break;
    case "removeshoot": model = withMany(F, "waiting"); break;
    case "removeconfirm":
      var M = F.many.shoots[1];
      model = withMany(F, "waiting");
      model.overlay = InvoiceDrawing.asking("Remove " + M.name + ", " + M.date + "?",
        removing(F, "the correction, and the total becomes "), [["Keep it"], ["Remove the shoot", "go harm"]]);
      break;
    case "maybe": model = InvoiceDrawing.of(F, "maybe"); break;
    case "wentout":
      model = InvoiceDrawing.of(F, "maybe");
      model.overlay = InvoiceDrawing.asking("Count the correction to invoice " + N + "?",
        "Its total becomes " + F.corrected.total + ", with " + F.owedOnceSent + " outstanding.",
        [["Cancel"], ["It went out", "go"]]);
      break;
    case "didnot":
      model = InvoiceDrawing.of(F, "maybe");
      model.overlay = InvoiceDrawing.asking("Put the correction back to unsent?",
        "If it did reach the client, sending it again sends them a second copy.",
        [["Cancel"], ["It did not go out", "go"]]);
      break;
    case "sent":
    case "pdftrouble":
      model = InvoiceDrawing.of(F, "sent");
      model.history.open = true;
      if (variant.frame === "pdftrouble") pdfTrouble(F, model.history.entries);
      break;
    default: throw new Error("No frame called " + variant.frame);
  }
  return InvoiceDrawing.screen(model);
}
