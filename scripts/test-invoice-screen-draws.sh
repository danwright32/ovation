#!/bin/bash
# The suite for scripts/check-invoice-screen-draws.sh.
#
# ovation#141. That check exists because three faults reached the settled invoice
# design and none of them could be seen in its source: the menu opened under the
# wrong word, it stayed open after a choice, and the first line reported the
# lines total as its own amount. So this suite damages a COPY of the real design
# file in exactly those three ways and asserts that the check refuses each one,
# BY NAME.
#
# NAMING WHICH CLAIM FIRED IS THE POINT. A defect large enough to break the page
# makes every claim fail at once and is indistinguishable from the one that
# should have (L154), so each mutation asserts its own claim failed AND that the
# others did not.
#
# IT NEEDS A BROWSER, and cannot pretend otherwise. With none it reports CANNOT
# MEASURE and exits 2, rather than running zero assertions and reading as a pass
# (L98, L411).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
. "$(dirname "$0")/lib/test-harness.sh"
harness_begin "invoice screen rendering checks" 84

TARGET="scripts/check-invoice-screen-draws.sh"
require_target "$TARGET"
DESIGN="docs/design/invoice.html"
require_target "$DESIGN"
harness_temp_dir WORK

# The check answers 3 when it has nothing to render in, and that is the first
# thing to establish: every assertion below would otherwise be measuring the
# absence of a browser rather than the presence of a defect.
#
# It skips only when the check names the browser as missing; any other 3 is a
# fault and refuses the suite (harness_require_browser, ovation#561).
#
# Prove this guard by running the suite with OVATION_HEADLESS_BROWSER naming a
# path that is not there: it must say CANNOT MEASURE and exit 2.
harness_require_browser \
    "no headless browser, so nothing can be rendered and no claim here proves anything" \
    "npx playwright install chromium, or set OVATION_HEADLESS_BROWSER" \
    "./$TARGET"

. scripts/lib/rendered-run.sh

# ---------------------------------------------------------------------------
# The real file, which is the case that proves the claims are not simply always
# failing. Every mutation below is judged against this.
# ---------------------------------------------------------------------------
rendered_run "$WORK/healthy" "./$TARGET"
check_rendered_status "the committed design file passes" "$WORK/healthy" "0"
check "and it says how many claims it actually measured" \
    "$(grep -c 'claims about what this file draws held' "$WORK/healthy.out")" "1"
HEALTHY_CLAIMS="$(grep -c '^  ok  ' "$WORK/healthy.out")"
check "with more than one claim in it" "$([ "$HEALTHY_CLAIMS" -ge 10 ] && echo many)" "many"

# ---------------------------------------------------------------------------
# Each mutation, and the ONE claim it must break.
#
# `broke_only` runs the check on a damaged copy and answers with the names of
# every claim that failed, so an assertion can require both that the right one
# fired and that nothing else did.
# ---------------------------------------------------------------------------
# EDIT IN PLACE, PORTABLY. `sed -i ''` is the BSD form and GNU sed reads the
# empty string as a FILE to edit, so on Linux it fails with "can't read : No such
# file or directory" while the intended edit never happens. Neither errors on the
# other's form in a way a reader would predict, which is why this is one helper
# rather than a flag choice repeated at each call site (L434, ovation#152).
#
# It writes to a temp file and moves it, which is both dialects' behaviour and
# needs no flag at all.
sed_in_place() {
    # sed_in_place <file> <expression>
    local file="$1" expression="$2" tmp
    tmp="$(mktemp)" || return 1
    sed "$expression" "$file" > "$tmp" || { rm -f "$tmp"; return 1; }
    mv "$tmp" "$file"
}

mutate() {
    # $1 the copy, $2 sed expression
    cp "$DESIGN" "$1" || return 1
    sed_in_place "$1" "$2"
    grep -c "$3" "$1"
}

