# ovation#972. Whether this Mac's display is on, for the test runner to ask
# before and after the hosted suite.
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
# every run on a Mac whose log had just been rotated.
#
# ON A GITHUB RUNNER AN OFF READING IS PRINTED AND NOT ACTED ON. What a runner's
# power log says was not measured before this was written, and the hosted suite
# passes there, so an off reading on one would be a fact about the runner's
# image, never about a person's screen. The reading is printed on every run, so
# the first run there shows which it is.
#
# NOT SEEN: a display that goes off and comes back between two readings.
#
# The caller sets DISPLAY_LOG_COMMAND, the command that prints the power log, and
# leaves it empty to ask nothing. `display_is_off` sets DISPLAY_OFF and
# DISPLAY_OFF_SINCE in the caller when it succeeds.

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

# Succeeds when the display is off and that is acted on. $1 is `before` or
# `after`, for the hosted suite. Every other answer is printed, and fails.
display_is_off() {
  [ -n "${DISPLAY_LOG_COMMAND}" ] || return 1
  local reading state detail
  reading="$(display_reading)"
  state="${reading%% *}"
  detail="${reading#* }"
  case "${state}" in
    on)
      echo "==> The display is on (the power log's last display event: on at ${detail}), $1 the hosted suite."
      return 1
      ;;
    off)
      if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
        echo "==> NOTE: the power log says the display is off (off at ${detail}), $1 the hosted suite."
        echo "    On a GitHub runner that is printed and not acted on (ovation#972)."
        return 1
      fi
      DISPLAY_OFF="$1"
      DISPLAY_OFF_SINCE="${detail}"
      return 0
      ;;
    *)
      echo "==> NOTE: could not tell whether the display is on: ${detail}."
      echo "    The run continues. A hosted suite that hangs here may be a display that is off (ovation#972)."
      return 1
      ;;
  esac
}
