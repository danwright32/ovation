var InvoiceDrawing = (function () {
  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text != null) e.textContent = text;
    return e;
  }
  function button(text, cls) { var b = el("button", cls, text); b.type = "button"; return b; }

  function part(tag, name, also) { return el(tag, also ? name + " " + also : name); }

  function hours(h) { return h === "" || h == null ? "" : hoursFigure(Number(h)); }

  function timeField(label, time) {
    var empty = time ? "" : " tempty";
    var shown = time || ["--", "--", "--"];
    return steppedField("tfield", label, [el("span", "tseg thour" + empty, shown[0]), el("span", "tsep", ":"),
                                          el("span", "tseg" + empty, shown[1]), el("span", "tseg tmer" + empty, shown[2])]);
  }

  function twoDigits(n) { return (n < 10 ? "0" : "") + n; }

  function dateField(label, date) {
    return steppedField("tfield datefield", label, [
      el("span", "tseg", twoDigits(date.month)), el("span", "tsep", "/"), el("span", "tseg", twoDigits(date.day)),
      el("span", "tsep", "/"), el("span", "tseg", String(date.year))]);
  }

  function steppedField(cls, label, parts) {
    var f = el("div", cls);
    var segs = el("div", "tsegs");
    parts.forEach(function (p) { segs.append(p); });
    var step = el("div", "tstep");
    var up = el("span", "up"); up.append(el("i"));
    var dn = el("span", "dn"); dn.append(el("i"));
    step.append(up, dn);
    f.append(segs, step);
    f.setAttribute("aria-label", label);
    return f;
  }

  function billed(shoot, inRow) {
    var d = el("span", "derived");
    if (shoot.needs) { d.append(el("span", "needs", shoot.needs)); return d; }
    if (inRow) { d.textContent = shoot.duration + ", billed as " + hours(shoot.hours) + " hours"; return d; }
    d.append(el("span", null, shoot.duration + ", billed as "), el("b", null, hours(shoot.hours)),
             el("span", null, " hours" + (shoot.rounded === false ? "" : ", rounded to the nearest quarter")));
    return d;
  }

  function timesInto(box, shoot, inRow) {
    if (shoot.ran) { box.append(el("span", "lab", shoot.ran), billed(shoot, inRow)); return; }
    box.append(el("span", "lab", "Ran"), timeField("Start time", shoot.start), el("span", "lab", "to"),
               timeField("End time", shoot.end), billed(shoot, inRow));
  }

  function shootRow(shoot) {
    var row = el("div", "shootrow");
    var line1 = el("div", "line1"), line2 = el("div", "line2");
    line1.append(el("span", "lab shootname", shoot.name), el("span", "lab", shoot.date), button("Change", "heldback"));
    if (shoot.remove) line1.append(button("Remove", "heldback removeshoot"));
    timesInto(line2, shoot, true);
    row.append(line1, line2);
    return row;
  }

  function who(m) {
    var box = el("div");
    var under = part("div", "invshoot");
    if (m.scratch) {
      var name = el("div", "whoname");
      var anchor = el("span", "anchor");
      anchor.append(button(m.scratch.choose, "aword"));
      if (m.scratch.list) anchor.append(m.scratch.list);
      name.append(el("h5", null, m.client), anchor);
      m.scratch.words.forEach(function (word, at) {
        if (at) under.append(el("span", "comma", ", "));
        under.append(button(word, "aword"));
      });
      box.append(name, under);
      return box;
    }
    under.append(el("span", null, m.summary));
    if (m.changeDay) under.append(button("Change", "heldback"));
    box.append(el("h5", null, m.client), under);
    return box;
  }

  function head(m) {
    var hd = part("div", "invhd");
    var row = el("div", "hdrow");
    var right = part("div", "hdright");
    right.append(el("div", "invstate", m.state));
    if (m.history) {
      var hist = button(m.history.open ? "Hide history" : "History", "histbtn");
      hist.setAttribute("aria-expanded", String(!!m.history.open));
      right.append(hist);
    }
    right.append(button("Back to the list", "backbtn"));
    row.append(who(m), right);
    hd.append(row);
    var shoots = m.shoots || [];
    if (shoots.length) {
      var times = part("div", "hdrtimes", m.shootRows ? "manytimes" : "");
      shoots.forEach(function (shoot) {
        if (m.shootRows) { times.append(shootRow(shoot)); return; }
        var pair = el("div", "hdrpair");
        timesInto(pair, shoot, false);
        times.append(pair);
      });
      hd.append(times);
    }
    return hd;
  }

  function shootLine(shoot, needsHours) {
    var r = part("div", "lrow");
    var desc = el("div", "ldesc", shoot.name);
    desc.append(el("span", "lbeneath", shoot.venue + ", " + shoot.date));
    if (shoot.hours == null) {
      var waiting = el("div", "fig pending");
      waiting.append(el("span", "needs", needsHours));
      r.append(desc, el("div", "fig pending"), el("div", "fig", shoot.rate), waiting);
      return r;
    }
    r.append(desc, el("div", "fig", hours(shoot.hours)), el("div", "fig", shoot.rate), el("div", "fig", shoot.amount));
    return r;
  }

  function writtenLine(line) {
    var r = part("div", "lrow");
    var desc;
    if (line.change) {
      desc = el("div", "ldesc corrdesc");
      desc.append(el("span", null, line.name), button("Change", "heldback"));
    } else {
      desc = el("div", "ldesc", line.name);
    }
    r.append(desc, el("div", "fig", hours(line.hours)), el("div", "fig", line.rate || ""), el("div", "fig", line.amount));
    return r;
  }

  function lineField(cls, label, value) {
    var field = el("input", cls);
    field.type = "text"; field.value = value || ""; field.setAttribute("value", value || "");
    field.setAttribute("aria-label", label);
    return field;
  }

  function addingLine(adding) {
    var row = part("div", "lrow", "newrow");
    var desc = el("div", "ldesc"), wrap = el("span", "popwrap");
    var chooser = button(null, adding.type ? "typebtn chosen" : "typebtn");
    chooser.append(el("span", null, adding.type || "Choose a type"), el("span", "tri"));
    wrap.append(chooser);
    if (adding.list) wrap.append(typeList(adding.list));
    desc.append(wrap);
    var hoursAt = el("div", "fig"), rateAt = el("div", "fig"), amountAt = el("div", "fig");
    if (adding.rate != null) {
      hoursAt.append(lineField("lamt lhrs", "Hours", adding.hours));
      rateAt.append(lineField("lamt lrate", "Rate", adding.rate));
      amountAt.textContent = adding.workedOut || "";
    } else if (adding.type) {
      amountAt.append(lineField("lamt", "Amount", adding.amount));
    }
    row.append(desc, hoursAt, rateAt, amountAt);
    return row;
  }

  function typeList(types) {
    var list = el("div", "poplist typelist");
    types.forEach(function (name) { list.append(button(name)); });
    list.append(el("div", "tsep"), button("New type...", "plast"));
    return list;
  }

  function lines(m) {
    var box = part("div", "invlines");
    var hd = part("div", "lhd");
    hd.append(el("div", null, "Description"), el("div", "fig", "Hours"), el("div", "fig", "Rate"), el("div", "fig", "Amount"));
    box.append(hd);
    (m.shoots || []).forEach(function (shoot) { box.append(shootLine(shoot, m.needsHours)); });
    (m.written || []).forEach(function (line) { box.append(writtenLine(line)); });
    if (m.adding) box.append(addingLine(m.adding), button("Cancel", "laddbtn"));
    else if (m.addLine) box.append(button("Add a line", "laddbtn"));
    return box;
  }

  function sums(s) {
    var sum = part("div", "invsum", s.owed ? "hasout" : "");
    (s.rows || []).forEach(function (row) {
      var cls = row.total ? "tot totline" : row.outstanding ? "tot outline" : row.paid ? "payline" : "";
      var r = part("div", "sline", cls);
      if (row.paid) {
        var paid = el("div", "heldlabel");
        paid.append(el("span", null, row.label));
        r.append(paid, el("div", "fig", row.figure));
      } else {
        r.append(el("div", null, row.label), el("div", "fig", row.figure));
      }
      sum.append(r);
    });
    return sum;
  }

  function foot(f, beside) {
    var menu = f.menu || [];
    var behindMore = menu.length > 0 && beside;
    var box = part("div", "invfoot", behindMore ? "narrowfoot" : "");
    var when = part("div", "invwhen");
    if (!f.dueBox) {
      when.textContent = f.dated + f.due;
    } else {
      var pop = el("span", "popwrap");
      pop.append(button(f.due, "duebtn"));
      when.append(el("span", null, f.dated), pop);
    }
    var acts = el("div", "acts");
    (behindMore ? ["More"] : menu).concat(f.actions || []).forEach(function (word) {
      acts.append(el("span", word === "More" ? "actsecond moreword" : "actsecond", word));
    });
    if (f.primary) {
      var wrap = el("div", "sendwrap");
      if (f.tip) wrap.append(el("div", "tip", f.tip));
      wrap.append(el("div", f.greyed ? "invact greyed" : "invact", f.primary));
      acts.append(wrap);
    }
    box.append(when, acts);
    return box;
  }

  function band(b) {
    var box = el("div", "corrband");
    box.append(el("span", null, b.says));
    (b.words || []).forEach(function (word) { box.append(document.createTextNode(" "), button(word, "heldback")); });
    return box;
  }

  function entry(h) {
    var ev = el("div", "hev");
    var body = el("div");
    body.append(el("span", "hwhat", h.what));
    (h.more || []).forEach(function (more) { body.append(el("span", "hmore", more)); });
    if (h.pdf) {
      var under = el("span", "hpdfline");
      if (h.pdf === "open") under.append(button("Open PDF", "heldback"));
      else under.append(el("span", h.pdf.quiet ? "hmore" : "hpdfsaid", h.pdf.said));
      body.append(under);
    }
    ev.append(el("div", "hwhen", h.when), body);
    return ev;
  }

  function pane(history) {
    var box = part("aside", "hpane");
    box.append(el("h6", null, "History"));
    if (history.open) {
      var list = el("div", "hlist");
      history.entries.forEach(function (h) { list.append(entry(h)); });
      box.append(list);
    }
    return box;
  }

  function screen(m) {
    var wrap = part("div", "panewrap", m.history && m.history.open ? "paneopen" : "");
    var inv = el("div", "inv");
    var scroll = el("div", "corrscroll");
    scroll.append(lines(m));
    if (m.sums) scroll.append(sums(m.sums));
    if (m.band) inv.append(band(m.band));
    inv.append(head(m), scroll);
    if (m.warning) inv.append(el("div", "footwarn", m.warning));
    inv.append(foot(m.foot, !!(m.history && m.history.open)));
    wrap.append(inv);
    if (m.history) wrap.append(pane(m.history));
    var root = el("div", "corrroot");
    root.append(wrap);
    if (m.overlay) root.append(m.overlay);
    return root;
  }

  function asking(title, sentence, buttons) {
    var holder = el("div");
    holder.append(el("div", "newveil"));
    var panel = el("div", "newpanel askpanel corrask");
    panel.append(el("h6", null, title));
    if (sentence) panel.append(el("p", null, sentence));
    var acts = el("div", "panelacts");
    buttons.forEach(function (b) { acts.append(button(b[0], b[1])); });
    panel.append(acts);
    holder.append(panel);
    return holder;
  }

  var MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
                "November", "December"];

  function calendar(date) {
    var cal = el("div", "cal");
    var head = el("div", "calhead");
    head.append(button("\u2039", "calnav"), el("span", "calmonth", MONTHS[date.month - 1] + " " + date.year),
                button("\u203A", "calnav"));
    var grid = el("div", "calgrid");
    ["S", "M", "T", "W", "T", "F", "S"].forEach(function (d) { grid.append(el("span", "calwd", d)); });
    var leading = new Date(Date.UTC(date.year, date.month - 1, 1)).getUTCDay();
    var length = new Date(Date.UTC(date.year, date.month, 0)).getUTCDate();
    var cells = Math.ceil((leading + length) / 7) * 7;
    for (var cell = 1; cell <= cells; cell++) {
      var day = cell - leading, inMonth = day >= 1 && day <= length;
      grid.append(el("span", "calday" + (!inMonth ? " out" : day === date.day ? " pick" : ""),
                     String(new Date(Date.UTC(date.year, date.month - 1, day)).getUTCDate())));
    }
    cal.append(head, grid);
    return cal;
  }

  function datePanel(title, label, date) {
    var holder = el("div");
    holder.append(el("div", "newveil"));
    var panel = el("div", "newpanel duepanel calpanel");
    var line = el("div", "calfieldline");
    line.append(dateField(label, date));
    var left = el("div", "calleft");
    left.append(el("h6", null, title), el("label", null, label), line);
    var right = el("div", "calright");
    right.append(calendar(date));
    var cols = el("div", "calcols");
    cols.append(left, right);
    var acts = el("div", "panelacts");
    acts.append(button("Cancel"), button("Save", "go"));
    panel.append(cols, acts);
    holder.append(panel);
    return holder;
  }

  function historyOf(F) {
    return (F.history || []).map(function (h) {
      return { when: h.when, what: h.what, more: [h.more, h.was].filter(Boolean), pdf: h.pdf === "kept" ? "open" : null };
    });
  }

  function sumsOf(F, figures, outstanding) {
    var rows = [], owed = outstanding && F.owedOnceSent;
    if (figures.credit) {
      rows.push({ label: "Services", figure: figures.services }, { label: "Referral credit", figure: "-" + figures.credit });
    }
    if (figures.subtotal) {
      rows.push({ label: "Subtotal", figure: figures.subtotal }, { label: F.taxLabel, figure: figures.tax },
                { label: "Total", figure: figures.total, total: true });
    }
    if (F.paid) rows.push({ label: "Paid " + F.paid.on + " by " + F.paid.method, figure: "-" + F.paid.amount, paid: true });
    if (owed) rows.push({ label: outstanding, figure: owed, outstanding: true });
    return { owed: !!owed, rows: rows };
  }

  var OUTSTANDING = { draft: "Outstanding", sent: "Outstanding", waiting: "Owed once sent", maybe: "Owed once sent" };
  var KINDS = ["draft", "sent", "waiting", "maybe", "unanswered"];

  function of(F, kind) {
    if (KINDS.indexOf(kind) < 0) throw new Error("No invoice called " + kind);
    var figures = F.figures || F.corrected;
    var editable = kind === "waiting" || kind === "draft";
    var shoot = { name: F.shootName, date: F.shootDate, venue: F.venue, rate: F.rate, duration: figures.duration,
                  hours: figures.hours, amount: figures.amount, needs: F.needsHours };
    if (!editable) shoot.ran = F.ran;
    else if (!F.needsHours) { shoot.start = F.start; shoot.end = [figures.endHour, figures.endMin, F.start[2]]; }
    var m = {
      client: F.client,
      summary: F.shootName + ", " + F.shootDate,
      changeDay: kind === "waiting",
      shoots: [shoot],
      state: kind === "draft" ? "Draft" : "Invoice " + F.number,
      history: { open: false, entries: historyOf(F) },
      written: [F.extra, F.second].filter(Boolean).map(function (line) {
        return { name: line.name, hours: line.hours, rate: line.rate, amount: line.amount, change: kind === "waiting" };
      }),
      addLine: editable,
      needsHours: F.needsHours,
      sums: sumsOf(F, figures, OUTSTANDING[kind]),
      foot: { dated: "Dated " + F.dated + ", due ", due: F.due, dueBox: editable }
    };
    if (kind === "draft") {
      if (F.owedOnceSent !== "0.00") m.foot.actions = ["Record a payment"];
      m.foot.primary = "Review"; m.foot.greyed = !!F.reviewWaitsOn; m.foot.tip = F.reviewWaitsOn;
    } else if (kind === "sent") {
      m.foot.menu = ["Edit and resend", "Cancel this invoice"];
      m.foot.actions = ["Remind"]; m.foot.primary = "Record a payment";
    } else if (kind === "waiting") {
      m.band = { says: "Correction to invoice " + F.number + ", not sent. The client has the version sent "
        + F.sentOn + ", for " + F.sentTotal + ".", words: ["Send a copy of it"] };
      m.foot.actions = ["Discard correction"]; m.foot.primary = "Review";
    } else if (kind === "unanswered") {
      m.band = { says: "Invoice " + F.number + " may have gone out on " + F.attemptOn
        + "; Ovation lost touch with Gmail before learning whether it went."
        + (F.whatTheLookSays ? " " + F.whatTheLookSays : "") };
      m.foot.actions = ["Mark unsent"];
    } else {
      m.band = { says: "Correction to invoice " + F.number + " may have gone out on " + F.attemptOn
        + "; Ovation could not reach Gmail to see. Until it can, the client has either the version sent "
        + F.sentOn + ", for " + F.sentTotal + ", or this one." };
      m.foot.actions = ["It did not go out"]; m.foot.primary = "It went out";
    }
    return m;
  }

  return { screen: screen, asking: asking, datePanel: datePanel, of: of, hours: hours };
}());
