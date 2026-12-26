// ovation#1231, round 2: the row Dan chose in round 1, in each of its states.
var F = window.DESIGN_FIXTURE;
function el(tag, cls, text) {
  var e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
}
function button(text, cls) { var b = el("button", cls, text); b.type = "button"; return b; }
function field(value, bad) {
  var i = el("input", "cpfield" + (bad ? " bad" : "")); i.type = "text"; i.value = value;
  i.setAttribute("aria-label", "Copy to");
  return i;
}
function listed(address) {
  var row = el("div", "cprow");
  var remove = button("Remove", "cpremove"); remove.setAttribute("aria-label", "Remove " + address);
  row.append(el("div", "rs-addr", address), remove);
  return row;
}
function buildScreen(variant) {
  var f = el("div");
  f.append(el("div", "rs-lab", "Copy to"));
  (variant.copied || []).forEach(function (k) { f.append(listed(F[k])); });
  if (variant.typing) f.append(field(F[variant.typing], variant.typing === "bad"));
  else f.append(button("Add someone", "rs-add"));
  if (variant.typing === "bad") f.append(el("div", "rs-needs", F.said));
  return f;
}
function screenShown(variant, element) {
  var sheet = element.closest(".rs-sheet");
  var send = sheet && sheet.querySelector(".rs-send");
  if (!send || variant.typing !== "bad") return;
  send.classList.add("off"); send.disabled = true; send.title = F.said;
}
