#!/usr/bin/env python3
"""Run Blurt's window tests in a macOS VM, so they never take this Mac's keyboard or focus.

    tools/vm-test.py lint [--app Blurt.app] [--keep] [lint args…]   build (or take) a test app, run tests/test_gui_layout.py in the VM
    tools/vm-test.py test FILE… [--app Blurt.app]          one of the opt-in app tests (tests/test_*_app.py…) in the VM
    tools/vm-test.py sh 'command'                          run a shell command in the VM (the repo is at $REPO)
    tools/vm-test.py up | down | status                    start the VM headless / stop it / show it
    tools/vm-test.py manual [--fresh]                      your own copy of it, in a window with sound, to try things by hand
                                                           (~/Downloads shared read-only; --fresh: start again from the test VM)
    tools/vm-test.py setup                                 first time only: download the image (~40 GB) and size the VM

The VM is tart's macOS 27 golden image (signed in as admin, SIP off, Homebrew Python). It runs with no window;
no sound in or out; this checkout is shared read-only at "/Volumes/My Shared Files/repo" and results come back through "…/out"
(OUT below). Every app in the VM may take focus freely: that is the point. See docs/design/desktop-app.md §Tests in a VM.
"""
from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VM = os.environ.get("BLURT_VM", "blurt-test")
MANUAL = os.environ.get("BLURT_VM_MANUAL", "blurt-manual")      # the founder's own, by hand: never the tests' one
IMAGE = "ghcr.io/cirruslabs/macos-golden-gate-base:latest"
OUT = Path(os.environ.get("BLURT_VM_OUT", Path(tempfile.gettempdir()) / "blurt-vm-test"))
SHARED = "/Volumes/My Shared Files"
GUEST_APP = "~/t/Blurt.app"


def tart() -> str:
    t = shutil.which("tart") or str(Path.home() / ".local/bin/tart")
    if not Path(t).exists():
        sys.exit("tart is not installed: get tart.app from github.com/cirruslabs/tart/releases (notarized), "
                 "put it in ~/Applications and link ~/.local/bin/tart to tart.app/Contents/MacOS/tart")
    return t


def run(*args: str, check: bool = True, **kw) -> subprocess.CompletedProcess:
    return subprocess.run([tart(), *args], check=check, text=True, **kw)


def state() -> str:
    for vm in json.loads(run("list", "--format", "json", capture_output=True).stdout):
        if vm["Name"] == VM and vm["Source"] == "local":
            return vm["State"]
    return ""


def setup() -> None:
    if not state():
        run("clone", IMAGE, VM)
    run("set", VM, "--cpu", "8", "--memory", "24576", "--display", "1440x900")


def guest(cmd: str, capture: bool = False) -> subprocess.CompletedProcess:
    return run("exec", VM, "bash", "-lc", f'export REPO="{SHARED}/repo" OUT="{SHARED}/out"; {cmd}',
               check=False, capture_output=capture)


def up() -> None:
    s = state()
    if not s:
        sys.exit(f"no VM named {VM}: run `tools/vm-test.py setup` first")
    OUT.mkdir(parents=True, exist_ok=True)
    marker = OUT / "shared-root"
    if s == "running" and marker.exists() and marker.read_text() != str(ROOT):
        down()          # running with another checkout shared: restart with this one
        s = "stopped"
    if s != "running":
        marker.write_text(str(ROOT))
        log = open(OUT / "vm.log", "a")
        # --no-audio: tart passes the VM's speakers and microphone through to this Mac's otherwise; a test never hears or
        # plays anything here (the app reads BLURT_TEST_MIC_WAV), and a sound played into it blocked the app's main thread
        subprocess.Popen([tart(), "run", VM, "--no-graphics", "--no-audio", f"--dir=repo:{ROOT}:ro", f"--dir=out:{OUT}"],
                         stdout=log, stderr=log, stdin=subprocess.DEVNULL, start_new_session=True)
    for _ in range(90):  # the guest agent answers ~20 s after boot
        if guest("true", capture=True).returncode == 0:
            return
        time.sleep(2)
    sys.exit(f"the VM did not answer; see {OUT / 'vm.log'}")


def local_vms() -> dict[str, str]:
    return {vm["Name"]: vm["State"] for vm in json.loads(run("list", "--format", "json", capture_output=True).stdout)
            if vm["Source"] == "local"}


