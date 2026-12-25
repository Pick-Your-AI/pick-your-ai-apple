#!/usr/bin/env python3
"""Install/launch on an available iPhone and iPad simulator; no device claim."""
import argparse
import json
import os
import re
import shlex
import signal
import subprocess
import sys
import time
import uuid

COMMAND_TIMEOUT_SECONDS = 60
COMMAND_REAP_TIMEOUT_SECONDS = 5
INSTALL_TIMEOUT_SECONDS = 3 * 60
BOOT_TIMEOUT_SECONDS = 5 * 60
CLEANUP_TIMEOUT_SECONDS = 60
DIAGNOSTIC_TIMEOUT_SECONDS = 15
APP_BUNDLE_ID = "invalid.pickyourai.localpreview"
# A system app present in every iOS simulator runtime. Launching it moves the
# owned app out of the foreground without any app-specific automation.
BACKGROUND_BUNDLE_ID = "com.apple.Preferences"
# Time for the scene phase change and its draft save to run before resuming.
LIFECYCLE_SETTLE_SECONDS = 3
# Where PlannerApp keeps its local draft store inside the app's data container.
DRAFTS_RELATIVE_PATH = ("Library", "Application Support", "LocalDrafts")
DRAFTS_STORE_NAME = "drafts.sqlite"
# Bytes left in place of the drafts folder. The app must not delete or rewrite them.
UNUSABLE_STORAGE_MARKER = b"Pick Your AI simulator smoke: unusable local storage\n"
# After a first boot, background work can leave the simulator unresponsive for
# minutes although bootstatus has returned (#461). Wait until it answers a no-op
# promptly several times in a row. Host load is not used: it stays high long after.
RESPONSIVE_TIMEOUT_SECONDS = 5 * 60
RESPONSIVE_PROBE_TIMEOUT_SECONDS = 30
RESPONSIVE_SECONDS = 2.0
RESPONSIVE_SAMPLES = 5
RESPONSIVE_INTERVAL_SECONDS = 5


SNAPSHOT_TIMEOUT_SECONDS = 3
SNAPSHOT_MAX_ROWS = 40
SNAPSHOT_MAX_CHARS = 4096
SNAPSHOT_PROCESSES = frozenset({
    "simctl", "Simulator", "SimulatorTrampoline", "simulatord",
    "CoreSimulatorService", "com.apple.CoreSimulator.CoreSimulatorService",
    "launchd_sim", "SpringBoard", "backboardd", "runningboardd",
    "launchservicesd", "installd", "Planner",
})
SNAPSHOT_SERVICES = frozenset({
    "com.apple.SpringBoard", "com.apple.backboardd", "com.apple.runningboardd",
    "com.apple.lsd", "com.apple.installd",
})


def snapshot_rows(kind, output):
    """Release only fixed resource fields; never print raw process arguments."""
    if isinstance(output, bytes):
        output = output.decode("utf-8", errors="replace")
    rows, size, truncated = [], 0, False
    for line in (output or "").splitlines():
        selected = None
        if kind == "memory":
            if re.fullmatch(r"Mach Virtual Memory Statistics: \(page size of [0-9]+ bytes\)", line):
                selected = line
            elif re.fullmatch(r"(Pages (free|active|inactive|speculative|wired down|purgeable|stored in compressor|occupied by compressor)|Pageouts|Swapins|Swapouts):\s+[0-9]+\.", line):
                selected = " ".join(line.split())
        elif kind == "processes":
            fields = line.split(None, 5)
            if len(fields) == 6:
                pid, parent, state, cpu, rss, path = fields
                name = path.rsplit("/", 1)[-1]
                if (name in SNAPSHOT_PROCESSES and re.fullmatch(r"[0-9]+", pid)
                        and re.fullmatch(r"[0-9]+", parent) and re.fullmatch(r"[A-Za-z+<>-]+", state)
                        and re.fullmatch(r"[0-9]+(?:\.[0-9]+)?", cpu)
                        and re.fullmatch(r"[0-9]+", rss)):
                    selected = " ".join((pid, parent, state, cpu, rss, name))
        elif kind == "services":
            fields = line.split(None, 2)
            if len(fields) == 3:
                pid, status, label = fields
                app_label = f"UIKitApplication:{APP_BUNDLE_ID}"
                if label == app_label or label.startswith(app_label + "["):
                    label = APP_BUNDLE_ID
                if (label in SNAPSHOT_SERVICES or label == APP_BUNDLE_ID) and re.fullmatch(r"-|[0-9]+", pid) and re.fullmatch(r"-?[0-9]+", status):
                    selected = " ".join((pid, status, label))
        if selected is not None:
            if len(rows) == SNAPSHOT_MAX_ROWS or size + len(selected) > SNAPSHOT_MAX_CHARS:
                truncated = True
                break
            rows.append(selected)
            size += len(selected)
    return rows, truncated


