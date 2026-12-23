function accepted(F, says, words) {
  var model = InvoiceDrawing.of(F, "sent");
  model.band = { says: says, words: words };
  model.foot.dueFixed = true;
  model.foot.actions = [];
  model.foot.primary = null;
  return model;
}

function buildScreen(variant) {
  var F = window.DESIGN_FIXTURE;
  var model;
  switch (variant.state) {
    case "applied":
    case "again":
      model = InvoiceDrawing.of(variant.state === "again" ? Object.assign({}, F, F.again) : F, "sent");
      model.history.open = true;
      break;
    case "trying":
      model = accepted(F, "Putting the charges of the correction to invoice " + F.number + " on the invoice.", []);
      break;
    case "failed":
      model = accepted(F, "Correction to invoice " + F.number + " went out on " + F.attemptOn
        + ". Ovation could not put its charges on the invoice: there was no room left on the disk. "
        + "Last tried 3:42 PM.", ["Try again"]);
      break;
    default: throw new Error("No state called " + variant.state);
  }
  return InvoiceDrawing.screen(model);
}

function screenShown() {}