def manual(args: list[str]) -> None:
    """A copy of the test VM to use by hand: a window, its sound and microphone, ~/Downloads to install from. What is done
    there never reaches the test VM, so the tests keep starting from the same clean Mac. The copy is an APFS clone: it takes
    disk only as it changes."""
    vms = local_vms()
    if "--fresh" in args and MANUAL in vms:
        if vms[MANUAL] == "running":
            run("stop", MANUAL)
        run("delete", MANUAL)
        vms.pop(MANUAL)
    if MANUAL not in vms:
        if vms.get(VM) == "running":
            down()          # a running VM can't be cloned
        run("clone", VM, MANUAL)
    elif vms[MANUAL] == "running":
        sys.exit(f"{MANUAL} is open already")
    OUT.mkdir(parents=True, exist_ok=True)
    log = open(OUT / "manual.log", "a")
    subprocess.Popen([tart(), "run", MANUAL, f"--dir=Downloads:{Path.home() / 'Downloads'}:ro"],
                     stdout=log, stderr=log, stdin=subprocess.DEVNULL, start_new_session=True)
    print(f"{MANUAL} is starting in its own window; ~/Downloads is in Finder under My Shared Files. Close the window or "
          f"`tart stop {MANUAL}` to stop it.")


def down() -> None:
    if state() == "running":
        run("stop", VM)


def install_app(app: Path | None) -> None:
    """Build a test app on this Mac (the same build the lint makes) unless given one, and copy it into the VM."""
    if app is None:
        sys.path.insert(0, str(ROOT / "tests"))
        import test_gui_layout
        app = test_gui_layout.build_app(Path(tempfile.mkdtemp(prefix="blurt-vm-build-")))
    dest = OUT / "Blurt.app"
    shutil.rmtree(dest, ignore_errors=True)
    subprocess.run(["ditto", str(app), str(dest)], check=True)
    r = guest(f'mkdir -p ~/t && rm -rf {GUEST_APP} && ditto "$OUT/Blurt.app" {GUEST_APP}')
    if r.returncode:
        sys.exit("could not copy the app into the VM")


def take_app(args: list[str]) -> Path | None:
    """--app P out of args (and P), else None: build one."""
    if "--app" not in args:
        return None
    i = args.index("--app")
    app = Path(args[i + 1]).expanduser()
    del args[i:i + 2]
    return app


def test(args: list[str]) -> int:
    """The opt-in GUI tests (BLURT_GUI_TESTS=1), each run as a script: the VM has no pytest."""
    app = take_app(args)
    up()
    install_app(app)
    code = 0
    for f in args:
        r = guest(f'cd "$REPO" && BLURT_GUI_TESTS=1 BLURT_TEST_FOREGROUND=1 BLURT_GUI_APP={GUEST_APP} python3 -B {f} -v')
        code = code or r.returncode
    return code


def lint(args: list[str]) -> int:
    app = take_app(args)
    up()
    install_app(app)
    rest = " ".join(f"'{a}'" for a in args)
    # In front is fine here: nothing in the VM is yours. -B: the repo is read-only.
    r = guest(f'cd "$REPO" && BLURT_TEST_FOREGROUND=1 python3 -B tests/test_gui_layout.py --app {GUEST_APP} '
              f'--json "$OUT/lint.json" {rest}')
    print(f"problems as JSON: {OUT / 'lint.json'}")
    return r.returncode


def main() -> int:
    if len(sys.argv) < 2 or sys.argv[1] in ("-h", "--help"):
        print(__doc__)
        return 0
    cmd, args = sys.argv[1], sys.argv[2:]
    if cmd == "setup":
        setup()
    elif cmd == "up":
        up()
    elif cmd == "down":
        down()
    elif cmd == "status":
        print(state() or "missing")
    elif cmd == "sh":
        up()
        return guest(" ".join(args)).returncode
    elif cmd in ("lint", "test"):
        # stopped after the run unless --keep: running, it holds 8 cores and 24 GB of this Mac (17 s to start again)
        keep = "--keep" in args
        if keep:
            args.remove("--keep")
        try:
            return lint(args) if cmd == "lint" else test(args)
        finally:
            if not keep:
                down()
    elif cmd == "manual":
        manual(args)
    else:
        sys.exit(f"unknown command {cmd!r}; see --help")
    return 0


if __name__ == "__main__":
    sys.exit(main())
