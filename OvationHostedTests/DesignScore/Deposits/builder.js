var Deposits = (function () {
  var RECORD = "Record a payment";
  var METHODS = ["Check", "Zelle", "Venmo", "PayPal"];

  function el(tag, cls, text) {
    var n = document.createElement(tag);
    if (cls) n.className = cls;
    if (text !== undefined) n.textContent = text;
    return n;
  }
  function button(text, cls) { var b = el("button", cls, text); b.type = "button"; return b; }

  function field(label, cls, value) {
    var box = el("input", "pval " + cls);
    box.type = "text";
    box.setAttribute("aria-label", label);
    box.setAttribute("value", value);
    return box;
  }

  function paymentSheet(heading, amount, F) {
    var dim = el("div", "sheetdim");
    var sheet = el("div", "sheet");
    sheet.setAttribute("role", "dialog");
    sheet.setAttribute("aria-label", heading);
    var form = el("div", "payform");
    var methods = el("div", "pmeth");
    methods.setAttribute("role", "group");
    methods.setAttribute("aria-label", "Paid by");
    METHODS.forEach(function (method) {
      var pick = button(method, "dpick");
      pick.setAttribute("aria-pressed", String(method === F.sheet.method));
      methods.append(pick);
    });
    var foot = el("div", "pfoot");
    foot.append(el("span", "pwhy"), button("Cancel", "pno"), button("Record", "pdo"));
    form.append(el("span", "plab", "Amount"), field("Amount", "pamt", amount),
                el("span", "plab", "Received"), field("Received", "pdate", F.sheet.received),
                el("span", "plab", "By"), methods, foot);
    sheet.append(el("h5", null, heading), form);
    dim.append(sheet);
    return dim;
  }

  function invoice(variant, F) {
    var model = InvoiceDrawing.of(Object.assign({}, F.draft, F.drafts[variant.invoice]), "draft");
    if (model.foot.tip) {
      model.warning = model.foot.tip;
      delete model.foot.tip;
    }
    if (variant.sheet) model.overlay = paymentSheet(RECORD + " on this draft", F.sheet.onTheDraft, F);
    return InvoiceDrawing.screen(model);
  }

  function name(client, chosen) {
    var row = el("div", "nrow" + (client.name === chosen ? " sel" : ""));
    if (!client.held || client.name === chosen) {
      row.textContent = client.name;
      return row;
    }
    row.classList.add("hasheld");
    row.append(el("span", "nname", client.name), el("span", "nheld", "$" + client.held));
    return row;
  }

  function fact(label, value) {
    var row = el("div", "fact");
    row.append(el("span", "flabel", label), value);
    return row;
  }
  function pressed(cls, text) { var said = el("span", "fval"); said.append(button(text, cls)); return said; }

  function facts(page) {
    var box = el("div", "facts");
    box.append(fact("Invoices go to", el("span", "fval", page.goesTo)));
    if (page.bookedBy) box.append(fact("Booked by", el("span", "fval", page.bookedBy)));
    box.append(fact("Sales tax", pressed("taxval" + (page.tax === "Not recorded" ? " absent" : ""), page.tax)),
               fact("Payment terms", pressed("termbtn", page.terms)));
    return box;
  }

  function money(page) {
    var box = el("div", "money");
    var held = el("div", "mbox");
    held.append(el("div", "mlabel", "Money held"), el("div", "mval", "$" + page.held));
    var arrivals = el("div", "arrivals");
    page.arrivals.forEach(function (arrival) {
      var row = el("div", "arrival");
      row.append(el("span", "awhat", arrival.what), el("span", "aamt", "$" + arrival.amount));
      arrivals.append(row);
    });
    held.append(arrivals);
    box.append(held);
    if (page.referral) {
      var credit = el("div", "mbox");
      credit.append(el("div", "mlabel", "Referral credit"), el("div", "mval notmoney", page.referral),
                    el("div", "mnote", "Earned by referring. Comes off an invoice in its own block above the subtotal"));
      box.append(credit);
    }
    return box;
  }

  function invoiceRow(line) {
    var row = line.deleted ? el("div", "drow gone mark-chevron") : button(undefined, "drow opens mark-chevron");
    var said = el("div", "dsaid", line.deleted ? undefined : line.said);
    if (line.deleted) said.append(el("span", "act", "Draft again"));
    else row.setAttribute("aria-label", "Open invoice " + line.number + ", " + line.shoot);
    row.append(el("div", "dnum", line.deleted ? "draft" : line.number), el("div", "dsub", line.shoot),
               el("div", "dwhen", line.date), el("div", "damt" + (line.deleted ? " word" : ""),
                                                 line.deleted ? "deleted" : line.amount),
               said, el("div", "dgo", line.deleted ? "" : "\u203A"));
    return row;
  }

  function clientPage(variant, F) {
    var page = F.pages[variant.client];
    if (!page) throw new Error("No client called " + variant.client);
    var bar = el("div", "toolbar");
    bar.append(el("h4", null, "Clients"), el("div", "meta", F.clients.length + " clients"));
    var names = el("div", "names");
    F.clients.forEach(function (client) { names.append(name(client, variant.client)); });
    var top = el("div", "dnamerow");
    top.append(el("h5", null, variant.client), el("span", "act payword", RECORD));
    var rows = el("div", "ivlist");
    page.invoices.forEach(function (line) { rows.append(invoiceRow(line)); });
    var detail = el("div", "detail");
    detail.append(top, facts(page));
    if (page.held) detail.append(money(page));
    detail.append(el("div", "dhead", "Invoices"), rows);
    var split = el("div", "split");
    split.append(names, detail);
    var scroll = el("div", "scroll");
    scroll.append(split);
    var root = el("div", "corrroot");
    root.append(bar, scroll);
    if (variant.sheet) root.append(paymentSheet(RECORD + " from " + variant.client, F.sheet.fromTheClient, F));
    return root;
  }

  function brokenAt(text, most) {
    var lines = [];
    text.split(" ").forEach(function (word) {
      var last = lines.length - 1;
      if (last >= 0 && (lines[last] + " " + word).length <= most) lines[last] += " " + word;
      else lines.push(word);
    });
    return lines;
  }

  function listRow(L) {
    var row = el("div", "row idle");
    var who = el("div", "who");
    who.append(el("div", "client", L.client), el("div", "sub", L.shoot));
    var amount = el("div", "amt wraps");
    var words = el("span", "wrapped");
    brokenAt(L.amount, 10).forEach(function (line, at) {
      if (at) words.append(el("br"));
      words.append(line);
    });
    amount.append(words);
    row.append(who, el("div", "when", L.date), el("div", "num", "draft"), amount, el("div", "end"));
    return row;
  }

  function build(variant) {
    var F = window.DESIGN_FIXTURE;
    if (variant.row) return listRow(F.inTheList);
    return variant.client ? clientPage(variant, F) : invoice(variant, F);
  }

  return { build: build };
}());

function buildScreen(variant) { return Deposits.build(variant); }
