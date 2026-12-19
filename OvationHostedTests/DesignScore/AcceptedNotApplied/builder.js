// Draws a correction Gmail accepted and Ovation has not applied, for invoice 1042
// (ovation#1018), one frame per state, in the settled invoice window's own classes.
// Invoice 1042 was sent on 12 Sep for 555.26 and paid in full; the correction ends the
// shoot half an hour later, at 9:00 PM, taking it to 691.36.
function el(tag, cls, text) {
  var e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
}
function button(text, cls) { var b = el("button", cls, text); b.type = "button"; return b; }

function derived(F) {
  var d = el("span", "derived");
  d.append(el("span", null, F.corrected.duration + ", billed as "), el("b", null, F.corrected.hours), el("span", null, " hours, rounded to the nearest quarter"));
  return d;
}

// The header of a correction that cannot be changed any more.
function header(F, historyOpen) {
  var hd = el("div", "invhd");
  var who = el("div");
  var shoot = el("div", "invshoot");
  shoot.append(el("span", null, F.shootName + ", " + F.shootDate));
  who.append(el("h5", null, F.client), shoot);
  var ht = el("div", "hdrtimes");
  var pair = el("div", "hdrpair");
  pair.append(el("span", "lab", "Ran 7:00 PM to 9:00 PM"), derived(F));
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

function lines(F) {
  var box = el("div", "invlines");
  var hd = el("div", "lhd");
  hd.append(el("div", null, "Description"), el("div", "fig", "Hours"), el("div", "fig", "Rate"), el("div", "fig", "Amount"));
  box.append(hd, row("Concert photography", F.corrected.hours, F.rate, F.corrected.amount));
  box.append(row(F.extra.name, "", "", F.extra.amount), row(F.second.name, "", "", F.second.amount));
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

// The foot of the invoice once the charges are on it, and the foot of the band's own
// frames, which offers nothing: Try again is in the band.
function foot(F, kind) {
  var f = el("div", "invfoot");
  var when = el("div", "invwhen");
  var acts = el("div", "acts");
  if (kind === "accepted") {
    when.textContent = "Dated " + F.dated + ", due " + F.due;
  } else {
    var pop = el("span", "popwrap");
    pop.append(button(F.due, "duebtn"));
    when.append(el("span", null, "Dated " + F.dated + ", due "), pop);
    var w = el("div", "sendwrap");
    w.append(el("div", "invact", "Record a payment"));
    acts.append(el("span", "actsecond", "Remind"), w);
  }
  f.append(when, acts);
  return f;
}

// ovation#1018: the band of a correction Gmail accepted whose charges are not on the
// invoice yet. It says why the last try failed and when, and offers Try again.
function band(F) {
  var b = el("div", "corrband");
  b.append(el("span", null, "Correction to invoice " + F.number + " went out on " + F.attemptOn
    + ". Ovation could not put its charges on the invoice: there was no room left on the disk. "
    + "Last tried 3:42 PM."), document.createTextNode(" "), button("Try again", "heldback"));
  return b;
}

function entry(h) {
  var ev = el("div", "hev");
  var body = el("div");
  body.append(el("span", "hwhat", h.what));
  if (h.more) body.append(el("span", "hmore", h.more));
  if (h.pdf === "kept") {
    var under = el("span", "hpdfline");
    under.append(button("Open PDF", "heldback"));
    body.append(under);
  }
  ev.append(el("div", "hwhen", h.when), body);
  return ev;
}

function history(F) {
  var pane = el("aside", "hpane");
  var list = el("div", "hlist");
  F.history.forEach(function (h) { list.append(entry(h)); });
  pane.append(el("h6", null, "History"), list);
  return pane;
}

// The invoice the band sits on (kind "accepted") or the invoice once the charges are on it
// (kind "sent", its history open). The money block's last line is Outstanding only once the
// charges are on the invoice; while the band shows it still reads Owed once sent.
function invoice(F, kind) {
  var applied = kind === "sent";
  var wrap = el("div", applied ? "panewrap paneopen" : "panewrap");
  var inv = el("div", "inv");
  var scroll = el("div", "corrscroll");
  scroll.append(lines(F), money(F, applied));
  if (!applied) inv.append(band(F));
  inv.append(header(F, applied), scroll, foot(F, kind));
  wrap.append(inv);
  if (applied) wrap.append(history(F));
  else { var pane = el("aside", "hpane"); pane.append(el("h6", null, "History")); wrap.append(pane); }
  var root = el("div", "corrroot");
  root.append(wrap);
  return root;
}

// The settled frames: the band after Ovation tried again by itself and failed, the band while
// a try runs, and the invoice once the charges are on it.
function buildScreen(variant) {
  var F = window.DESIGN_FIXTURE;
  if (variant.state === "applied") return invoice(F, "sent");
  var root = invoice(F, "accepted");
  root.querySelectorAll("div").forEach(function (n) {
    if (n.childNodes.length === 1 && n.textContent === "Owed once sent") n.textContent = "Outstanding";
  });
  if (variant.state === "trying") {
    root.querySelector(".corrband").replaceChildren(el("span", null, "Putting the charges of the correction to invoice "
      + F.number + " on the invoice."));
  }
  return root;
}
function screenShown() {}
