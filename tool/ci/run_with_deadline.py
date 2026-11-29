#!/usr/bin/env python3
"""Run a command, but not for ever (used by CI).

    python3 tool/ci/run_with_deadline.py --seconds 1200 --log test.log -- flutter test ...

The command's standard output and standard error go to the log file. The exit
status is the command's own, or 124 when the command was still running at the
deadline and had to be stopped (the number GNU `timeout` uses).

Why this exists. A test that drives a simulator can wait for ever: for the
app to start, for a debugger connection, for a frame that never comes. A
hosted runner lets it wait for six hours and then discards everything, the
log included. macOS has no `timeout` command, and stopping only the first
process would leave the ones it started (xcodebuild, the Dart VM) running.
So the command is started in its own process group, and at the deadline the
whole group is stopped: first asked to (SIGTERM), then made to (SIGKILL).

    python3 tool/ci/run_with_deadline.py --self-test

runs a few short commands through the same code and checks what comes back.
CI does that on the runner before it relies on the deadline.

Standard library only. Works with Python 3.9 or later.
"""

from __future__ import annotations

import argparse
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time

TIMED_OUT = 124
POSIX = os.name == "posix"


def _stop(process: subprocess.Popen, force: bool) -> None:
    """Signals everything the command started, not only its first process."""
    try:
        if POSIX:
            os.killpg(process.pid, signal.SIGKILL if force else signal.SIGTERM)
        else:
            # Windows has no process group to signal and no polite request:
            # end the whole tree. Only reached when the helper is tried locally.
            subprocess.run(
                ["taskkill", "/T", "/F", "/PID", str(process.pid)],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                check=False,
            )
    except OSError:
        pass  # Already gone.


def run(command: list[str], log_path: str, seconds: float, grace: float = 10.0) -> int:
    """Runs `command`. Returns its exit status, or TIMED_OUT if it was stopped."""
    with open(log_path, "wb") as log:
        process = subprocess.Popen(
            command,
            stdin=subprocess.DEVNULL,
            stdout=log,
            stderr=subprocess.STDOUT,
            # A new session is also a new process group, led by this process.
            start_new_session=POSIX,
        )

        def cancelled(signum, _frame):
            # The runner is cancelling the step. The command is in a group of
            # its own, so it would not hear about it unless told.
            _stop(process, force=False)
            try:
                process.wait(timeout=grace)
            except subprocess.TimeoutExpired:
                pass
            _stop(process, force=True)
            sys.exit(128 + signum)

        for name in ("SIGINT", "SIGTERM", "SIGHUP"):
            if hasattr(signal, name):
                signal.signal(getattr(signal, name), cancelled)

        try:
            status = process.wait(timeout=seconds)
        except subprocess.TimeoutExpired:
            status = None

        if status is not None:
            # Killed by a signal: report it the way a shell would.
            return status if status >= 0 else 128 - status

        _stop(process, force=False)
        try:
            process.wait(timeout=grace)
        except subprocess.TimeoutExpired:
            pass
        # Whatever the first process did with the request, leave nothing behind.
        _stop(process, force=True)
        process.wait()
        return TIMED_OUT