def snapshot_probe(kind, command):
    """A short read-only observation; its failure cannot qualify or fail launch."""
    output = None
    try:
        result = subprocess.run(command, capture_output=True, text=True, check=False,
                                timeout=SNAPSHOT_TIMEOUT_SECONDS)
        status = {"exit": result.returncode}
        output = result.stdout
    except subprocess.TimeoutExpired as error:
        status = {"error": "timeout"}
        output = error.stdout
    except Exception as error:
        status = {"error": type(error).__name__}
    rows, truncated = snapshot_rows(kind, output)
    return {"probe": kind, "deadline_seconds": SNAPSHOT_TIMEOUT_SECONDS,
            **status, "rows": rows, "truncated": truncated}


def collect_runtime_snapshot(udid, phase):
    """Observe this verified owned destination without waiting for readiness."""
    try:
        load = list(os.getloadavg())
    except Exception as error:
        load = {"error": type(error).__name__}
    print(json.dumps({"smoke_snapshot": phase, "owned_udid": udid,
                      "host_load_averages": load}, sort_keys=True), flush=True)
    commands = (
        ("memory", ("/usr/bin/vm_stat",)),
        ("processes", ("/bin/ps", "-axo", "pid=,ppid=,state=,%cpu=,rss=,comm=")),
        ("services", ("xcrun", "simctl", "spawn", udid, "launchctl", "list")),
    )
    for kind, command in commands:
        try:
            observation = snapshot_probe(kind, command)
            print(json.dumps({"smoke_snapshot": phase, "owned_udid": udid,
                              **observation}, sort_keys=True), flush=True)
        except Exception as error:
            print(json.dumps({"smoke_snapshot": phase, "owned_udid": udid,
                              "probe": kind, "error": type(error).__name__},
                             sort_keys=True), flush=True)


def report(*args, **kwargs):
    """Logging cannot prevent an owned command or replace its actual result."""
    try:
        print(*args, **kwargs)
    except Exception:
        # stdout/stderr can disappear or fail on flush during runner teardown.
        # The command outcome and the owned cleanup attempts remain authoritative.
        pass


def emit_output(stdout, stderr):
    # TimeoutExpired can contain bytes even when text=True was requested.
    for value, stream in ((stdout, sys.stdout), (stderr, sys.stderr)):
        if isinstance(value, bytes):
            value = value.decode("utf-8", errors="replace")
        if value:
            report(value, end="" if value.endswith("\n") else "\n", file=stream, flush=True)


def close_command_pipes(process):
    for pipe in (process.stdout, process.stderr):
        if pipe is not None:
            try:
                pipe.close()
            except Exception as error:
                report(f"Owned command pipe close failed: {type(error).__name__}",
                       file=sys.stderr, flush=True)


