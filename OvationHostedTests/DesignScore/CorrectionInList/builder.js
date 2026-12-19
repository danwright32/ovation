// A correction in the invoice list (ovation#1003). Two parts of the list's own screen: the
// row of a sent invoice with a correction, whose action column says the correction's next
// step, and the first line of the sidebar's foot once a send has been unconfirmed an hour.
function el(t, c, x) { var n = document.createElement(t); if (c) n.className = c; if (x !== undefined) n.textContent = x; return n; }

function buildScreen(variant) {
  if (variant.part === "foot") {
    var line = el("div", "fault");
    var read = el("button", "read", "Read"); read.type = "button";
    line.append(el("b", null, variant.short), read);
    return line;
  }
  var r = window.DESIGN_FIXTURE.row;
  var n = el("div", "row");
  var who = el("div", "who");
  who.append(el("div", "client", r.c), el("div", "sub", r.s));
  var end = el("div", "end");
  end.append(el("span", "act", variant.act));
  n.append(who, el("div", "when", r.d), el("div", "num", r.n), el("div", "amt", r.a), end);
  return n;
}