# EACH DAMAGED COPY IS RENDERED ONCE (ovation#282). This used to run the check
# twice per copy, once for the status and once for the claims, and keep nothing
# of the second run but the lines one pattern matched. On 2026-09-13 on CI the
# first run refused and the second came back as '', with no record of what it
# had said. Both are now read from one run, and a mismatch quotes it.
case_of() { printf '%s' "${1%.html}"; }
judge() { rendered_run "$(case_of "$1")" "./$TARGET" "$1"; }
claims_of() { rendered_claims "$(case_of "$1")" 's/^  FAIL \([^:]*\):.*/\1/p'; }

# 1. THE MENU'S ANCHOR. Putting a large offset back on the menu reproduces the
#    46px drift that had it opening under File.
DRIFTED="$WORK/drifted.html"
check "the menu's anchor is where the mutation expects it" \
    "$(mutate "$DRIFTED" 's/\.menu { position: absolute; top: 100%; left: -7px;/.menu { position: absolute; top: 100%; left: -70px;/' 'left: -70px')" "1"
judge "$DRIFTED"
check_rendered_status "a menu that opens away from its item is refused" "$(case_of "$DRIFTED")" "1"
check "and the claim that fired names the menu's position" \
    "$(claims_of "$DRIFTED")" "the Edit menu opens under Edit;"

# 2. THE MENU STAYING OPEN. Taking the close out of the item handler reproduces
#    a menu left standing over the invoice it just changed.
STICKY="$WORK/sticky.html"
check "the close is where the mutation expects it" \
    "$(mutate "$STICKY" 's/^        MENU_OPEN = false;$//' 'item\[1\]();')" "1"
judge "$STICKY"
check_rendered_status "a menu that stays open after a choice is refused" "$(case_of "$STICKY")" "1"
check "and the claim that fired names the menu closing" \
    "$(claims_of "$STICKY")" "choosing something closes the menu;"

# 3. THE FIRST LINE'S AMOUNT. Putting the lines total back reproduces the row
#    that reported 450.00 for a 375.00 line.
SUMMED="$WORK/summed.html"
check "the amount is where the mutation expects it" \
    "$(mutate "$SUMMED" 's/  else amt.textContent = screenMoney(hours \* RATE);/  else amt.textContent = screenMoney(t.lines);/' 'screenMoney(t.lines);')" "1"
judge "$SUMMED"
check_rendered_status "a first line reporting the lines total is refused" "$(case_of "$SUMMED")" "1"
check "and the claim that fired names the line's own amount" \
    "$(claims_of "$SUMMED")" "the first line shows its own amount, not the lines total;"

# 3b. THE DRAFT'S MAIN ACTION. Putting `Send` back on it reproduces the state
#     the two committed design records were in until 2026-09-09: this file said
#     Send on the control that opens the review sheet, review-send.html said
#     Review, and each read as settled on its own (ovation#169, PRD 52a).
SAYSSEND="$WORK/sayssend.html"
check "the foot's word is where the mutation expects it" \
    "$(mutate "$SAYSSEND" 's/return { main: "Review", second: null, said: null };/return { main: "Send", second: null, said: null };/' 'main: "Send", second: null')" "1"
judge "$SAYSSEND"
check_rendered_status "a draft whose main action says Send is refused" "$(case_of "$SAYSSEND")" "1"
check "and the claim that fired names what the action does" \
    "$(claims_of "$SAYSSEND")" \
    "the draft's main action names what it does, and it is not Send;"

# 4. THE PALETTE'S SCOPE. Putting the tokens back on the app window takes them
#    away from everything outside it, which is where the menu bar and its menu
#    live: both declare `background: var(--accent)` and both stop painting, with
#    no error anywhere and the declarations still reading as correct.
UNPAINTED="$WORK/unpainted.html"
check "the palette's block is where the mutation expects it" \
    "$(mutate "$UNPAINTED" 's/^\.screen {$/.win {/' '^\.win {$')" "2"
