function el(tag, cls, text) {
  var e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
}

function button(text, cls) {
  var b = el("button", cls, text);
  b.type = "button";
  return b;
}

function cancelPanel(F, variant) {
  var holder = el("div");
  holder.append(el("div", "newveil"));
  var panel = el("div", "newpanel askpanel cancelask");
  holder.append(panel);
  panel.append(el("h6", null, "Cancel invoice " + F.number + "?"));

  var keep = button("Keep it");
  var cancel = button("Cancel it", "go harm");
  var redraft = button("Cancel and redraft", variant.place === "line" ? "redraftline" : "go");

  if (variant.place === "line") {
    var line = el("p", "redraftrow");
    line.append(redraft);
    panel.append(line);
  }

  var acts = el("div", "panelacts");
  if (variant.place === "middle") acts.append(keep, redraft, cancel);
  else if (variant.place === "last") acts.append(keep, cancel, redraft);
  else acts.append(keep, cancel);
  panel.append(acts);
  return holder;
}

function buildScreen(variant) {
  var F = window.DESIGN_FIXTURE;
  var model = InvoiceDrawing.of(F, "sent");
  model.overlay = cancelPanel(F, variant);
  return InvoiceDrawing.screen(model);
}
