// Draws Edit and resend for invoice 1042 (ovation#46, settled on #948), one frame per
// state, in the settled invoice window's own classes, or on the settled PDF page for the
// corrected PDF. Invoice 1042 was sent on 12 Sep for 555.26 and paid in full; the
// correction ends the shoot half an hour later, at 9:00 PM, taking it to 691.36.
function el(tag, cls, text) {
  var e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
}
function button(text, cls) { var b = el("button", cls, text); b.type = "button"; return b; }

function timeField(label, hour, min) {
  var f = el("div", "tfield");
  var segs = el("div", "tsegs");
  segs.append(el("span", "tseg", hour), el("span", "tsep", ":"), el("span", "tseg", min), el("span", "tseg tmer", "PM"));
  var step = el("div", "tstep");
  var up = el("span", "up"); up.append(el("i"));
  var dn = el("span", "dn"); dn.append(el("i"));
  step.append(up, dn);
  f.append(segs, step);
  f.setAttribute("aria-label", label);
  return f;
}

function derived(F) {
  var d = el("span", "derived");
  d.append(el("span", null, F.corrected.duration + ", billed as "), el("b", null, F.corrected.hours), el("span", null, " hours, rounded to the nearest quarter"));
  return d;
}

// The header of a correction that can still be changed, or of one that cannot.
function header(F, editable, historyOpen) {
  var hd = el("div", "invhd");
  var who = el("div");
  var shoot = el("div", "invshoot");
  shoot.append(el("span", null, F.shootName + ", " + F.shootDate));
  if (editable) shoot.append(button("Change", "heldback"));
  who.append(el("h5", null, F.client), shoot);
  var ht = el("div", "hdrtimes");
  var pair = el("div", "hdrpair");
  if (editable) {
    pair.append(el("span", "lab", "Ran"), timeField("Start time", "7", "00"), el("span", "lab", "to"),
                timeField("End time", F.corrected.endHour, F.corrected.endMin), derived(F));
  } else {
    pair.append(el("span", "lab", "Ran 7:00 PM to 9:00 PM"), derived(F));
  }
  ht.append(pair);
  who.append(ht);
  var right = el("div", "hdright");
  var hist = button(historyOpen ? "Hide history" : "History", "histbtn");
  hist.setAttribute("aria-expanded", String(!!historyOpen));
  right.append(el("div", "invstate", "Invoice " + F.number), hist);
  hd.append(who, right);
  return hd;
}

function row(desc, hours, rate, amount) {
  var r = el("div", "lrow");
  r.append(el("div", "ldesc", desc), el("div", "fig", hours), el("div", "fig", rate), el("div", "fig", amount));
  return r;
}

// A written line of a correction: its name, Change beside it, and its amount.
function changeRow(name, amount, hours, rate) {
  var r = el("div", "lrow");
  var desc = el("div", "ldesc corrdesc");
  desc.append(el("span", null, name), button("Change", "heldback"));
  r.append(desc, el("div", "fig", hours || ""), el("div", "fig", rate || ""), el("div", "fig", amount));
  return r;
}

// Several shoots (ovation#992): the head names the first and counts the rest, and each
// shoot has its own row of name, date, Change and times. The round's one variable is
// Remove sits at the end of each shoot's row.
function shootRow(F, s, place) {
  var pair = el("div", "hdrpair shootrow");
  pair.append(el("span", "lab shootname", s.name), el("span", "lab", s.date), button("Change", "heldback"),
              el("span", "lab", "Ran"), timeField("Start time", s.start[0], s.start[1]), el("span", "lab", "to"),
              timeField("End time", s.end[0], s.end[1]), el("span", "derived", s.derived));
  if (place === "row") pair.append(button("Remove", "heldback removeshoot"));
  return pair;
}

function manyHeader(F, place) {
  var hd = el("div", "invhd");
  var who = el("div");
  var shoot = el("div", "invshoot");
  shoot.append(el("span", null, F.shoots[0].name + ", " + F.shoots[0].date + " and 1 more"));
  who.append(el("h5", null, F.client), shoot);
  var ht = el("div", "hdrtimes manytimes");
  F.shoots.forEach(function (s) { ht.append(shootRow(F, s, place)); });
  who.append(ht);
  var right = el("div", "hdright");
  right.append(el("div", "invstate", "Invoice " + F.number), button("History", "histbtn"));
  hd.append(who, right);
  return hd;
}

