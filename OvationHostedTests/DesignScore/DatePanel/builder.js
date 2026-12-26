var BOOKED = ["8", "22", "29"];

function el(tag, cls, text) {
  var e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text != null) e.textContent = text;
  return e;
}

function markBookings(drawn, F, day) {
  drawn.querySelectorAll(".calday:not(.out)").forEach(function (cell) {
    if (BOOKED.indexOf(cell.textContent) >= 0) cell.classList.add("booked");
  });
  if (day !== 29) return;
  var said = el("p", "calsaid");
  said.append(el("b", null, F.shootName), el("span", null, ", booked 7:00 to 9:00 PM"));
  drawn.querySelector(".calright").append(said);
}

function buildScreen(variant) {
  var F = window.DESIGN_FIXTURE;
  var model = InvoiceDrawing.of(F, "waiting");
  model.overlay = InvoiceDrawing.datePanel("When the shoot was", "Shoot date", { year: 2026, month: 8, day: variant.day });
  markBookings(model.overlay, F, variant.day);
  return InvoiceDrawing.screen(model);
}
