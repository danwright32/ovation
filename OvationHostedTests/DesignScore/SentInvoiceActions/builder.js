var LAUNCH_DAY = "Confirm Ovation's launch day in Settings, under Bookings, first. Work before that day "
  + "is billed in QuickBooks, and sending it from here would bill the client twice.";

function buildScreen(variant) {
  var model = InvoiceDrawing.of(window.DESIGN_FIXTURE, "sent");
  if (!variant.narrow) {
    model.foot.actions = ["Cancel this invoice", "Remind"];
    if (variant.far === "ambitious") model.foot.actions.unshift("Edit and resend");
    return InvoiceDrawing.screen(model);
  }
  model.history.open = true;
  model.foot.narrow = true;
  if (!variant.warning) {
    model.foot.actions = ["More", "Remind"];
    return InvoiceDrawing.screen(model);
  }
  model.state = "Draft";
  model.sums.rows = model.sums.rows.slice(0, 3);
  model.history.entries = model.history.entries.slice(0, 1);
  model.foot.actions = [];
  model.foot.primary = "Review";
  model.warning = LAUNCH_DAY;
  return InvoiceDrawing.screen(model);
}
