"""Bounded child-process readiness for synthetic FIFO regressions; not native evidence."""
import os
import select
import subprocess
import time


SETUP_GUARD_SECONDS = 30


def run_after_readiness(test, command, marker, *, setup_seconds, phase_seconds):
    """Run a child; return (stdout, stderr) text, or fail with its phase and diagnostics."""
    process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    stdout = stderr = b''
    try:
        received = b''
        deadline = time.monotonic() + setup_seconds
        while received != marker:
            remaining = deadline - time.monotonic()
            if remaining <= 0 or not select.select([process.stdout], [], [], remaining)[0]:
                phase = f'setup did not report readiness within {setup_seconds} s'
                break
            byte = os.read(process.stdout.fileno(), 1)
            if not byte:
                phase = 'child exited during setup before readiness'
                break
            received += byte
            if not marker.startswith(received):
                phase = 'child wrote unexpected output during setup'
                break
        else:
            phase = None
        if phase is None:
            try:
                stdout, stderr = process.communicate(timeout=phase_seconds)
            except subprocess.TimeoutExpired:
                phase = f'measured phase exceeded its {phase_seconds}-second bound after readiness'
                stdout = stderr = b''
            else:
                if process.returncode == 0:
                    return (received + stdout).decode(), stderr.decode()
                stdout_text = (received + stdout).decode("utf-8", errors="replace")
                stderr_text = stderr.decode("utf-8", errors="replace")
                test.assertEqual(process.returncode, 0, stdout_text + stderr_text)
        process.kill()
        rest, err = process.communicate(timeout=10)
        test.fail(f'{phase}; exit {process.returncode}; '
                  f'stdout={(received + stdout + rest).decode("utf-8", errors="replace")!r}; '
                  f'stderr={(stderr + err).decode("utf-8", errors="replace")!r}')
    finally:
        if process.poll() is None:
            process.kill()
        process.wait(timeout=10)
        process.stdout.close()
        process.stderr.close()
