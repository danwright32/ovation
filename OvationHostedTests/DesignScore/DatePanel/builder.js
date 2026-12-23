function el(tag, cls, text) {
  var e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
}
function button(text, cls) { var b = el("button", cls, text); b.type = "button"; return b; }
function dateField(label) {
  var f = el("div", "tfield datefield");
  var segs = el("div", "tsegs");
  segs.append(el("span", "tseg", "08"), el("span", "tsep", "/"), el("span", "tseg", String(window.__pickDay || 29)),
              el("span", "tsep", "/"), el("span", "tseg", "2026"));
  var step = el("div", "tstep");
  var up = el("span", "up"); up.append(el("i"));
  var dn = el("span", "dn"); dn.append(el("i"));
  step.append(up, dn);
  f.append(segs, step);
  f.setAttribute("aria-label", label);
  return f;
}
function calendar(marks) {
  var cal = el("div", "cal");
  var head = el("div", "calhead");
  head.append(button("\u2039", "calnav"), el("span", "calmonth", "August 2026"), button("\u203A", "calnav"));
  var grid = el("div", "calgrid");
  ["S", "M", "T", "W", "T", "F", "S"].forEach(function (d) { grid.append(el("span", "calwd", d)); });
  for (var p = 26; p <= 31; p++) grid.append(el("span", "calday out", String(p)));
  var picked = (window.__pickDay || 29);
  for (var d = 1; d <= 31; d++) {
    var cls = d === picked ? "calday pick" : "calday";
    if (marks && (d === 29 || d === 8 || d === 22)) cls += " booked";
    grid.append(el("span", cls, String(d)));
  }
  for (var n = 1; n <= 5; n++) grid.append(el("span", "calday out", String(n)));
  cal.append(head, grid);
  return cal;
}
function calendarPanel(F, place, variant) {
  var holder = el("div");
  holder.append(el("div", "newveil"));
  var panel = el("div", "newpanel duepanel calpanel cal-" + place);
  var acts = el("div", "panelacts");
  acts.append(button("Cancel"), button("Save", "go"));
  var fieldline = el("div", "calfieldline");
  fieldline.append(dateField("Shoot date"));
  if (place === "button") {
    var open = button("", "calopen on");
    open.setAttribute("aria-label", "Show the calendar");
    open.append(el("i"));
    var pop = el("div", "calpop");
    pop.append(calendar());
    var wrap = el("div", "popwrap");
    wrap.append(open, pop);
    fieldline.append(wrap);
  }
  if (place === "beside") {
    var left = el("div", "calleft");
    left.append(el("h6", null, "When the shoot was"), el("label", null, "Shoot date"), fieldline);
    var cols = el("div", "calcols");
    var right = el("div", "calright");
    right.append(calendar(variant.marks));
    if (variant.marks) {
      var said = el("p", "calsaid");
      if (variant.none === "say") said.append(el("span", "calnone", "Nothing booked for this client that day."));
      else if (!variant.none) said.append(el("b", null, "Side by Side concert"), el("span", null, ", booked 7:00 to 9:00 PM"));
      right.append(said);
    }
    cols.append(left, right);
    panel.append(cols, acts);
  } else {
    panel.append(el("h6", null, "When the shoot was"), el("label", null, "Shoot date"), fieldline);
    if (place === "under") panel.append(calendar());
    panel.append(acts);
  }
  holder.append(panel);
  return holder;
}

function buildScreen(variant) {
  window.__pickDay = variant.day;
  var model = InvoiceDrawing.of(window.DESIGN_FIXTURE, "waiting");
  model.overlay = calendarPanel(window.DESIGN_FIXTURE, variant.place, variant);
  return InvoiceDrawing.screen(model);
}
