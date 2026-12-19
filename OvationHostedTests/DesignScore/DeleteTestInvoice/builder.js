// Draws the veil and the Delete test invoice confirmation in the settled cancel panel's own
// classes, title and buttons fixed. The one variable is what the panel says under its title.
function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; }
function button(text, cls) { var b = el("button", cls, text); b.type = "button"; return b; }

function buildScreen(variant) {
  var F = window.DESIGN_FIXTURE;
  var holder = el("div");
  holder.append(el("div", "newveil"));
  var panel = el("div", "newpanel askpanel cancelask");
  holder.append(panel);
  panel.append(el("h6", null, "Delete test invoice " + F.number + "?"));
  if (variant.says === "removed") panel.append(el("p", null, "It and its sent email record are removed for good."));
  if (variant.says === "number") panel.append(el("p", null, "It and its sent email record are removed for good, and the next invoice is numbered " + F.number + "."));
  var acts = el("div", "panelacts");
  acts.append(button("Keep it"), button("Delete it", "go harm"));
  panel.append(acts);
  return holder;
}