def _alive(pid: int) -> bool:
    """POSIX only: on Windows os.kill would end the process it is asked about."""
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except OSError:
        return True
    # A process that has ended but has not been collected by its parent yet
    # still answers. `ps` tells the two apart: such a process is in state Z.
    try:
        listing = subprocess.run(
            ["ps", "-o", "stat=", "-p", str(pid)],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            universal_newlines=True,
            timeout=10,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return True
    state = listing.stdout.strip()
    return bool(state) and not state.startswith("Z")


def _gone_within(pid: int, seconds: float) -> bool:
    limit = time.monotonic() + seconds
    while time.monotonic() < limit:
        if not _alive(pid):
            return True
        time.sleep(0.2)
    return not _alive(pid)


def self_test() -> int:
    """Puts short commands through `run` and checks the results."""
    python = sys.executable
    failures: list[str] = []

    def check(name: str, passed: bool, detail: str = "") -> None:
        print(("ok      " if passed else "FAILED  ") + name + (f" ({detail})" if detail else ""))
        if not passed:
            failures.append(name)

    def read(path: str) -> str:
        with open(path, encoding="utf-8", errors="replace") as handle:
            return handle.read()

    folder = tempfile.mkdtemp(prefix="deadline-self-test-")
    try:
        log = os.path.join(folder, "out.log")

        status = run([python, "-c", "import sys; print('hello'); print('oops', file=sys.stderr)"], log, seconds=60)
        check("a command that succeeds returns 0", status == 0, f"status {status}")
        text = read(log)
        check("its output and its errors are both in the log", "hello" in text and "oops" in text)

        status = run([python, "-c", "import sys; sys.exit(3)"], log, seconds=60)
        check("a command that fails keeps its exit status", status == 3, f"status {status}")

        # A parent that starts a child, after which both wait far longer than
        # the deadline: the shape of a build tool stuck on something it ran.
        parent = (
            "import subprocess, sys, time\n"
            "child = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(300)'])\n"
            "print(child.pid, flush=True)\n"
            "time.sleep(300)\n"
        )
        started = time.monotonic()
        status = run([python, "-c", parent], log, seconds=5, grace=3)
        elapsed = time.monotonic() - started
        check("a command that outlives its deadline returns 124", status == TIMED_OUT, f"status {status}")
        check("and is stopped soon after the deadline", elapsed < 30, f"{elapsed:.1f} s")
        if POSIX:
            words = read(log).split()
            if words and words[0].isdigit():
                pid = int(words[0])
                check("and so is the process it had started", _gone_within(pid, 10), f"pid {pid}")
            else:
                check("and so is the process it had started", False, "the child never reported its pid")

            # A command that refuses to stop when asked must be made to.
            stubborn = (
                "import signal, time\n"
                "signal.signal(signal.SIGTERM, signal.SIG_IGN)\n"
                "print('ready', flush=True)\n"
                "time.sleep(300)\n"
            )
            started = time.monotonic()
            status = run([python, "-c", stubborn], log, seconds=5, grace=2)
            elapsed = time.monotonic() - started
            check("a command that ignores the request is stopped anyway", status == TIMED_OUT, f"status {status}")
            check("within the grace period", elapsed < 30, f"{elapsed:.1f} s")
        else:
            print("skipped the process-group checks: they need a POSIX system")
    finally:
        shutil.rmtree(folder, ignore_errors=True)

    if failures:
        print(f"{len(failures)} check(s) failed")
        return 1
    print("the deadline helper behaves as expected")
    return 0


def main(argv: list[str]) -> int:
    if "--" in argv:
        split = argv.index("--")
        options, command = argv[:split], argv[split + 1 :]
    else:
        options, command = argv, []

    parser = argparse.ArgumentParser(
        description="Run a command with a deadline; exit 124 if it had to be stopped.",
        usage="%(prog)s --seconds N --log FILE -- COMMAND [ARGUMENT ...]\n       %(prog)s --self-test",
    )
    parser.add_argument("--seconds", type=float, help="how long the command may run")
    parser.add_argument("--log", help="file that receives the command's output")
    parser.add_argument("--grace", type=float, default=10.0, help="seconds between asking and forcing (default 10)")
    parser.add_argument("--self-test", action="store_true", help="check this helper on the current machine")
    args = parser.parse_args(options)

    if args.self_test:
        return self_test()
    if not command or args.seconds is None or not args.log:
        parser.error("--seconds, --log and a command after -- are required")

    status = run(command, args.log, args.seconds, args.grace)
    if status == TIMED_OUT:
        print(f"Stopped after {args.seconds:.0f} seconds: {' '.join(command[:4])}", file=sys.stderr)
    return status


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