function manyLines(F) {
  var box = el("div", "invlines");
  var hd = el("div", "lhd");
  hd.append(el("div", null, "Description"), el("div", "fig", "Hours"), el("div", "fig", "Rate"), el("div", "fig", "Amount"));
  box.append(hd);
  F.shoots.forEach(function (s) { box.append(row(s.name, "2", F.rate, "500.00")); });
  box.append(changeRow(F.extra.name, F.extra.amount), changeRow(F.second.name, F.second.amount, F.second.hours, F.second.rate), button("Add a line", "laddbtn"));
  return box;
}

function manyInvoice(F, place, overlay) {
  var wrap = el("div", "panewrap");
  var inv = el("div", "inv");
  var scroll = el("div", "corrscroll");
  scroll.append(manyLines(F), money(F, false));
  inv.append(band(F, "waiting"), manyHeader(F, place), scroll, foot(F, "waiting"));
  wrap.append(inv);
  var pane = el("aside", "hpane"); pane.append(el("h6", null, "History")); wrap.append(pane);
  var root = el("div", "corrroot");
  root.append(wrap);
  if (overlay) root.append(overlay);
  return root;
}

function lines(F, editable) {
  var box = el("div", "invlines");
  var hd = el("div", "lhd");
  hd.append(el("div", null, "Description"), el("div", "fig", "Hours"), el("div", "fig", "Rate"), el("div", "fig", "Amount"));
  box.append(hd, row("Concert photography", F.corrected.hours, F.rate, F.corrected.amount));
  if (editable) {
    box.append(changeRow(F.extra.name, F.extra.amount), changeRow(F.second.name, F.second.amount), button("Add a line", "laddbtn"));
  } else {
    box.append(row(F.extra.name, "", "", F.extra.amount), row(F.second.name, "", "", F.second.amount));
  }
  return box;
}

function sline(label, fig, cls) {
  var r = el("div", "sline" + (cls ? " " + cls : ""));
  r.append(el("div", null, label), el("div", "fig", fig));
  return r;
}

// The money rows. Until the correction is sent the last row is what will be owed once it
// is, so nothing here reads as a balance the client has been told about.
function money(F, applied) {
  var sum = el("div", "invsum hasout");
  sum.append(sline("Subtotal", F.corrected.subtotal), sline(F.taxLabel, F.corrected.tax), sline("Total", F.corrected.total, "tot totline"));
  var pay = el("div", "sline payline");
  var paid = el("div", "heldlabel"); paid.append(el("span", null, "Paid " + F.paid.on + " by " + F.paid.method));
  pay.append(paid, el("div", "fig", "-" + F.paid.amount));
  sum.append(pay, sline(applied ? "Outstanding" : "Owed once sent", F.owedOnceSent, "tot outline"));
  return sum;
}

function foot(F, kind) {
  var f = el("div", "invfoot");
  var when = el("div", "invwhen");
  var acts = el("div", "acts");
  if (kind === "maybe") {
    when.textContent = "Dated " + F.dated + ", due " + F.due;
    var w1 = el("div", "sendwrap"); w1.append(el("div", "invact", "It went out"));
    acts.append(el("span", "actsecond", "It did not go out"), w1);
  } else {
    var pop = el("span", "popwrap");
    pop.append(button(F.due, "duebtn"));
    when.append(el("span", null, "Dated " + F.dated + ", due "), pop);
    var w2 = el("div", "sendwrap");
    if (kind === "waiting") {
      w2.append(el("div", "invact", "Review"));
      acts.append(el("span", "actsecond", "Discard correction"), w2);
    } else {
      w2.append(el("div", "invact", "Record a payment"));
      acts.append(el("span", "actsecond", "Remind"), w2);
    }
  }
  f.append(when, acts);
  return f;
}

