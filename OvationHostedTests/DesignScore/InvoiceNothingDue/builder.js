// The head of the invoice page the client receives, for a correction that comes to nothing
// (ovation#1059). The one variable is whether the due date stays under Amount due.
function buildScreen(variant) {
  var F = window.DESIGN_FIXTURE;
  var box = document.createElement("div");
  function div(cls, text) { var d = document.createElement("div"); d.className = cls; d.textContent = text; return d; }
  box.append(div("lbl", "Amount due"), div("big", F.amountDue));
  if (variant.date) box.append(div("muted", F.dueLine));
  return box;
}
