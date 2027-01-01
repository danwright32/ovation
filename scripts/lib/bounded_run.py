"""Run a program for at most so many seconds, and end everything it started when it overruns."""
import os
import signal
import subprocess

import clock


class Overran(Exception):
    pass


def run(command, seconds, **how):
    ends = clock.now() + seconds
    process = subprocess.Popen(command, start_new_session=True, **how)
    try:
        while True:
            try:
                out, err = process.communicate(timeout=clock.slice_of(max(ends - clock.now(), 0)))
                return subprocess.CompletedProcess(command, process.returncode, out, err)
            except subprocess.TimeoutExpired:
                if clock.now() >= ends:
                    raise Overran(shown(seconds))
    except BaseException:
        _stop(process)
        raise


def shown(seconds):
    return "%g" % seconds


def _stop(process):
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except (ProcessLookupError, PermissionError):
        process.kill()
    process.wait()
    for stream in (process.stdout, process.stderr):
        if stream:
            stream.close()
