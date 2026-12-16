# ovation#972. Whether this Mac's display is on, for the test runner to ask
# before and after the hosted suite, with the wake and the hold that keep it on
# for one.
#
# WHY THE RUNNER ASKS AT ALL. The hosted suite opens and closes a window for
# most of its cases, and AppKit runs each one's animation on a thread from the
# pool behind dispatch's global queues. With the display off those threads never
# wake. Measured from a hang on this Mac: 64 of them, the pool's ceiling
# (kern.wq_max_constrained_threads), none of them Ovation's code, one per test
# window, while the power log showed the display had been turned off some
# minutes before. With the display on the same animations end within about two
# seconds. So a hosted run with the display off hangs or fails for a reason that
# is not in the code, and a pass there would say as little.
#
# WHAT IS READ is the last `Display is turned on` or `Display is turned off`
# notification in `pmset -g log`. It needs no permission and shows no prompt,
# and it is the record that hang was diagnosed from. About two seconds on a log
# of 11 MB. Only a Notification line is an event: an assertion's name can hold
# the same words, and powerd releases one named "Prevent sleep while display is
# on" in the very second the display goes off.
#
# THREE ANSWERS, NOT TWO. A log that cannot be read, or that holds no display
# event, is said and is not the display being off: refusing there would refuse
# every run on a Mac whose log had just been rotated. It is not the display
# being on either. A display off for longer than the log keeps reads that way,
# so the display is woken there too, once, and the log read once more: a wake
# changes nothing on a display that is on, and a hold does not turn one on.
#
# A DISPLAY FOUND OFF BEFORE THE SUITE IS WOKEN, NOT REFUSED. Pushes are made
# overnight while the display sleeps, and a runner that refused there would stop
# every one of them. DISPLAY_WAKE_COMMAND declares user activity, which turns
# the display on and leaves a locked screen locked: only the display being off
# parks the animations. The power log is then read again, up to
# DISPLAY_WAKE_READINGS times, because the wake can return before the log holds
# the event. Only a display still off after that is acted on.
#
# WHAT WAS MEASURED OF THE WAKE, AND WHAT WAS NOT. With the display already on,
# `caffeinate -u -t 3` takes 3.15 seconds, exits 0 and writes a UserIsActive
# assertion to the power log in the second it starts. Each of the three times
# this Mac's log shows the display coming on, the notification carries the same
# second as the assertion that caused it, one of them a UserIsActive. The wake
# of a display that is really off was never run: that means turning a person's
# display off.
#
# THE DISPLAY IS HELD ON FROM BEFORE THE WAKE UNTIL THE SUITE HAS BEEN READ, so
# neither the wait for the test locks nor the suite can outlast the display's
# sleep timer, and nothing lets it sleep between the wake and the hold.
# DISPLAY_HOLD_COMMAND is given this runner's process id as its last argument
# and is expected to end when that process does, so a runner killed outright
# leaves no hold behind. It is stopped by the process id kept when it was
# started, never by its name. A hold stops the sleep timer and nothing else, so
# the reading after the suite still decides.
#
# ON A GITHUB RUNNER AN OFF READING IS PRINTED AND NOT ACTED ON, and nothing is
# woken or held. What a runner's power log says was not measured before this
# was written, and the hosted suite passes there, so an off reading on one
# would be a fact about the runner's image, never about a person's screen. The
# reading is printed on every run, so the first run there shows which it is.
#
# NOT SEEN: a display that goes off and comes back between two readings.
#
# The caller sets DISPLAY_LOG_COMMAND, the command that prints the power log,
# and leaves it empty to ask nothing. It sets DISPLAY_WAKE_COMMAND and
# DISPLAY_HOLD_COMMAND, either one empty to wake or hold nothing,
# DISPLAY_WAKE_POLL_SECONDS, and DISPLAY_HOLD_PID to nothing. `display_is_off`
# sets DISPLAY_OFF and DISPLAY_OFF_SINCE in the caller when it succeeds,
# DISPLAY_WAKE_TRIED when it ran the wake and DISPLAY_HELD when it started the
# hold. The caller runs `display_release` on every way out of the RUN while
# DISPLAY_HOLD_PID is set, and nowhere before that: a hold let go in the middle
# of the wait for the locks is not started again.

# How many times the power log is read after the wake before the display is
# taken to have stayed off.
DISPLAY_WAKE_READINGS=10

# One line: "on <when>", "off <when>" or "unknown <why>".
display_reading() {
  local last
  if ! last="$(bash -c "${DISPLAY_LOG_COMMAND}" 2>/dev/null | awk '
      $4 == "Notification" && /Display is turned on/  { state = "on";  when = $1 " " $2 " " $3 }
      $4 == "Notification" && /Display is turned off/ { state = "off"; when = $1 " " $2 " " $3 }
      END { if (state != "") print state, when }')"; then
    echo "unknown the power log could not be read (${DISPLAY_LOG_COMMAND})"
  elif [ -z "${last}" ]; then
    echo "unknown the power log holds no display event (${DISPLAY_LOG_COMMAND})"
  else
    echo "${last}"
  fi
}