def stop_owned_command(process):
    # A completed wait releases the PID. Never signal a numeric group identity
    # after reaping, because it can then belong to an unrelated new process.
    if process.returncode is not None:
        return
    # start_new_session gives this command its own process group. The group can
    # still contain a child holding our capture pipes after its parent exits.
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    except Exception as error:
        report(f"Owned command group cleanup failed: {type(error).__name__}",
               file=sys.stderr, flush=True)
        try:
            process.kill()
        except ProcessLookupError:
            pass
        except Exception as error:
            report(f"Owned command child cleanup failed: {type(error).__name__}",
                   file=sys.stderr, flush=True)
    # Do not drain pipes which another process might still hold. Reaping the
    # direct child has a separate finite budget and cannot replace its failure.
    close_command_pipes(process)
    try:
        process.wait(timeout=COMMAND_REAP_TIMEOUT_SECONDS)
    except Exception as error:
        report(f"Owned command reap did not complete: {type(error).__name__}",
               file=sys.stderr, flush=True)


def run(*args, timeout=COMMAND_TIMEOUT_SECONDS):
    command = shlex.join(args)
    report(f"Smoke command (deadline {timeout}s): {command}", flush=True)
    try:
        # Invalid diagnostic text must not erase the process result before
        # ownership and cleanup can use it. UUID/inventory parsers still apply.
        if os.name == "posix":
            process = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                       text=True, errors="replace", start_new_session=True)
            succeeded = False
            try:
                stdout, stderr = process.communicate(timeout=timeout)
                result = subprocess.CompletedProcess(args, process.returncode, stdout, stderr)
                succeeded = result.returncode == 0
            finally:
                if not succeeded:
                    stop_owned_command(process)
                close_command_pipes(process)
        else:
            result = subprocess.run(args, capture_output=True, text=True, errors="replace",
                                    check=False, timeout=timeout)
    except subprocess.TimeoutExpired as error:
        emit_output(error.stdout, error.stderr)
        report(f"Smoke command timed out after {timeout}s: {command}", file=sys.stderr, flush=True)
        raise
    emit_output(result.stdout, result.stderr)
    report(f"Smoke command exited {result.returncode}: {command}", flush=True)
    result.check_returncode()
    return result.stdout.strip()


def cleanup_simulator(udid):
    """Only a verified new ID returned by this invocation is eligible."""
    deleted = False
    interruption = None
    for action in ("shutdown", "delete"):
        try:
            try:
                run("xcrun", "simctl", action, udid, timeout=CLEANUP_TIMEOUT_SECONDS)
                if action == "delete":
                    deleted = True
            except (OSError, subprocess.SubprocessError) as error:
                try:
                    print(f"Owned simulator {action} did not complete for {udid}: {error}", file=sys.stderr, flush=True)
                except Exception:
                    # Warning output must not stop owned cleanup or replace the
                    # original operation failure.
                    pass
        except (KeyboardInterrupt, SystemExit) as error:
            # Defer the first interruption until the independent deletion
            # attempt has run; a later one cannot replace it (#465).
            if interruption is None:
                interruption = error
    if interruption is not None:
        raise interruption
    # An already-shutdown simulator can reject shutdown. Successful deletion
    # remains the decisive receipt, matching the actual UI runner's convention.
    return deleted


def collect_launch_diagnostics(udid):
    """Read only the verified owned simulator after its launch command failed."""
    commands = (
        ("xcrun", "simctl", "get_app_container", udid, APP_BUNDLE_ID, "app"),
        ("xcrun", "simctl", "spawn", udid, "log", "show", "--style", "compact",
         "--last", "2m", "--info", "--predicate",
         f'process == "Planner" OR eventMessage CONTAINS "{APP_BUNDLE_ID}"'),
    )
    for command in commands:
        try:
            run(*command, timeout=DIAGNOSTIC_TIMEOUT_SECONDS)
        except Exception as error:
            # Diagnostics are best effort. Their failure must not replace the
            # original launch failure or prevent the remaining finally cleanup.
            try:
                print(f"Launch diagnostic did not complete for {udid}: {error}", file=sys.stderr, flush=True)
            except Exception:
                # An unavailable output sink cannot stop the remaining probes.
                pass


def observe_runtime(udid, phase):
    """Reuse bounded filtered probes without changing required operations or cleanup."""
    try:
        collect_runtime_snapshot(udid, phase)
    except Exception as error:
        try:
            print(json.dumps({"smoke_snapshot": phase, "owned_udid": udid,
                              "error": type(error).__name__}, sort_keys=True), flush=True)
        except Exception:
            # Even an unavailable observation sink must not replace the actual
            # boot/install outcome or prevent finally from attempting owned cleanup.
            pass


