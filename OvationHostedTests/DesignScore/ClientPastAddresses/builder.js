// Draws the client page's invoice rows into the slot, as settled for the client history, and puts
// the client's past addresses listed under the address invoices go to now, as round 1 settled.
// Remove asks first, in its line, as round 2 settled. The one variable is how far to go: the list
// as asked, or the list that also says why an address looks like a mistake.
function el(t, c, x) { var n = document.createElement(t); if (c) n.className = c; if (x !== undefined) n.textContent = x; return n; }

function buildScreen(variant) {
  var list = el("div", "ivlist");
  window.DESIGN_FIXTURE.invoices.forEach(function (iv) {
    var r = el("button", "drow opens mark-chevron");
    r.type = "button";
    r.setAttribute("aria-label", "Open invoice " + iv.n + ", " + iv.s);
    r.append(el("div", "dnum", iv.n), el("div", "dsub", iv.s), el("div", "dwhen", iv.d), el("div", "damt", iv.amt), el("div", "dsaid", iv.w), el("div", "dgo", "\u203A"));
    list.append(r);
  });
  return list;
}

function pressedLine(p, after) {
  var line = el("div", "pastline pressed");
  if (after === "confirm") {
    line.append(el("span", "pastaddr", p.addr), el("span", "pastask", "Remove it? Its " + p.sent + " will count as a test send."));
    var yes = el("button", "act pastrm", "Remove"); yes.type = "button";
    var no = el("button", "act pastkeep", "Keep"); no.type = "button";
    var acts = el("span", "pastacts"); acts.append(yes, no); line.append(acts);
  } else {
    line.append(el("span", "pastgone", "Removed " + p.addr + ". Its " + p.sent + " now counts as a test send."));
    var undo = el("button", "act pastundo", "Undo"); undo.type = "button";
    line.append(undo);
  }
  return line;
}

var pressed = null;
var hints = false;

function pastLines(doc) {
  var box = el("div", "pastlist");
  window.DESIGN_FIXTURE.past.forEach(function (p, i) {
    if (i === 0 && pressed) { box.append(pressedLine(p, pressed)); return; }
    var line = el("div", "pastline");
    line.append(el("span", "pastaddr", p.addr), el("span", "pastsent", (hints && p.why ? p.why + ", " : "") + p.sent));
    var rm = el("button", "act pastrm", "Remove");
    rm.type = "button";
    rm.setAttribute("aria-label", "Remove " + p.addr);
    line.append(rm);
    box.append(line);
  });
  return box;
}

function screenShown(variant, element) {
  var doc = element.ownerDocument;
  var old = doc.querySelector(".pastfact");
  if (old) old.remove();
  var facts = doc.querySelector(".facts");
  var first = facts.querySelector(".fact");
  var fact = el("div", "fact pastfact");
  fact.append(el("span", "flabel", "Used before"));
  var val = el("span", "fval pasthold");
  pressed = variant.after;
  hints = !!variant.hints;
  var lines = pastLines(doc);
  if (variant.place === "count") {
    var btn = el("button", "termbtn pastcount", window.DESIGN_FIXTURE.past.length + " addresses");
    btn.type = "button";
    btn.setAttribute("aria-expanded", variant.open ? "true" : "false");
    lines.hidden = !variant.open;
    btn.addEventListener("click", function () {
      var open = btn.getAttribute("aria-expanded") !== "true";
      btn.setAttribute("aria-expanded", open ? "true" : "false");
      lines.hidden = !open;
    });
    val.append(btn, lines);
  } else {
    val.append(lines);
  }
  fact.append(val);
  first.after(fact);
}