judge "$UNPAINTED"
check_rendered_status "a palette that does not reach the menu bar is refused" "$(case_of "$UNPAINTED")" "1"
# THREE claims fire, and all three are true: the panel that asks before a rare
# action is outside the app window too, so its accent stops resolving and the
# destructive word can no longer be compared against it. That third one appeared
# only after the comparison was made to REFUSE an unreadable accent rather than
# quietly pass on half of itself.
check "and the claims that fired name everything that stops being drawn" \
    "$(claims_of "$UNPAINTED")" \
    "the destructive word does not look like the ordinary one;the menu's highlighted row is painted;the open menu's chip in the menu bar is painted;"

# 5. THE ROW CLIPPING ITS OWN CONTROL. Taking the overflow rule off the row
#    being added puts the type list back inside a clipping box, where it is
#    present in the DOM and painted nowhere. This is the mutation that proves
#    the check measures PAINT rather than presence: every other claim about the
#    list still passes on this copy.
CLIPPED="$WORK/clipped.html"
# The needle here asserts the rule is GONE, since that is what this mutation
# does. A needle that merely appears somewhere in the file would be satisfied by
# the rule still standing.
check "the overflow rule is gone from the mutated copy" \
    "$(mutate "$CLIPPED" 's/^\.lrow\.newrow \.ldesc { overflow: visible; }$//' '^\.lrow\.newrow \.ldesc')" "0"
judge "$CLIPPED"
check_rendered_status "a list clipped away by its own cell is refused" "$(case_of "$CLIPPED")" "1"
check "and the claim that fired names the list not being painted" \
    "$(claims_of "$CLIPPED")" "the list of types is painted where it sits;"

# 6. THE PANEL'S SECOND QUESTION GOING NOWHERE. Taking the prefill out leaves
#    the panel asking what a type usually charges and nothing reading the
#    answer, which is a field with a writer and no reader: it looks entirely
#    correct on screen, and the amount simply never arrives on the line.
DEAFPANEL="$WORK/deaf-panel.html"
check "the prefill is gone from the mutated copy" \
    "$(mutate "$DEAFPANEL" 's/^    field.value = screenMoney(ADDING.amount);$//' 'field.value = screenMoney(ADDING.amount)')" "0"
judge "$DEAFPANEL"
check_rendered_status "a panel whose answer nothing reads is refused" "$(case_of "$DEAFPANEL")" "1"
check "and the claim that fired names making a type" \
    "$(claims_of "$DEAFPANEL")" "a type that does not exist yet can be made from here;"

# 7. A DATE THAT DOES NOT EXIST. Taking out the check that a month has the day
#    typed lets Date.UTC roll 31 Sep forward to 1 Oct, so the invoice takes a
#    due date nobody typed, silently, and every chase is timed from it.
ROLLED="$WORK/rolled.html"
check "the day check is gone from the mutated copy" \
    "$(mutate "$ROLLED" 's|^  if (new Date(stamp).getUTCDate() !== day) return null;$||' 'getUTCDate() !== day')" "0"
judge "$ROLLED"
check_rendered_status "a date that rolls forward is refused" "$(case_of "$ROLLED")" "1"
check "and the claim that fired names the date that does not exist" \
    "$(claims_of "$ROLLED")" "a date that does not exist is refused, and says why;"

# 8. TERMS WITHOUT THEIR DATES. Dropping what each term lands on leaves a list
#    of intervals to count out by hand, which is the whole of what this option
#    was kept over typing a date for.
BARE="$WORK/bare-terms.html"
check "the dates are gone from the mutated copy's terms" \
    "$(mutate "$BARE" 's|^      when: dateText(ISSUED + term\[1\] \* 86400000),$||' 'when: dateText')" "0"
judge "$BARE"
check_rendered_status "terms that do not say what they land on are refused" "$(case_of "$BARE")" "1"
check "and the claim that fired names the terms" \
    "$(claims_of "$BARE")" "every term says the date it lands on;"

#  9. A DESTRUCTIVE WORD DRAWN LIKE AN ORDINARY ONE. Taking out the override
#     leaves the panel's own rule winning, and the word that will not bill a
#     shoot comes out in exactly the accent that saves one. No error, no mark,
#     and no source reading can see it: the rule is that two colours DIFFER.
SAMEWORD="$WORK/same-word.html"
check "the override is gone from the mutated copy" \
    "$(mutate "$SAMEWORD" 's|^.newpanel .panelacts button.harm { color: #8C4A3C; font-weight: 600; }$||' 'button.harm {')" "0"
