"""The speech server the app waits for at the key-down, in the real app (opt-in GUI test: BLURT_GUI_TESTS=1 on macOS; run it in the
VM: tools/vm-test.py test tests/test_warm_server_app.py). A stand-in server, no model: told to exit, its run file goes but its process
stays, as a Python stuck in its teardown does. The next dictation must end it and start a fresh one instead of waiting for it
(2026-12-18: 85 s without a speech model, docs/design/dictation.md §The slowest takes)."""
from __future__ import annotations

import json
import os
import shutil
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_gui_layout as gui  # noqa: E402

SERVER = '''"""A stand-in for transcribe.py: the dictation models' answer, and a server that lingers once it was told to exit."""
import json, os, signal, socket, sys, time
from pathlib import Path
if __name__ != "__main__":
    raise ImportError("a stand-in")      # polish.py imports transcribe.py to look at the hardware
RUN = Path(os.environ["BLURT_HOME"]) / "run" / "asr-serve.json"
if sys.argv[1:2] == ["dictation-models"]:
    m = {"id": "qwen3-asr-0.6b-mlx", "name": "Qwen3-ASR 0.6B", "backend": "qwen3-asr-mlx", "size_mb": 1010, "ram_mb": 2100, "installed": True,
         "files": True, "builtin": False, "vocab": "context", "recommended": True, "fits": True}
    print(json.dumps({"ok": True, "configured": None, "configured_installed": False, "recommended": m["id"], "selected": m["id"],
                      "selected_installed": True, "selected_cloud": False, "weak": False, "cloud_allowed": True, "ready": True,
                      "missing": [], "vad": True, "models": [m]}))
elif sys.argv[1:2] == ["serve"]:
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    heard = Path(os.environ["BLURT_HOME"]) / "heard.txt"        # what every piece of speech is (test_learn_names_app.py)
    s = socket.socket(); s.bind(("127.0.0.1", 0)); s.listen(4)
    RUN.parent.mkdir(parents=True, exist_ok=True)
    RUN.write_text(json.dumps({"pid": os.getpid(), "port": s.getsockname()[1], "token": "t"}))
    while True:
        c, _ = s.accept()
        req = json.loads(c.makefile().readline() or "{}")
        c.sendall((json.dumps({"ok": True, "pid": os.getpid(), "loaded": True, "language": "zh",
                              "text": heard.read_text() if heard.exists() else ""}, ensure_ascii=False) + "\\n").encode()); c.close()
        if req.get("cmd") == "exit":
            RUN.unlink(); time.sleep(600)
else:
    print(json.dumps({"ok": False, "code": "error", "error": "stand-in"})); sys.exit(1)
'''
UV = """#!/bin/sh
# `uv run -q [--with X] script args…`: the script under python3, as a child of this process (as uv runs it)
shift; while [ "${1#-}" != "$1" ]; do [ "$1" = --with ] && shift; shift; done
python3 "$@" & wait $!
"""


def alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False


@unittest.skipUnless(sys.platform == "darwin" and os.environ.get("BLURT_GUI_TESTS") == "1", "GUI test")
class WarmServer(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp()).resolve()       # /private/var…, as `ps` names the app
        app = Path(os.environ["BLURT_GUI_APP"]).expanduser() if os.environ.get("BLURT_GUI_APP") else gui.build_app(self.tmp)
        self.home, ws, skill = self.tmp / "home", self.tmp / "ws", self.tmp / "skill"
        shutil.copytree(gui.ROOT / "skills" / "blurt", skill, ignore=shutil.ignore_patterns("recorder", "__pycache__"))
        (skill / "scripts" / "transcribe.py").write_text(SERVER)
        for d in (self.home / "bin", ws):
            d.mkdir(parents=True)
        uv = self.home / "bin" / "uv"
        uv.write_text(UV)
        uv.chmod(0o755)
        (self.home / "config.json").write_text(json.dumps({
            "record": {"install_app": False, "dictation": {"cloud_hint_shown": True, "sounds": False, "polish": "off"}},
            "skill_dir": str(skill), "app": {"onboarded": True}}))
        self.app = gui.App(gui.isolated_copy(app, self.tmp), self.home, ws, "en", self.tmp / "app.log")
        self.app.extra_env = {"PATH": f"{self.home / 'bin'}:/usr/bin:/bin:/usr/sbin:/sbin:{os.environ.get('PATH', '')}"}
        self.app.start()
        self.addCleanup(self.app.stop)
        self.do("dictation testpad")

    def do(self, cmd, settle=0.4):
        self.app.do(cmd, "shell", settle)

    def server(self, other_than: int | None = None, timeout: float = 20) -> int:
        until = time.time() + timeout
        while time.time() < until:
            try:
                pid = json.loads((self.home / "run" / "asr-serve.json").read_text())["pid"]
                if pid != other_than:
                    return pid
            except (OSError, ValueError):
                pass
            time.sleep(0.05)
        self.fail("no speech server came up\n" + (self.tmp / "app.log").read_text()[-3000:])

    def take(self):
        self.app.mark()
        self.do("dictation toggle", settle=0)
        self.app.wait("dictation_start", timeout=20)

    def test_a_server_that_lingers_is_replaced(self):
        self.take()
        first = self.server()
        self.do("dictation cancel", settle=1)
        self.app.mark()
        self.do("dictation memory-pressure critical", settle=0)
        self.assertEqual(self.app.wait("memory_pressure", timeout=10)["ended"], ["asr-serve"])
        self.assertFalse((self.home / "run" / "asr-serve.json").exists())
        self.assertTrue(alive(first), "the stand-in lingers: that is what is tested")
        self.take()
        t0 = time.time()
        second = self.server(other_than=first)
        print(f"a fresh server {time.time() - t0:.2f} s after the key-down")
        self.assertIn(first, self.app.wait("warm_server_replaced", timeout=5)["pids"])
        for _ in range(50):
            if not alive(first):
                break
            time.sleep(0.1)
        self.assertFalse(alive(first), "the old process is gone, not left behind")
        self.assertTrue(alive(second))
        self.do("dictation cancel")


if __name__ == "__main__":
    unittest.main()
