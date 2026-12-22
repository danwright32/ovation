// Draws a draft made from scratch (ovation#937) in a store that holds no client, with
// the client list open under Choose, in the settled invoice window's own classes. The
// list is the app's one popup list; with nothing to list it says why, and offers a way
// to the Clients screen.
function el(tag, cls, text) {
  var e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
}
function button(text, cls) { var b = el("button", cls, text); b.type = "button"; return b; }

function word(text) { return button(text, "aword"); }

function emptyList(variant) {
  var list = el("div", "poplist emptylist");
  list.append(el("p", "emptysays", variant.says));
  list.append(el("div", "tsep"));
  list.append(button("Go to Clients", "plast golink"));
  return list;
}

function heading(variant) {
  var hd = el("div", "invhd");
  var who = el("div");
  var name = el("div", "whoname");
  var anchor = el("span", "anchor");
  anchor.append(word("Choose"), emptyList(variant));
  name.append(el("h5", null, "No client"), anchor);
  var sub = el("div", "invshoot");
  sub.append(word("Choose a kind"), el("span", "comma", ", "), word("Set the date of the work"));
  who.append(name, sub);
  var right = el("div", "hdright");
  right.append(el("div", "invstate", "Draft"));
  hd.append(who, right);
  return hd;
}

// The draft's foot, drawn as the sent invoice actions design draws a draft's (ovation#1080):
// with no date of the work yet there is no invoice date, so it reads Due, Set a date, then Review.
function foot() {
  var f = el("div", "invfoot");
  var when = el("div", "invwhen");
  var pop = el("span", "popwrap");
  pop.append(button("Set a date", "duebtn"));
  when.append(el("span", null, "Due "), pop);
  var acts = el("div", "acts");
  var w = el("div", "sendwrap"); w.append(el("div", "invact", "Review"));
  acts.append(w);
  f.append(when, acts);
  return f;
}

function buildScreen(variant) {
  var inv = el("div", "inv");
  var box = el("div", "invlines");
  var hd = el("div", "lhd");
  hd.append(el("div", null, "Description"), el("div", "fig", "Hours"), el("div", "fig", "Rate"),
            el("div", "fig", "Amount"));
  box.append(hd, button("Add a line", "laddbtn"));
  inv.append(heading(variant), box,
             el("div", "footwarn", "Waiting on the date of the work, which is this invoice's date."), foot());
  return inv;
}