judge "$SAMEWORD"
check_rendered_status "a destructive word drawn like an ordinary one is refused" "$(case_of "$SAMEWORD")" "1"
check "and the claim that fired names the destructive word" \
    "$(claims_of "$SAMEWORD")" "the destructive word does not look like the ordinary one;"

# 10. AN INVOICE LOSING ITS HISTORY ON ONE OF ITS TWO ENDINGS. buildInvoice ends
#     twice now, ordinarily and for a draft that was deleted, and the
#     history pane is shared between them for exactly this reason. Returning the
#     invoice alone from the second ending drops the pane, which nothing on
#     screen would explain.
LOSTPANE="$WORK/lost-pane.html"
check "the second ending is where the mutation expects it" \
    "$(mutate "$LOSTPANE" 's|^    return besideItsHistory(inv, t.total);$|    return inv;|' '^    return inv;$')" "1"
judge "$LOSTPANE"
check_rendered_status "an invoice that loses its history is refused" "$(case_of "$LOSTPANE")" "1"
check "and the claim that fired names the deletion" \
    "$(claims_of "$LOSTPANE")" "a deleted draft says it is gone, and names the shoot it was for;"

# 11. HELD MONEY TREATED AS A PRICE REDUCTION. The one fault here that produces
#     a WRONG INVOICE rather than a wrong screen: folding an applied payment
#     into the total takes it through the tax base. It is invisible in the
#     source, because a block appended below the total looks exactly as correct
#     appended above it, and the figures on screen all still add up.
NETTED="$WORK/netted.html"
check "the total line is where the mutation expects it" \
    "$(mutate "$NETTED" 's|sumBox.append(line("Total", screenMoney(t.total), "tot totline"));|sumBox.append(line("Total", screenMoney(t.total - heldApplied(t.total)), "tot totline"));|' 'screenMoney(t.total - heldApplied')" "1"
judge "$NETTED"
check_rendered_status "held money folded into the total is refused" "$(case_of "$NETTED")" "1"
check "and the claim that fired names the arithmetic" \
    "$(claims_of "$NETTED")" "applying held money leaves the subtotal and the tax alone;"

# 12. REMOVE OFF ITS OWN LINE. Moving it out of the label puts it back where Dan
#     rejected it on 2026-09-10: present, pressable, and naming nothing.
#     THE MUTATION RENAMES THE LABEL rather than moving Remove out of the row.
#     Appending it as a third child does break the claim, and it breaks two more
#     with it: the row is a two column grid, so a third child opens a third
#     column and pushes the figure off the one shared right edge. A mutation that
#     fires three claims proves none of them (L154), so this one takes the class
#     off and leaves the geometry alone.
LOOSE="$WORK/loose-remove.html"
check "the label's class is where the mutation expects it" \
    "$(mutate "$LOOSE" 's|var label = el("div", "heldlabel");|var label = el("div", "heldnamed");|' 'el("div", "heldnamed")')" "1"
judge "$LOOSE"
check_rendered_status "a Remove that is not on the held money line is refused" "$(case_of "$LOOSE")" "1"
check "and the claim that fired names where Remove sits" \
    "$(claims_of "$LOOSE")" "Remove is on the held money line itself;"

# 13. THE LEFTOVER GOING UNSAID. An invoice smaller than the balance uses part
#     of it, and PRD 5.14e leaves exactly the rest held. Without the sentence,
#     two screens show 500.00 and 440.94 and the person does the subtraction.
QUIETREST="$WORK/quiet-rest.html"
check "the leftover sentence is where the mutation expects it" \
    "$(mutate "$QUIETREST" 's|^        "\$" + screenMoney(HELD_ON_CLIENT - on) + " stays held on the client."));$|        ""));|' 'stays held on the client')" "0"
