// ovation#1012, round 1: where Dan's Gmail signature sits in the review sheet's Message field.
// The message and the signature are the same in every option; only the signature's place moves.
var MESSAGE = window.DESIGN_FIXTURE.message;
var SIGNATURE = window.DESIGN_FIXTURE.signature;

function el(tag, cls, text) {
  var e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
}
function signature(cls) {
  var s = el("div", "sig " + cls);
  SIGNATURE.forEach(function (line, i) { s.append(el("div", i === 0 ? "signame" : "sigline", line)); });
  return s;
}
function box() {
  var b = el("textarea", "rs-msgedit");
  b.value = MESSAGE;
  b.rows = 9;
  return b;
}
function buildScreen(variant) {
  var f = el("div", "sigfield");
  f.append(el("div", "rs-lab", "Message"));
  if (variant.place === "inside") {
    var frame = el("div", "siginside");
    var b = box(); b.className = "rs-msgedit siginbox";
    frame.append(b, signature("sigin"));
    f.append(frame);
  } else if (variant.place === "under") {
    f.append(box(), signature("sigunder"));
  } else {
    f.append(box());
    var own = el("div", "sigown");
    own.append(el("div", "rs-lab", "Signature"), signature("sigplain"));
    f.append(own);
  }
  return f;
}
function screenShown(variant, element) {
  var scroller = element.closest(".rs-sheetin");
  if (scroller) scroller.scrollTop = scroller.scrollHeight;
}
// Round 2: how far. The ambitious signature is drawn as Gmail draws it: its mark, its formatting
// and its link, so what is approved is what arrives.
function richSignature() {
  var s = el("div", "sig sigin sigrich");
  var mark = el("div", "sigmark");
  mark.append(el("span", "sigdw", "DW"), el("span", "sigslash", "/"), el("span", "sigwords", "DAN WRIGHT"));
  var name = el("div", "signame", "Dan Wright");
  var co = el("div", "sigline", "Dan Wright Photography");
  var link = el("a", "siglink", "danwrightphotography.com");
  link.href = "#";
  var l = el("div", "sigline"); l.append(link);
  s.append(mark, name, co, l);
  return s;
}
var plainBuild = buildScreen;
buildScreen = function (variant) {
  var f = plainBuild({ place: "inside" });
  if (variant.rich) {
    var old = f.querySelector(".sigin");
    old.replaceWith(richSignature());
  }
  return f;
};
// Round 3: where the sheet says the signature could not be read. Send is refused in both.
var SAID = window.DESIGN_FIXTURE.refused;
var richBuild = buildScreen;
buildScreen = function (variant) {
  var f = richBuild({ rich: true });
  if (!variant.refused) return f;
  var sig = f.querySelector(".sigin");
  if (variant.refused === "box") {
    var held = el("div", "sig sigin sigheld");
    held.append(el("span", null, SAID + " "));
    var again = el("button", "sigagain", "Try again"); again.type = "button";
    held.append(again);
    sig.replaceWith(held);
  } else {
    sig.remove();
    f.querySelector(".siginbox").style.borderRadius = "5px";
  }
  return f;
};
function screenShown(variant, element) {
  var scroller = element.closest(".rs-sheetin");
  if (scroller) scroller.scrollTop = scroller.scrollHeight;
  var sheet = element.closest(".rs-sheet");
  if (!sheet || !variant.refused || sheet.dataset.refusedDrawn) return;
  sheet.dataset.refusedDrawn = "1";
  var send = sheet.querySelector(".rs-send");
  send.classList.add("off"); send.disabled = true; send.title = SAID;
  if (variant.refused === "band") {
    var band = el("div", "rs-band warn");
    band.append(el("span", null, SAID));
    var again = el("button", "rs-ok", "Try again"); again.type = "button";
    band.append(again);
    sheet.querySelector(".rs-bar").after(band);
  }
}

// Round 4: the three states together. Loading draws the signature's shape while it is fetched.
var refusedBuild = buildScreen;
buildScreen = function (variant) {
  if (variant.state !== "loading") return refusedBuild(variant);
  var f = refusedBuild({});
  var bones = el("div", "sig sigin sigbones");
  [70, 110, 150, 170].forEach(function (w) { var b = el("div", "bone"); b.style.width = w + "px"; bones.append(b); });
  f.querySelector(".sigin").replaceWith(bones);
  return f;
};
var refusedShown = screenShown;
screenShown = function (variant, element) {
  refusedShown(variant, element);
  if (variant.state !== "loading") return;
  var sheet = element.closest(".rs-sheet");
  var send = sheet && sheet.querySelector(".rs-send");
  if (send) { send.classList.add("off"); send.disabled = true; send.title = "Waiting on your signature."; }
};