function band(F, kind) {
  var b = el("div", "corrband");
  if (kind === "maybe") {
    b.append(el("span", null, "Correction to invoice " + F.number + " may have gone out on " + F.attemptOn
      + "; Ovation could not reach Gmail to see. Until it can, the client has either the version sent "
      + F.sentOn + ", for " + F.sentTotal + ", or this one."));
  } else {
    b.append(el("span", null, "Correction to invoice " + F.number + ", not sent. The client has the version sent "
      + F.sentOn + ", for " + F.sentTotal + "."), document.createTextNode(" "), button("Send a copy of it", "heldback"));
  }
  return b;
}

function entry(h, F, trouble) {
  var ev = el("div", "hev");
  var body = el("div");
  body.append(el("span", "hwhat", h.what));
  if (h.more) body.append(el("span", "hmore", h.more));
  if (h.pdf === "kept") {
    var under = el("span", "hpdfline");
    if (trouble && h.when === F.sentOn) under.append(el("span", "hmore", F.pdfTrouble.notKept));
    else if (trouble) under.append(el("span", "hpdfsaid", F.pdfTrouble.absent));
    else under.append(button("Open PDF", "heldback"));
    body.append(under);
  }
  ev.append(el("div", "hwhen", h.when), body);
  return ev;
}

function history(F, trouble) {
  var pane = el("aside", "hpane");
  var list = el("div", "hlist");
  F.history.forEach(function (h) { list.append(entry(h, F, trouble)); });
  pane.append(el("h6", null, "History"), list);
  return pane;
}

// An asking panel over the invoice: its title, one sentence, and its buttons in order.
function ask(title, sentence, buttons) {
  var holder = el("div");
  holder.append(el("div", "newveil"));
  var panel = el("div", "newpanel askpanel corrask");
  panel.append(el("h6", null, title));
  if (sentence) panel.append(el("p", null, sentence));
  var acts = el("div", "panelacts");
  buttons.forEach(function (b) { acts.append(button(b[0], b[1])); });
  panel.append(acts);
  holder.append(panel);
  return holder;
}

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

// Change on a written line priced by its own hours (ovation#995). The round's one variable
// shows Hours and Rate, and the amount follows from them.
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

function invoice(F, kind, overlay) {
  var applied = kind === "sent" || kind === "pdftrouble";
  var editable = kind === "waiting";
  var wrap = el("div", applied ? "panewrap paneopen" : "panewrap");
  var inv = el("div", "inv");
  var scroll = el("div", "corrscroll");
  scroll.append(lines(F, editable), money(F, applied));
  if (!applied) inv.append(band(F, kind));
  inv.append(header(F, editable, applied), scroll, foot(F, applied ? "sent" : kind));
  wrap.append(inv);
  if (applied) wrap.append(history(F, kind === "pdftrouble"));
  else { var pane = el("aside", "hpane"); pane.append(el("h6", null, "History")); wrap.append(pane); }
  var root = el("div", "corrroot");
  root.append(wrap);
  if (overlay) root.append(overlay);
  return root;
}

var PAD = '<div class="head"><div class="ident"><div class="logo"></div></div><div class="due"><div class="lbl">Amount due</div><div class="big">$136.10</div><div class="muted">by September 12, 2026</div></div></div><div class="strip"><div><div class="lbl">Bill to</div><div>Cedar Hill Youth Orchestra</div></div><div><div class="lbl">Invoice</div><div>1042</div></div><div><div class="lbl">Issued</div><div>August 29, 2026</div></div></div><div class="doctitle">Invoice</div>@NOTE@<div style="height: 18px;"></div><table class="items"><colgroup><col><col class="qty"><col class="rate"><col class="amt"></colgroup><thead><tr><th>Description</th><th class="r">Hours</th><th class="r">Rate</th><th class="r">Amount</th></tr></thead><tbody><tr><td><span class="desc">Side by Side concert</span><span class="sub2">Cedar Hill Arts Center, August 29, 2026</span></td><td class="r">2.0 hrs</td><td class="r">$250.00</td><td class="r">$500.00</td></tr><tr><td><span class="desc">Gallery prints</span></td><td class="r"></td><td class="r"></td><td class="r">$60.00</td></tr><tr><td><span class="desc">Album design</span></td><td class="r"></td><td class="r"></td><td class="r">$75.00</td></tr></tbody></table><div style="height: 20px;"></div><div class="money" data-one-edge=".num, .amt"><div class="row"><span>Subtotal</span><span class="num">$635.00</span></div><div class="row"><span>Sales tax (8.875%)</span><span class="num">$56.36</span></div><div class="row"><span>Total</span><span class="num">$691.36</span></div><div class="row"><span>Payments received</span><span class="num">-$555.26</span></div><div class="row total"><span>Balance due</span><span class="amt">$136.10</span></div></div><div style="height: 30px;"></div><div class="foot"><div><div class="lbl">Payment</div><p>Payment instructions available upon request.</p><p>Payment due within 14 days of the invoice date.</p></div><div><div class="lbl">Note</div><p>Thank you for having me at your performance. Galleries are delivered within two weeks after the shoot.</p></div><div><div class="lbl">Contact</div><p>dan@danwrightphotography.com</p></div></div>';