judge "$QUIETREST"
check_rendered_status "a leftover that is never named is refused" "$(case_of "$QUIETREST")" "1"
check "and the claim that fired names what is left over" \
    "$(claims_of "$QUIETREST")" "what is left over stays held, and the invoice says how much;"

# 14. ONE POT OF MONEY APPLIED TO TWO INVOICES. Two allocations of one payment
#     may never both fit (PRD 5.14b). Applying it whenever there is an invoice
#     open produces a screen that looks entirely healthy on either invoice read
#     alone, which is why nothing but driving both states can see it.
BOTH="$WORK/both-invoices.html"
check "the branch is where the mutation expects it" \
    "$(mutate "$BOTH" 's|^  if (OPEN_INVOICES > 1) return HELD_TAKEN ? Math.min(HELD_ON_CLIENT, total) : 0;$|  if (OPEN_INVOICES > 1) return Math.min(HELD_ON_CLIENT, total);|' 'OPEN_INVOICES > 1) return Math.min')" "1"
judge "$BOTH"
check_rendered_status "money applied to both open invoices is refused" "$(case_of "$BOTH")" "1"
check "and the claim that fired names the second open invoice" \
    "$(claims_of "$BOTH")" "with two invoices open it is applied to neither, and says why;"

# 15. A FIGURE THE CHECK CANNOT READ. The leftover claim compares two numbers
#     parsed off the screen, and parseFloat answers NaN rather than failing: NaN
#     loses every comparison it is in, so before this was guarded the claim took
#     its "nothing is left over" branch and PASSED on a screen whose figures
#     could not be read at all (L50). This plants exactly that.
UNREADABLE="$WORK/unreadable-figure.html"
check "the applied figure is where the mutation expects it" \
    "$(mutate "$UNREADABLE" 's|row.append(label, el("div", "fig", "-" + screenMoney(on)));|row.append(label, el("div", "fig", "-" + "n/a"));|' '"-" + "n/a"')" "1"
judge "$UNREADABLE"
check_rendered_status "a figure the check cannot read is refused, not passed" "$(case_of "$UNREADABLE")" "1"
check "and the claim that fired names what is left over" \
    "$(claims_of "$UNREADABLE")" "what is left over stays held, and the invoice says how much;"

# 16. HELD MONEY ON AN INVOICE THAT IS ALREADY PAID. This was the real state of
#     the file for the length of one commit: the foot said Paid in full while the
#     totals said 408.28 of held money had been applied and 0.00 was outstanding,
#     which in the built product is the same money counted twice. No reading of
#     the source showed it, because the block sat inside a branch that looked
#     entirely correct; driving the state switch is what showed it.
ONPAID="$WORK/on-paid.html"
#     THE MUTATION TAKES OUT THE BLOCK'S GUARD AND LEAVES heldApplied's, which
#     is the state the first attempt at this fix actually left the file in:
#     nothing is applied, and the offer stands on an invoice reading Paid in
#     full. Refusing only the arithmetic is the fault wearing its other face.
check "the paid guard is gone from the mutated copy" \
    "$(mutate "$ONPAID" 's|^  if (INVSTATE === "paid") return;$||' '^  if (INVSTATE === "paid") return;$')" "0"
judge "$ONPAID"
check_rendered_status "held money on a paid invoice is refused" "$(case_of "$ONPAID")" "1"
check "and the claim that fired names the paid invoice" \
    "$(claims_of "$ONPAID")" "a paid invoice neither applies held money nor offers it;"

# 17. TOTAL AND OUTSTANDING AT THE SAME WEIGHT. This is the state the file was
#     in until 2026-09-10: two heavy figures two lines apart, with nothing
#     saying which one the eye should land on. The mutation aims the quietening
#     rule at a class nothing carries, which leaves the stylesheet, the markup
#     and every source reading looking exactly as they do now (L585).
SAMEWEIGHT="$WORK/same-weight.html"
check "the totals rule is where the mutation expects it" \
    "$(mutate "$SAMEWEIGHT" 's|\.invsum\.hasout \.sline\.totline|.invsum.neverset .sline.totline|g' 'invsum.neverset .sline.totline')" "2"
