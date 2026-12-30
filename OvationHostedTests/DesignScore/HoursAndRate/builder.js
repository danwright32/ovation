function buildScreen(variant) {
  var F = window.DESIGN_FIXTURE;
  var dated = variant.moment !== "new", done = variant.moment === "done";
  return InvoiceDrawing.screen({
    client: F.client,
    scratch: { choose: F.choose, words: [dated ? F.date : F.askDate] },
    state: F.state,
    written: done ? [F.written] : [],
    adding: done ? null : { type: F.hourly, hours: "", rate: F.rate },
    addLine: true,
    sums: done ? F.sums : null,
    warning: !dated ? F.waitsOnDate : !done ? F.waitsOnHours : null,
    foot: { dated: dated ? "Dated " + F.date + ", due " : "Due ", due: dated ? F.due : F.askDue, primary: "Review" }
  });
}
