function el(tag, cls, text) {
  var e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
}
function button(text, cls) { var b = el("button", cls, text); b.type = "button"; return b; }


function emptyList(variant) {
  var list = el("div", "poplist emptylist");
  list.append(el("p", "emptysays", variant.says));
  list.append(el("div", "tsep"));
  list.append(button("Go to Clients", "plast golink"));
  return list;
}

function buildScreen(variant) {
  var F = window.DESIGN_FIXTURE;
  return InvoiceDrawing.screen({
    client: F.client,
    scratch: { choose: F.choose, list: emptyList(variant), words: F.words },
    state: F.state,
    adding: { type: F.hourly, hours: "", rate: F.rate },
    warning: F.waitsOn,
    foot: { dated: "Due ", due: "Set a date", primary: "Review" }
  });
}
