// Draws the veil and the short cancel confirmation Dan settled ("Cancel invoice"
// and the fixture's number, with Keep it and Cancel it), in the settled panel's own classes, with
// Cancel and redraft placed where the option says. Nothing else differs between options.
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

function buildScreen(variant) {
  var F = window.DESIGN_FIXTURE;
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