judge "$SAMEWEIGHT"
check_rendered_status "two figures at the same weight are refused" "$(case_of "$SAMEWEIGHT")" "1"
check "and the claim that fired names which figure carries" \
    "$(claims_of "$SAMEWEIGHT")" "Outstanding is drawn heavier than Total;"

# 18. TOTAL QUIETENED ON EVERY INVOICE. The other half, and the one that would
#     ship: dropping the `.hasout` scope quietens Total on the invoice that has
#     no Outstanding line at all, which is almost every invoice. The rare case
#     it was judged on still looks right, so the fault lives entirely on the
#     screen nobody looks at twice.
ALWAYSQUIET="$WORK/always-quiet.html"
check "the scope is where the mutation expects it" \
    "$(mutate "$ALWAYSQUIET" 's|\.invsum\.hasout \.sline\.totline|.invsum .sline.totline|g' 'invsum .sline.totline')" "2"
judge "$ALWAYSQUIET"
check_rendered_status "a Total quietened on every invoice is refused" "$(case_of "$ALWAYSQUIET")" "1"
check "and the claim that fired names the invoice with no Outstanding line" \
    "$(claims_of "$ALWAYSQUIET")" "with no Outstanding line, Total keeps the heavy figure;"

# 19. ADD A LINE BESIDE CANCEL (ovation#489). Dan settled that Cancel TAKES Add a
#     line's place while a line is being added; drawing both puts back a second
#     way to start a line from a screen already starting one.
BOTHWORDS="$WORK/both-words.html"
check "the word's branch is where the mutation expects it" \
    "$(mutate "$BOTHWORDS" 's/^  } else if (isDraft) {$/  } if (isDraft) {/' '^  } if (isDraft) {$')" "1"
judge "$BOTHWORDS"
check_rendered_status "Add a line drawn beside Cancel is refused" "$(case_of "$BOTHWORDS")" "1"
check "and the claim that fired names where Cancel stands" \
    "$(claims_of "$BOTHWORDS")" "while a line is being added, Cancel stands where Add a line was;"

# 20. ESCAPE SKIPPING THE LIST (ovation#489). Without the first branch one Escape
#     with the type list open throws the whole line away, which is the press Dan
#     settled should only close the list.
ONEESCAPE="$WORK/one-escape.html"
check "the list branch is gone from the mutated copy" \
    "$(mutate "$ONEESCAPE" 's/^    if (TYPEOPEN) { TYPEOPEN = false; redraw(focusAmount); return; }$//' 'if (TYPEOPEN) { TYPEOPEN = false; redraw(focusAmount)')" "0"
judge "$ONEESCAPE"
check_rendered_status "an Escape that cancels the line past an open list is refused" "$(case_of "$ONEESCAPE")" "1"
check "and the claim that fired names the order Escape backs out in" \
    "$(claims_of "$ONEESCAPE")" "Escape closes the type list first, then the line, and writes nothing;"

# 21. A TYPED AMOUNT OVERWRITTEN (ovation#489). Always taking the new type's usual
#     amount throws away a figure Dan typed, silently, the moment he corrects the
#     type.
OVERWRITTEN="$WORK/overwritten.html"
check "the amount rule is where the mutation expects it" \
    "$(mutate "$OVERWRITTEN" 's/value: untouched ? null : typed };/value: null };/' 'amount: type.amount, value: null };')" "1"
judge "$OVERWRITTEN"
check_rendered_status "a typed amount replaced by a change of type is refused" "$(case_of "$OVERWRITTEN")" "1"
check "and the claim that fired names the amount rule" \
    "$(claims_of "$OVERWRITTEN")" "changing the type replaces an untouched amount and keeps a typed one;"

# 22. THE CHOSEN TYPE BACK IN ITS BORDERED BUTTON (ovation#489). Dan rejected the
#     bordered rounded button once a type is chosen; without the rule the chooser
#     keeps it, and nothing but the drawn page shows the difference.
BORDERED="$WORK/bordered.html"
check "the chosen treatment is gone from the mutated copy" \
    "$(mutate "$BORDERED" 's/^\.typebtn\.chosen { background: var(--selbg); border-color: transparent; }$//' '^\.typebtn\.chosen {')" "0"
