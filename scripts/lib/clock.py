"""The clock the Python scripts wait by: lib/clock.sh's, read from the same file.

`now()` is the machine's own steady clock, or the time in the file OVATION_CLOCK
names. `slice_of(seconds)` is how long one wait on a process may last before the
clock is looked at again: all of what is left on the real clock, and a moment on
a suite's, since a suite's clock is moved by somebody else. Python never moves the
file and has no parked wait, because the stand-ins its suites use move it.
"""
import os
import time

_LOOK_SECONDS = 0.02


def _file():
    return os.environ.get("OVATION_CLOCK", "")


def now():
    path = _file()
    if not path:
        return time.monotonic()
    try:
        with open(path, encoding="utf-8") as handle:
            return float(handle.readline().split()[0])
    except (OSError, IndexError, ValueError):
        raise SystemExit("REFUSED: OVATION_CLOCK names %s, which holds no time." % path)


def slice_of(seconds):
    return min(seconds, _LOOK_SECONDS) if _file() else seconds
