var LostFirstSend = (function () {
  function el(tag, cls, text) {
    var n = document.createElement(tag);
    if (cls) n.className = cls;
    if (text !== undefined) n.textContent = text;
    return n;
  }

  var HOURLY = " and marks the invoice sent if the email is there.";

  function whatALookShowed(look, number) {
    switch (look.kind) {
      case "notFound":
        return "It last looked in Gmail's Sent folder at " + look.when + " and did not find it. It looks again every hour" + HOURLY;
      case "notFoundLongAgo":
        return "It last looked in Gmail's Sent folder on " + look.when
          + " and did not find it, and has not been able to look since. It tries again every hour" + HOURLY;
      case "notYet":
        return "It has not looked in Gmail's Sent folder yet. It tries every hour" + HOURLY;
      case "numberShared":
        return "Another invoice also carries the number " + number
          + ", so Ovation cannot tell from Gmail which of them an email was for, and is not looking for this one."
          + " It will look once the other invoice is canceled.";
      default: throw new Error("No look called " + look.kind);
    }
  }

  function ifItNeverWent(look) {
    return look.kind === "numberShared" ? " If this one never went out, " : " If it never went out, ";
  }

  function read(L, look) {
    return "Ovation began sending invoice " + L.number + ", " + L.client
      + ", over an hour ago and lost touch with Gmail before learning whether it went out. "
      + whatALookShowed(look, L.number) + ifItNeverWent(look) + "open the invoice and mark it unsent.";
  }

  function couldNotRecord(number, client, on) {
    return "Gmail's Sent folder shows invoice " + number + (client ? ", " + client + "," : "") + " went out on " + on
      + ", but Ovation could not record it as sent. It tries again every hour.";
  }

  function mayHaveGoneOut(F, look) {
    return InvoiceDrawing.of(Object.assign({}, F, {
      whatTheLookSays: whatALookShowed(look, F.number) + ifItNeverWent(look) + "mark it unsent."
    }), "unanswered");
  }

  function foundButNotRecorded(F) {
    var model = InvoiceDrawing.of(F, "unanswered");
    model.band = { says: couldNotRecord(F.number, null, F.attemptOn) };
    model.foot.actions = [];
    return model;
  }

  function askingToMarkUnsent(F) {
    return InvoiceDrawing.asking("Mark unsent?",
      "Invoice " + F.number + " goes back to being a draft and keeps its number. "
      + "If it did reach the client, sending it again sends the same invoice twice.",
      [["Cancel"], ["Mark unsent", "go harm"]]);
  }

  function asItStandsNow(F) {
    var G = JSON.parse(JSON.stringify(F));
    G.figures = F.found.figures;
    G.extra = F.found.extra;
    G.history = F.found.history;
    G.sentOn = F.found.sentOn;
    G.sentTotal = F.found.sentTotal;
    return G;
  }

  function foundAfterMarkedUnsent(F) {
    var G = asItStandsNow(F);
    G.owedOnceSent = F.found.figures.total;
    var waiting = InvoiceDrawing.of(G, "waiting");
    waiting.band.words = ["Remind"];
    return waiting;
  }

  function foundWithChargesNotKept(F) {
    var sent = InvoiceDrawing.of(asItStandsNow(F), "sent");
    sent.band = {
      says: "Invoice " + F.number + " was marked unsent, and Gmail now shows it did go out on " + F.found.sentOn
        + ". Ovation did not keep what that email charged, so this page may differ from the PDF the client has.",
      words: ["Open the PDF that went"]
    };
    return sent;
  }

  function problemsLine(short, sentence) {
    var box = el("div", "lostsendfoot");
    var line = el("div", "fault");
    var word = el("button", "read", "Read");
    word.type = "button";
    word.setAttribute("aria-expanded", "true");
    line.append(el("b", null, short), word);
    var pop = el("div", "railpop");
    pop.setAttribute("role", "dialog");
    pop.setAttribute("aria-label", short);
    var ack = el("button", "railack", "I have read this");
    ack.type = "button";
    pop.append(el("div", "railsay", sentence), ack, el("div", "railarrow"));
    box.append(line, pop);
    return box;
  }

  function placeRead(element) {
    var pop = element.querySelector(".railpop");
    if (!pop) return;
    var word = element.querySelector(".read");
    var app = element.closest(".app");
    var side = app.querySelector(".side");
    var a = app.getBoundingClientRect(), r = word.getBoundingClientRect();
    var mid = r.top + r.height / 2 - a.top;
    var h = pop.getBoundingClientRect().height;
    var top = Math.max(12, Math.min(mid - h + 30, a.height - h - 12));
    var edge = Math.max(r.right, side.getBoundingClientRect().right);
    pop.style.left = Math.round(edge - a.left + 10) + "px";
    pop.style.top = Math.round(top) + "px";
    pop.querySelector(".railarrow").style.top = Math.round(mid - top - 7) + "px";
  }

  function inTheList(F, variant) {
    var L = F.inTheList;
    switch (variant.list) {
      case "row": return el("span", "act", "Did it go?");
      case "unconfirmed": return problemsLine("Send unconfirmed", read(L, F.looks[variant.look]));
      case "notRecorded":
        return problemsLine("Send not recorded", couldNotRecord(L.number, L.client, L.foundOn));
      default: throw new Error("No part of the list called " + variant.list);
    }
  }

  function build(variant) {
    var F = window.DESIGN_FIXTURE;
    if (variant.list) return inTheList(F, variant);
    var model;
    switch (variant.invoice) {
      case "mayHaveGoneOut": model = mayHaveGoneOut(F, F.looks[variant.look]); break;
      case "foundButNotRecorded": model = foundButNotRecorded(F); break;
      case "found": model = foundAfterMarkedUnsent(F); break;
      case "foundWithChargesNotKept": model = foundWithChargesNotKept(F); break;
      default: throw new Error("No invoice called " + variant.invoice);
    }
    if (variant.asking) model.overlay = askingToMarkUnsent(F);
    return InvoiceDrawing.screen(model);
  }

  return { build: build, placeRead: placeRead };
}());

function buildScreen(variant) { return LostFirstSend.build(variant); }
function screenShown(variant, element) { LostFirstSend.placeRead(element); }