judge "$BORDERED"
check_rendered_status "a chosen type drawn as the bordered button is refused" "$(case_of "$BORDERED")" "1"
check "and the claim that fired names the chosen type's treatment" \
    "$(claims_of "$BORDERED")" "a chosen type stays the chooser, shaded, 8px inside the row's shading;"

# 23. AN EVENT AFTER TODAY (ovation#629). The history had the invoice Sent on
#     12 Sep while the clock said 7 Sep: each date right on its own, and together
#     a timeline that cannot happen. Dating Sent three days ahead puts it back.
AHEAD="$WORK/sent-ahead.html"
check "the sent event is where the mutation expects it" \
    "$(mutate "$AHEAD" 's/on(daysBeforeToday(20), "Sent"/on(daysBeforeToday(-3), "Sent"/' 'daysBeforeToday(-3), "Sent"')" "1"
judge "$AHEAD"
check_rendered_status "a fixture event dated after today is refused" "$(case_of "$AHEAD")" "1"
check "and the claim that fired names today" \
    "$(claims_of "$AHEAD")" "no fixture event is dated after the file's today;"

# 24. AN EVENT WITH NO DATE TO COMPARE. Written back as the bare words it used
#     to be, the event has nothing the check can compare, and a check that
#     skipped it would pass the very fixture it exists to judge (L98).
UNDATED="$WORK/undated.html"
check "the draft event is where the mutation expects it" \
    "$(mutate "$UNDATED" 's/\[on(daysBeforeToday(39), "Draft created", "from a Downbeat booking")\]/[{ when: "24 Aug", what: "Draft created", more: null }]/' 'when: "24 Aug", what: "Draft created"')" "1"
judge "$UNDATED"
check_rendered_status "a fixture event carrying no date is refused, not skipped" "$(case_of "$UNDATED")" "1"
check "and the claim that fired names today" \
    "$(claims_of "$UNDATED")" "no fixture event is dated after the file's today;"

# 25. A CLOCK WITH A DATE OF ITS OWN. The written clock this file used to carry
#     said 7 Sep beside a history reaching 2 Oct.
OWNCLOCK="$WORK/own-clock.html"
check "the clock is where the mutation expects it" \
    "$(mutate "$OWNCLOCK" 's/el("span", "clock", weekday + " " + shortDate(TODAY) + "  2:40 PM")/el("span", "clock", "Mon 7 Sep  2:40 PM")/' '"clock", "Mon 7 Sep')" "1"
judge "$OWNCLOCK"
check_rendered_status "a clock that is not the file's today is refused" "$(case_of "$OWNCLOCK")" "1"
check "and the claim that fired names the clock" \
    "$(claims_of "$OWNCLOCK")" "the menu bar clock shows the file's today;"

# ---------------------------------------------------------------------------
# Used wrongly, and pointed at nothing.
# ---------------------------------------------------------------------------
judge "$WORK/no-such-file.html"
check_rendered_status "a file that is not there is refused rather than passed" \
    "$(case_of "$WORK/no-such-file.html")" "2"
check_exit "and a browser that is not there answers cannot measure" \
    3 env OVATION_HEADLESS_BROWSER="$WORK/no-such-browser" "./$TARGET"
# AND IT SAYS SO IN THE WORDS, not only in its exit code (ovation#214). Every
# other rendering check prints CANNOT MEASURE on this branch and this one printed
# a bare sentence, so a reader of the output could not tell a run that measured
# nothing from one that measured and found nothing (L11, L98). Found by the
# output privacy suite, which had to ask which path a run had taken.
check "and it says so in the words the other rendering checks use" \
    "$(OVATION_HEADLESS_BROWSER="$WORK/no-such-browser" "./$TARGET" 2>&1 | grep -ci 'cannot measure')" "1"

harness_end