def wait_until_responsive(udid, phase):
    """Wait a bounded time for prompt no-op replies from the owned simulator.

    This never passes, fails or retries a required command: the next command runs
    once with its own unchanged deadline, whether or not the simulator settled.
    """
    started = time.monotonic()
    replies, prompt = [], 0
    while prompt < RESPONSIVE_SAMPLES and time.monotonic() - started < RESPONSIVE_TIMEOUT_SECONDS:
        if replies:
            time.sleep(RESPONSIVE_INTERVAL_SECONDS)
        asked = time.monotonic()
        try:
            result = subprocess.run(("xcrun", "simctl", "spawn", udid, "/usr/bin/true"),
                                    capture_output=True, check=False,
                                    timeout=RESPONSIVE_PROBE_TIMEOUT_SECONDS)
            seconds = round(time.monotonic() - asked, 1)
            replies.append(seconds if result.returncode == 0 else f"exit {result.returncode}")
            prompt = prompt + 1 if result.returncode == 0 and seconds <= RESPONSIVE_SECONDS else 0
        except Exception as error:
            replies.append(type(error).__name__)
            prompt = 0
    report(json.dumps({"smoke_responsive": phase, "owned_udid": udid,
                       "responsive": prompt >= RESPONSIVE_SAMPLES,
                       "waited_seconds": round(time.monotonic() - started),
                       "reply_seconds": replies}, sort_keys=True), flush=True)


def launched_pid(output):
    """Read the process ID that `simctl launch` reports for the owned app."""
    if isinstance(output, bytes):
        output = output.decode("utf-8", errors="replace")
    match = re.fullmatch(re.escape(APP_BUNDLE_ID) + r": ([1-9][0-9]{0,9})", (output or "").strip())
    if match is None:
        raise ValueError("Launch did not report a process ID for the app; "
                         "its lifecycle cannot be checked")
    return int(match.group(1))


def exercise_lifecycle(udid, cold_pid):
    """Background, resume and cold-relaunch the owned app on one simulator.

    Resuming must report the same process as the cold start, so the app survived
    leaving the foreground (including its scene-phase draft save). Relaunching
    after termination must report a new process. No device, OS-wide state
    restoration or journey-content claim is made.
    """
    run("xcrun", "simctl", "launch", udid, BACKGROUND_BUNDLE_ID)
    time.sleep(LIFECYCLE_SETTLE_SECONDS)
    resumed = launched_pid(run("xcrun", "simctl", "launch", udid, APP_BUNDLE_ID))
    if resumed != cold_pid:
        raise ValueError(f"App process {cold_pid} did not survive backgrounding; "
                         f"resuming started process {resumed}")
    report(f"Lifecycle: process {cold_pid} resumed from the background on {udid}", flush=True)
    run("xcrun", "simctl", "terminate", udid, APP_BUNDLE_ID)
    relaunched = launched_pid(run("xcrun", "simctl", "launch", udid, APP_BUNDLE_ID))
    if relaunched == cold_pid:
        raise ValueError(f"Relaunch after termination reported the terminated process {cold_pid}")
    report(f"Lifecycle: relaunch after termination started process {relaunched} on {udid}",
           flush=True)


def app_data_container(udid):
    """The owned app's data container on this host, as simctl reports it."""
    path = run("xcrun", "simctl", "get_app_container", udid, APP_BUNDLE_ID, "data")
    if not os.path.isabs(path) or "\n" in path or not os.path.isdir(path):
        raise ValueError("Simulator did not report a usable data container for the app")
    return path


def require_running(udid, pid, phase):
    """Launching a running app reports its existing process; a new one means it exited."""
    time.sleep(LIFECYCLE_SETTLE_SECONDS)
    again = launched_pid(run("xcrun", "simctl", "launch", udid, APP_BUNDLE_ID))
    if again != pid:
        raise ValueError(f"App process {pid} did not stay running {phase}; "
                         f"launching again started process {again}")


