var LAUNCH_DAY = "Confirm Ovation's launch day in Settings, under Bookings, first. Work before that day "
  + "is billed in QuickBooks, and sending it from here would bill the client twice.";

function buildScreen(variant) {
  var model = InvoiceDrawing.of(window.DESIGN_FIXTURE, "sent");
  if (!variant.narrow) return InvoiceDrawing.screen(model);
  model.history.open = true;
  if (!variant.warning) return InvoiceDrawing.screen(model);
  model.state = "Draft";
  model.sums.rows = model.sums.rows.slice(0, 3);
  model.history.entries = model.history.entries.slice(0, 1);
  model.foot = { dated: model.foot.dated, due: model.foot.due, dueBox: true,
                 actions: ["Record a payment"], primary: "Review" };
  model.warning = LAUNCH_DAY;
  return InvoiceDrawing.screen(model);
}
