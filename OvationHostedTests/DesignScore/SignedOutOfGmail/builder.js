var SignedOut = (function () {
  function el(tag, cls, text) {
    var n = document.createElement(tag);
    if (cls) n.className = cls;
    if (text !== undefined) n.textContent = text;
    return n;
  }
  function word(cls, text) { var b = el("button", cls, text); b.type = "button"; return b; }

  var READ = "I have read this";
  var SAYS = "Ovation is not signed in to Gmail, so it cannot look in the Sent folder for an email it lost touch "
    + "with while sending. Sign in and it looks straight away.";
  function states(F) {
    return {
    atRest: { name: "Gmail signed out", says: SAYS, words: ["Sign in", READ] },
    waiting: { name: "Gmail signed out", says: SAYS, waits: "Waiting on Google in your browser, " + F.waitedSeconds + "s" },
    looking: { name: "Gmail signed out", waits: "Looking, " + F.lookedSeconds + "s",
      says: "You are signed in to Gmail. Ovation is looking in the Sent folder for the email it lost touch with while "
        + "sending." },
    didNotFinish: { name: "Gmail signed out", words: ["Sign in", READ],
      says: "Signing in to Gmail did not finish. " + F.whyItDidNotFinish },
    couldNotLook: { name: "Gmail not reached", words: [READ],
      says: "You are signed in to Gmail, but Ovation could not reach it to look for the email it lost touch with. "
        + "It tries again every hour." }
    };
  }
  function actions(words) {
    var acts = el("div", "popacts");
    words.forEach(function (text) {
      acts.append(word(text === READ && words.length > 1 ? "railack secondword" : "railack", text));
    });
    return acts;
  }

  function body(state) {
    var parts = [el("div", "railsay", state.says)];
    if (state.waits) parts.push(el("div", "railwait", state.waits));
    if (state.words) parts.push(actions(state.words));
    return parts;
  }

  function placeRead(variant, element) {
    var pop = element.querySelector(".railpop");
    var app = element.closest(".app");
    var opener = variant.list ? app.querySelector(".more") : element.querySelector(".opens");
    var side = app.querySelector(".side");
    var a = app.getBoundingClientRect(), r = opener.getBoundingClientRect();
    var mid = r.top + r.height / 2 - a.top;
    var h = pop.getBoundingClientRect().height;
    var top = Math.max(12, Math.min(mid - h + 30, a.height - h - 12));
    var edge = Math.max(r.right, side.getBoundingClientRect().right);
    pop.style.left = Math.round(edge - a.left + 10) + "px";
    pop.style.top = Math.round(top) + "px";
    pop.querySelector(".railarrow").style.top = Math.round(mid - top - 7) + "px";
  }

  function build(variant) {
    var F = window.DESIGN_FIXTURE;
    var state = states(F)[variant.state];
    if (!state) throw new Error("No state called " + variant.state);
    var box = el("div", "signedoutfoot");
    var line = el("div", "fault");
    var read = word("read opens", "Read");
    read.setAttribute("aria-expanded", String(!variant.list));
    line.append(el("b", null, state.name), read);

    var pop = el("div", "railpop");
    pop.setAttribute("role", "dialog");
    pop.setAttribute("aria-label", variant.list ? "Everything open" : state.name);
    if (variant.list) {
      [state].concat(F.othersOpen.map(function (it) {
        return { name: it.name, says: it.says, words: [READ] };
      })).forEach(function (open) {
        var entry = el("div", "railitem");
        entry.append(el("div", "railname", open.name));
        entry.append.apply(entry, body(open));
        pop.append(entry);
      });
    } else {
      pop.append.apply(pop, body(state));
    }
    pop.append(el("div", "railarrow"));
    box.append(line, pop);
    return box;
  }

  return { build: build, placeRead: placeRead };
}());

function buildScreen(variant) { return SignedOut.build(variant); }
function screenShown(variant, element) { SignedOut.placeRead(variant, element); }