function correctedPDF(F) {
  var holder = el("div");
  var note = el("div", "muted corrtitle", "Corrected " + F.correctedOn);
  holder.innerHTML = PAD.replace("@NOTE@", note.outerHTML);
  return holder;
}

function buildScreen(variant) {
  var F = window.DESIGN_FIXTURE;
  var N = F.number;
  switch (variant.frame) {
    case "waiting": return invoice(F, "waiting");
    case "linepanel": return invoice(F, "waiting", linePanel(F));
    case "datepanel": return invoice(F, "waiting", datePanel(F));
    case "discard":
      return invoice(F, "waiting", ask("Discard the correction to invoice " + N + "?",
        "Invoice " + N + " stays as the client has it, for " + F.sentTotal + ".",
        [["Keep editing"], ["Discard it", "go harm"]]));
    case "cancelrefused":
      return invoice(F, "waiting", ask("Cancel invoice " + N + "?",
        "A correction to this invoice is waiting, so it is not canceled. Discard the correction first, then cancel it. Nothing has been changed.",
        [["Close", "go"]]));
    case "taxyear":
      // The same invoice a year earlier, corrected on the same day as the others, so the
      // correction reaches back into a year whose income has been reported. Only the invoice's
      // own dates and tax year move; the correction's date stays in the later year.
      var Y = JSON.parse(JSON.stringify(F).replace(/2026/g, "2025"));
      Y.correctedOn = F.correctedOn;
      return invoice(Y, "waiting", ask("Send the correction to invoice " + N + "?",
        "This invoice belongs to the " + Y.taxYear + " tax year, and that year's income has already been reported. "
        + "This correction changes its income, so it cannot be sent. A change to the wording or the due date can be.",
        [["Close", "go"]]));
    // The fixture's own figures stay the other frames'; these frames take theirs from
    // the fixture's hourly and many keys (ovation#992, #995).
    case "hourpanel":
      var H = JSON.parse(JSON.stringify(F));
      H.second = F.hourly.line; H.corrected.subtotal = F.hourly.corrected.subtotal;
      H.corrected.tax = F.hourly.corrected.tax; H.corrected.total = F.hourly.corrected.total;
      H.owedOnceSent = F.hourly.owed;
      return invoice(H, "waiting", hourPanel(H));
    case "removeshoot":
    case "removeconfirm":
      var G = JSON.parse(JSON.stringify(F));
      G.shoots = F.many.shoots; G.corrected.subtotal = F.many.corrected.subtotal;
      G.corrected.tax = F.many.corrected.tax; G.corrected.total = F.many.corrected.total;
      G.owedOnceSent = F.many.owed;
      if (variant.frame === "removeshoot") return manyInvoice(G, "row");
      var M = G.shoots[1];
      return manyInvoice(G, "row", ask("Remove " + M.name + ", " + M.date + "?",
        "Its line, 2 hours for 500.00, comes off the correction, and the total becomes " + F.many.afterRemoval + ".",
        [["Keep it"], ["Remove the shoot", "go harm"]]));
    case "maybe": return invoice(F, "maybe");
    case "wentout":
      return invoice(F, "maybe", ask("Count the correction to invoice " + N + "?",
        "Its total becomes " + F.corrected.total + ", with " + F.owedOnceSent + " outstanding.",
        [["Cancel"], ["It went out", "go"]]));
    case "didnot":
      return invoice(F, "maybe", ask("Put the correction back to unsent?",
        "If it did reach the client, sending it again sends them a second copy.",
        [["Cancel"], ["It did not go out", "go"]]));
    case "sent": return invoice(F, "sent");
    case "pdftrouble": return invoice(F, "pdftrouble");
    case "pdf": return correctedPDF(F);
  }
  throw new Error("No frame called " + variant.frame);
}