def exercise_unusable_storage(udid):
    """Launch with the local drafts folder replaced by a file, then recover.

    PlannerApp must keep running (it shows its storage-unavailable state) and must
    leave the blocking file exactly as it was, so nothing the user had is reset.
    After the file is removed and the earlier folder put back, a relaunch must
    open a usable store again. On-screen content is not checked.
    """
    run("xcrun", "simctl", "terminate", udid, APP_BUNDLE_ID)
    drafts = os.path.join(app_data_container(udid), *DRAFTS_RELATIVE_PATH)
    kept = drafts + ".smoke-kept"
    had_folder = os.path.lexists(drafts)
    if had_folder:
        os.replace(drafts, kept)
    os.makedirs(os.path.dirname(drafts), exist_ok=True)
    with open(drafts, "xb") as blocking:
        blocking.write(UNUSABLE_STORAGE_MARKER)
    blocked = launched_pid(run("xcrun", "simctl", "launch", udid, APP_BUNDLE_ID))
    require_running(udid, blocked, "with unusable local storage")
    if not os.path.isfile(drafts) or os.path.islink(drafts):
        raise ValueError("The app replaced the unusable local storage item")
    with open(drafts, "rb") as blocking:
        if blocking.read() != UNUSABLE_STORAGE_MARKER:
            raise ValueError("The app changed the unusable local storage item")
    report(f"Unusable storage: process {blocked} kept running and left the blocking item "
           f"unchanged on {udid}", flush=True)
    run("xcrun", "simctl", "terminate", udid, APP_BUNDLE_ID)
    os.remove(drafts)
    if had_folder:
        os.replace(kept, drafts)
    recovered = launched_pid(run("xcrun", "simctl", "launch", udid, APP_BUNDLE_ID))
    if recovered == blocked:
        raise ValueError(f"Relaunch after recovery reported the terminated process {blocked}")
    require_running(udid, recovered, "after storage recovery")
    store = os.path.join(drafts, DRAFTS_STORE_NAME)
    if not os.path.isdir(drafts) or os.path.islink(drafts) \
            or not os.path.isfile(store) or os.path.islink(store):
        raise ValueError("The app did not open its local draft store after recovery")
    report(f"Unusable storage: relaunch after recovery started process {recovered} "
           f"and opened its draft store on {udid}", flush=True)


