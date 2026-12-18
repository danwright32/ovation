// Draws the client page's invoice rows into the captured page's slot, each row a control that
// opens its invoice. The one variable is what shows at rest that a row opens.
function el(t, c, x) { var n = document.createElement(t); if (c) n.className = c; if (x !== undefined) n.textContent = x; return n; }

function buildScreen(variant) {
  var list = el("div", "ivlist");
  window.DESIGN_FIXTURE.invoices.forEach(function (iv) {
    var r = el("button", "drow opens mark-" + variant.mark);
    r.type = "button";
    r.setAttribute("aria-label", "Open invoice " + iv.n + ", " + iv.s);
    var num = el("div", "dnum", iv.n);
    var sub = el("div", "dsub", iv.s);
    if (variant.mark === "number") num.classList.add("linked");
    if (variant.mark === "name") sub.classList.add("linked");
    r.append(num, sub, el("div", "dwhen", iv.d), el("div", "damt", iv.amt), el("div", "dsaid", iv.w));
    if (variant.mark === "chevron") r.append(el("div", "dgo", "›"));
    list.append(r);
  });
  return list;
}