// ovation#1015 round 1: where Cancel this invoice sits in a sent invoice's foot. Everything
// else is edit and resend's sent invoice.
var baseBuild = buildScreen;
buildScreen = function (variant) {
  var root = baseBuild({ frame: "sent" });
  var f = root.querySelector(".invfoot");
  var acts = f.querySelector(".acts");
  var cancel = el("span", "actsecond", "Cancel this invoice");
  if (variant.place === "first") acts.insertBefore(cancel, acts.firstChild);
  else if (variant.place === "last") acts.append(cancel);
  else {
    var when = f.querySelector(".invwhen");
    var left = el("div", "acts");
    f.insertBefore(left, when);
    left.append(when, cancel);
  }
  return root;
};
// History closed, as a sent invoice opens.
var placedBuild = buildScreen;
buildScreen = function (variant) {
  var root = placedBuild(variant);
  var wrap = root.querySelector(".panewrap");
  wrap.className = "panewrap";
  var pane = wrap.querySelector(".hpane");
  var closed = el("aside", "hpane"); closed.append(el("h6", null, "History"));
  wrap.replaceChild(closed, pane);
  var hist = root.querySelector(".histbtn");
  hist.textContent = "History"; hist.setAttribute("aria-expanded", "false");
  return root;
};

// Round 2: Cancel this invoice is settled first of the actions. How far to go: Expected adds
// only Cancel; Ambitious also brings Edit and resend out of the Edit menu, beside it.
var firstBuild = buildScreen;
buildScreen = function (variant) {
  var root = firstBuild({ place: "first" });
  if (variant.far === "ambitious") {
    var acts = root.querySelector(".invfoot .acts:last-child");
    acts.insertBefore(el("span", "actsecond", "Edit and resend"), acts.firstChild);
  }
  return root;
};

// ovation#1080, round 1 (2026-12-22): with the history open the invoice is 556 wide, where
// the four words do not fit one row beside the date, so Edit and resend and Cancel this
// invoice go behind More. Round 2 (2026-12-22): a warning about a foot action sits on its
// own line above the foot, right aligned, and the foot keeps one row. The warning frame is a
// draft, where the app says its longest warning, the launch day's, beside Review. Dan chose
// both on 2026-12-22, and to narrow the gap between the actions in these frames so Record a
// payment ends inside the margin in the design's own fonts.
var LAUNCH_DAY = "Confirm Ovation's launch day in Settings, under Bookings, first. Work before that day "
  + "is billed in QuickBooks, and sending it from here would bill the client twice.";
var fullBuild = buildScreen;
buildScreen = function (variant) {
  if (!variant.narrow) return fullBuild(variant);
  var root = baseBuild({ frame: "sent" });
  var foot = root.querySelector(".invfoot");
  foot.classList.add("narrowfoot");
  var acts = foot.querySelector(".acts");
  if (!variant.warning) {
    acts.insertBefore(el("span", "actsecond moreword", "More"), acts.firstChild);
    return root;
  }
  root.querySelector(".invstate").textContent = "Draft";
  var sum = root.querySelector(".invsum");
  var lines = sum.querySelectorAll(".sline");
  for (var i = 3; i < lines.length; i++) lines[i].remove();
  var events = root.querySelectorAll(".hev");
  for (var j = 1; j < events.length; j++) events[j].remove();
  acts.textContent = "";
  var w = el("div", "sendwrap"); w.append(el("div", "invact", "Review"));
  acts.append(w);
  foot.parentNode.insertBefore(el("div", "footwarn", LAUNCH_DAY), foot);
  return root;
};