def smoke_destination(device, runtime, family, existing_ids, lifecycle=False,
                      unusable_storage=False, wait_responsive=False):
    udid = None
    cleanup_succeeded = False
    # Track this operation's own failure explicitly; sys.exc_info() would also
    # report an unrelated exception that a caller is handling.
    primary = None
    try:
        name = f"Planner-{family}-CI"
        output = run("xcrun", "simctl", "create", name, device["identifier"], runtime["identifier"])
        if uuid.UUID(output) in existing_ids:
            raise ValueError("Simulator create returned a pre-existing ID; refusing to use or clean it up")
        # Preserve simctl's exact spelling for all commands. A failed/timed-out
        # create, partial output or unparseable ID never establishes ownership.
        udid = output
        report(f"Owned simulator created by this run: {udid} ({name})", flush=True)
        report(f"Smoke launch: {device['name']}, iOS {runtime['version']}", flush=True)
        observe_runtime(udid, "before-boot")
        try:
            run("xcrun", "simctl", "boot", udid)
            run("xcrun", "simctl", "bootstatus", udid, "-b", timeout=BOOT_TIMEOUT_SECONDS)
        except (OSError, subprocess.SubprocessError):
            observe_runtime(udid, "boot-failed")
            raise
        if wait_responsive:
            wait_until_responsive(udid, "before-install")
        observe_runtime(udid, "before-install")
        try:
            run("xcrun", "simctl", "install", udid,
                ".build/native/Build/Products/Debug-iphonesimulator/Planner.app", timeout=INSTALL_TIMEOUT_SECONDS)
        except (OSError, subprocess.SubprocessError):
            observe_runtime(udid, "install-failed")
            raise
        if wait_responsive:
            wait_until_responsive(udid, "before-launch")
        observe_runtime(udid, "before-launch")
        try:
            # This simulator was just created and the app just installed. There
            # is no earlier runner-owned app process to terminate before launch.
            launch_output = run("xcrun", "simctl", "launch", udid, APP_BUNDLE_ID)
        except (OSError, subprocess.SubprocessError):
            observe_runtime(udid, "launch-failed")
            collect_launch_diagnostics(udid)
            raise
        if lifecycle:
            try:
                exercise_lifecycle(udid, launched_pid(launch_output))
            except (OSError, ValueError, subprocess.SubprocessError):
                observe_runtime(udid, "lifecycle-failed")
                collect_launch_diagnostics(udid)
                raise
        if unusable_storage:
            try:
                exercise_unusable_storage(udid)
            except (OSError, ValueError, subprocess.SubprocessError):
                observe_runtime(udid, "unusable-storage-failed")
                collect_launch_diagnostics(udid)
                raise
        run("xcrun", "simctl", "terminate", udid, APP_BUNDLE_ID)
    except BaseException as error:
        primary = error
        raise
    finally:
        if udid is not None:
            try:
                cleanup_succeeded = cleanup_simulator(udid)
            except (KeyboardInterrupt, SystemExit) as interruption:
                if primary is None:
                    raise
                # The original operation failure stays the reported exception.
                try:
                    print(f"Owned simulator cleanup was interrupted for {udid}: "
                          f"{type(interruption).__name__}", file=sys.stderr, flush=True)
                except (Exception, KeyboardInterrupt, SystemExit):
                    pass
    if not cleanup_succeeded:
        raise ValueError(f"Owned simulator cleanup did not delete {udid}; inspect the retained command results")


def main(lifecycle=False, unusable_storage=False, families=None, wait_responsive=False):
    inventory = json.loads(run("xcrun", "simctl", "list", "--json"))
    existing_ids = {uuid.UUID(d["udid"]) for devices in inventory["devices"].values() for d in devices}
    runtimes = [r for r in inventory["runtimes"] if r.get("isAvailable") and r["identifier"].startswith("com.apple.CoreSimulator.SimRuntime.iOS-")]
    if not runtimes:
        raise ValueError("No available iOS simulator runtime")
    runtime = max(runtimes, key=lambda r: tuple(int(v) for v in r["version"].split(".")))
    selected_families = tuple(families) if families else ("iPhone", "iPad")
    for family in selected_families:
        available = [d for d in inventory["devices"].get(runtime["identifier"], [])
                     if d.get("isAvailable") and d["name"].startswith(family)]
        if not available:
            raise ValueError(f"No available {family} for {runtime['name']}")
        compatible = available[0]
        device = next(d for d in inventory["devicetypes"] if d["name"] == compatible["name"])
        smoke_destination(device, runtime, family, existing_ids, lifecycle=lifecycle,
                          unusable_storage=unusable_storage, wait_responsive=wait_responsive)


def parse_arguments(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lifecycle", action="store_true",
                        help="after each cold launch, background, resume and relaunch the app")
    parser.add_argument("--unusable-storage", action="store_true",
                        help="launch with the local drafts folder replaced by a file, then recover")
    parser.add_argument("--wait-responsive", action="store_true",
                        help="before install and first launch, wait a bounded time for prompt simulator replies")
    parser.add_argument("--family", action="append", dest="families", choices=("iPhone", "iPad"),
                        help="restrict smoke checks to the named simulator family (repeatable)")
    return parser.parse_args(argv)


if __name__ == "__main__":
    arguments = parse_arguments()
    try:
        main(lifecycle=arguments.lifecycle, unusable_storage=arguments.unusable_storage,
             families=arguments.families, wait_responsive=arguments.wait_responsive)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        report(f"Simulator smoke could not complete: {error}", file=sys.stderr, flush=True)
        raise SystemExit(1) from error
