import os
import time

_LOOK_SECONDS = 0.02
_LOOKS = int(os.environ.get("CLOCK_LOOKS") or 20000)
_looked = 0
_last_read = None


def _file():
    return os.environ.get("OVATION_CLOCK", "")


def _refuse(why):
    raise SystemExit("REFUSED: OVATION_CLOCK names %s, which %s." % (_file(), why))


def now():
    global _looked, _last_read
    path = _file()
    if not path:
        return time.monotonic()
    try:
        with open(path, encoding="utf-8") as handle:
            read = float(handle.readline().split()[0])
    except (OSError, IndexError, ValueError):
        _refuse("holds no time")
    if read != _last_read:
        _looked, _last_read = 0, read
    return read


def slice_of(seconds):
    global _looked
    if not _file():
        return seconds
    _looked += 1
    if _looked > _LOOKS:
        _refuse("nobody moved in %d looks, so this wait would never end" % _LOOKS)
    return min(seconds, _LOOK_SECONDS)
