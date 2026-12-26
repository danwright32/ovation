var WhichSendWent = (function () {
  function el(tag, cls, text) {
    var n = document.createElement(tag);
    if (cls) n.className = cls;
    if (text !== undefined) n.textContent = text;
    return n;
  }
  function word(text) { var b = el("button", "heldback", text); b.type = "button"; return b; }

  var ANSWER = "The client has this one";

  function name(send) { return send.at + " send"; }

  function band(F) {
    return "Gmail's Sent folder shows invoice " + F.number + " went out on " + F.foundOn
      + ". You marked two sends of it unsent, and Ovation cannot tell which one went. "
      + "The PDF on the email in Gmail shows which total the client has.";
  }

  function choosing(F) {
    var overlay = InvoiceDrawing.asking("Which one does the client have?", null, [["Cancel"]]);
    var panel = overlay.querySelector(".askpanel");
    panel.classList.add("whichask");
    F.sends.forEach(function (send) {
      var row = el("div", "whichrow");
      row.append(el("span", "which", "The " + name(send) + ", for " + send.total), word("Open PDF"), word(ANSWER));
      panel.insertBefore(row, panel.querySelector(".panelacts"));
    });
    return overlay;
  }

  function askingFirst(F, send) {
    return InvoiceDrawing.asking("The client has the " + name(send) + "?",
      "Invoice " + F.number + " becomes sent, for " + send.total
      + ". If that is the wrong one, only a correction sent to the client can change it.",
      [["Cancel"], [ANSWER, "go"]]);
  }

  function build(variant) {
    var F = window.DESIGN_FIXTURE;
    var model = InvoiceDrawing.of(F, "unanswered");
    model.band = { says: band(F) };
    model.foot.actions = ["Say which one went"];
    switch (variant.panel) {
      case "none": break;
      case "choosing": model.overlay = choosing(F); break;
      case "askingFirst": model.overlay = askingFirst(F, F.sends[0]); break;
      default: throw new Error("No panel called " + variant.panel);
    }
    return InvoiceDrawing.screen(model);
  }

  return { build: build };
}());

function buildScreen(variant) { return WhichSendWent.build(variant); }
