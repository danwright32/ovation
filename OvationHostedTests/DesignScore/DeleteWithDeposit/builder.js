// Draws the veil and the Delete this draft panel for a draft holding a deposit, in the
// settled panel's own classes (newveil, newpanel askpanel, panelacts, go harm) and the
// payment sheet's own controls (payform, plab, pval, pmeth, dpick). Every click handler
// closes over its own option's state, so options never redraw each other.
function money(n) {
  return n.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
}

function el(tag, cls, text) {
  var e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
}

function buildScreen(variant) {
  var F = window.DESIGN_FIXTURE;
  var state = { answer: variant.answer || null, amount: variant.amount || money(F.deposit.amount), on: F.today, method: F.deposit.method };
  var holder = el("div");
  holder.append(el("div", "newveil"));
  var panel = el("div", "newpanel askpanel money");
  holder.append(panel);

  function typedAmount() {
    var n = parseFloat(String(state.amount).replace(/[$,]/g, ""));
    return isFinite(n) && n > 0 ? Math.round(n * 100) / 100 : null;
  }

  function draw() {
    panel.replaceChildren();
    panel.append(el("h6", null, "Delete this draft"));
    var says = el("p");
    says.append(el("span", null, F.client + " will not be billed for "), el("b", null, F.shoot),
                el("span", null, ". This draft is deleted and does not come back."));
    panel.append(says);

    var asks = el("p");
    if (variant.far === "ambitious") {
      asks.append(el("span", null, F.clientShort + " paid a "), el("b", null, "$" + money(F.deposit.amount) + " deposit"),
                  el("span", null, " by " + F.deposit.method + " on " + F.deposit.on + ". What happened to it?"));
    } else {
      asks.append(el("span", null, "A "), el("b", null, "$" + money(F.deposit.amount) + " deposit"),
                  el("span", null, " was paid against it. What happened to the money?"));
    }
    panel.append(asks);

    var choose = el("div", "pmeth moneychoice");
    choose.setAttribute("role", "group");
    choose.setAttribute("aria-label", "The deposit");
    var answers = [["kept", F.clientShort + " keeps it"], ["refunded", "It was refunded"]];
    if (variant.order === "refund-first") answers.reverse();
    answers.forEach(function (c) {
      var b = el("button", "dpick", c[1]);
      b.type = "button";
      b.setAttribute("aria-pressed", String(state.answer === c[0]));
      b.addEventListener("click", function () { state.answer = c[0]; draw(); });
      choose.append(b);
    });
    panel.append(choose);

    if (state.answer === "refunded") {
      var form = el("div", "payform");
      var amount = el("input", "pval pamt");
      amount.type = "text";
      amount.value = state.amount;
      amount.setAttribute("aria-label", "Amount refunded");
      amount.addEventListener("input", function () { state.amount = amount.value; drawAfter(); });
      var date = el("input", "pval pdate");
      date.type = "text";
      date.value = state.on;
      date.setAttribute("aria-label", "Refunded on");
      var methods = el("div", "pmeth");
      methods.setAttribute("role", "group");
      methods.setAttribute("aria-label", "Refunded by");
      F.methods.forEach(function (m) {
        var b = el("button", "dpick", m);
        b.type = "button";
        b.setAttribute("aria-pressed", String(state.method === m));
        b.addEventListener("click", function () { state.method = m; draw(); });
        methods.append(b);
      });
      form.append(el("span", "plab", "Amount"), amount, el("span", "plab", "Refunded"), date,
                  el("span", "plab", "By"), methods);
      panel.append(form);
    }

    var after = el("p", "moneyafter");
    panel.append(after);

    var acts = el("div", "panelacts");
    var why = el("span", "pwhy");
    var keep = el("button", null, "Keep it");
    keep.type = "button";
    var go = el("button", "go harm");
    go.type = "button";
    acts.append(why, keep, go);
    panel.append(acts);

    function drawAfter() {
      var n = typedAmount();
      var ready = state.answer === "kept" || (state.answer === "refunded" && n !== null && n <= F.deposit.amount);
      go.setAttribute("aria-disabled", String(!ready));
      go.classList.toggle("off", !ready);
      why.textContent = "";
      after.textContent = "";
      after.hidden = true;
      if (state.answer === null) {
        why.textContent = "Say what happened to the deposit.";
      } else if (state.answer === "refunded" && n === null) {
        why.textContent = "Needs an amount.";
      } else if (state.answer === "refunded" && n > F.deposit.amount) {
        why.textContent = "More than the $" + money(F.deposit.amount) + " that arrived.";
      }
      if (variant.far === "ambitious") {
        go.textContent = state.answer === "refunded" ? "Delete and record the refund"
          : state.answer === "kept" ? "Delete and keep it on " + F.clientShort : "Delete it";
        if (ready) {
          var rest = state.answer === "kept" ? F.deposit.amount : Math.round((F.deposit.amount - n) * 100) / 100;
          var parts = [];
          if (state.answer === "refunded") parts.push("$" + money(n) + " goes back by " + state.method + " on " + state.on + ".");
          if (rest > 0) {
            parts.push((state.answer === "refunded" ? "The other $" + money(rest) : "The $" + money(rest)) + " stays on "
                       + F.clientShort + ", who will be holding $" + money(F.heldBefore + rest)
                       + " for their next invoice.");
          } else {
            parts.push("Nothing stays on " + F.clientShort + ".");
          }
          after.textContent = parts.join(" ");
          after.hidden = false;
        }
      } else {
        go.textContent = "Delete it";
      }
    }
    drawAfter();
  }

  draw();
  return holder;
}