# Starts the hold, once. It is started before either test lock is opened, so it
# holds neither.
display_hold() {
  [ -n "${DISPLAY_HOLD_COMMAND}" ] || return 0
  [ -z "${DISPLAY_HOLD_PID}" ] || return 0
  # `exec`, so the process id kept is the hold's own and not a shell's around
  # it. Its output goes nowhere, because a hold still running would keep a
  # captured run's output open.
  bash -c "exec ${DISPLAY_HOLD_COMMAND} $$" >/dev/null 2>&1 &
  DISPLAY_HOLD_PID=$!
  DISPLAY_HELD=yes
}

# Stops the hold by the process id kept for it. A hold that had already ended
# is said, because nothing was keeping the display on from then.
display_release() {
  [ -n "${DISPLAY_HOLD_PID}" ] || return 0
  local ended
  kill "${DISPLAY_HOLD_PID}" 2>/dev/null
  wait "${DISPLAY_HOLD_PID}" 2>/dev/null
  ended=$?
  DISPLAY_HOLD_PID=""
  # 143 is the hold ended by the signal just sent.
  if [ "${ended}" -ne 143 ]; then
    echo "==> NOTE: the hold on the display (${DISPLAY_HOLD_COMMAND}) had ended by itself (exit ${ended}) before the runner let it go."
    echo "    The reading after the hosted suite still decides whether the run was measured (ovation#972)."
  fi
}

# Asks macOS to wake the display, then reads the power log until it says on, at
# most $1 times. Succeeds when it does, and otherwise leaves the last reading
# in DISPLAY_WAKE_READ.
display_wake() {
  local readings="$1" woke reading="" n=0
  DISPLAY_WAKE_TRIED=yes
  bash -c "${DISPLAY_WAKE_COMMAND}" >/dev/null 2>&1
  woke=$?
  if [ "${woke}" -ne 0 ]; then
    echo "==> NOTE: the wake command failed (exit ${woke}). The power log is read all the same."
  fi
  while [ "${n}" -lt "${readings}" ]; do
    n=$((n + 1))
    reading="$(display_reading)"
    if [ "${reading%% *}" = on ]; then
      echo "==> The display came on after the wake (on at ${reading#* }, reading ${n} of ${readings})."
      return 0
    fi
    [ "${n}" -ge "${readings}" ] || sleep "${DISPLAY_WAKE_POLL_SECONDS}"
  done
  DISPLAY_WAKE_READ="${reading}"
  return 1
}

# Succeeds when the display is off and that is acted on. $1 is `before` or
# `after`, for the hosted suite. Every other answer is printed, and fails.
# `before` starts the hold and wakes a display found off or not found at all;
# `after`, and a `before` that succeeds, let the hold go.
display_is_off() {
  [ -n "${DISPLAY_LOG_COMMAND}" ] || return 1
  local reading state detail off=1 acted=yes wakes=""
  [ "${GITHUB_ACTIONS:-}" != "true" ] || acted=""
  if [ "$1" = before ] && [ -n "${acted}" ] && [ -n "${DISPLAY_WAKE_COMMAND}" ]; then
    wakes=yes
  fi
  reading="$(display_reading)"
  state="${reading%% *}"
  detail="${reading#* }"
  if [ "$1" = before ] && [ -n "${acted}" ]; then
    display_hold
  fi
  case "${state}" in
    on)
      echo "==> The display is on (the power log's last display event: on at ${detail}), $1 the hosted suite."
      ;;
    off)
      if [ -z "${acted}" ]; then
        echo "==> NOTE: the power log says the display is off (off at ${detail}), $1 the hosted suite."
        echo "    On a GitHub runner that is printed and not acted on (ovation#972)."
      elif [ -n "${wakes}" ]; then
        echo "==> The display is off (the power log's last display event: off at ${detail}), before the hosted suite."
        echo "    Waking it for the run: ${DISPLAY_WAKE_COMMAND} (ovation#972)."
        if ! display_wake "${DISPLAY_WAKE_READINGS}"; then
          echo "==> The display stayed off after the wake: ${DISPLAY_WAKE_READINGS} readings of the power log, the last of them ${DISPLAY_WAKE_READ}."
          off=0
        fi
      else
        off=0
      fi
      if [ "${off}" -eq 0 ]; then
        DISPLAY_OFF="$1"
        DISPLAY_OFF_SINCE="${detail}"
      fi
      ;;
    *)
      echo "==> NOTE: could not tell whether the display is on: ${detail}."
      if [ -z "${wakes}" ]; then
        echo "    The run continues. A hosted suite that hangs here may be a display that is off (ovation#972)."
      else
        echo "    Waking it in case it is off: ${DISPLAY_WAKE_COMMAND} (ovation#972)."
        if ! display_wake 1; then
          echo "    After the wake the reading is: ${DISPLAY_WAKE_READ}."
          echo "    The run continues. A hosted suite that hangs here may be a display that is off."
        fi
      fi
      ;;
  esac
  if [ "$1" = after ] || [ "${off}" -eq 0 ]; then
    display_release
  fi
  return "${off}"
}
