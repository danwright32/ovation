// The invoice page the client receives, for a correction that comes to nothing
// (ovation#1059) and for a total below zero with nothing paid (ovation#1102).
function buildScreen(variant) {
  var F = window.DESIGN_FIXTURE;
  var box = document.createElement("div");
  function div(cls, text) { var d = document.createElement("div"); d.className = cls; d.textContent = text; return d; }
  function span(cls, text) { var s = document.createElement("span"); if (cls) s.className = cls; s.textContent = text; return s; }
  if (variant.money) {
    F.belowZero.money.forEach(function (row, i, rows) {
      var last = i === rows.length - 1;
      var r = div(last ? "row total" : "row", "");
      r.append(span(null, row[0]), span(last ? "amt" : "num", row[1]));
      box.append(r);
    });
    return box;
  }
  box.append(div("lbl", "Amount due"), div("big", F.amountDue));
  if (variant.date) box.append(div("muted", F.dueLine));
  return box;
}
