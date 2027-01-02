"""Only my voice with a cloud model that wants a take whole, in the real app (opt-in GUI test: BLURT_GUI_TESTS=1 on macOS; run it in the
VM: tools/vm-test.py test tests/test_my_voice_cloud_app.py). The take goes to the speech server while it is said, so that who spoke is
known by key-up (docs/design/voiceprint.md §3.4; the server's side: tests/test_voiceprint.py). The speech server is a stand-in."""
from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
import wave
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_gui_layout as gui  # noqa: E402
from test_warm_server_app import UV  # noqa: E402

SERVER = '''"""A stand-in for transcribe.py: a cloud model is chosen; `serve` writes down what it was asked and how each take ended."""
import json, os, socket, sys, threading, time
from pathlib import Path
if __name__ != "__main__":
    raise ImportError("a stand-in")
HOME = Path(os.environ["BLURT_HOME"])
RUN = HOME / "run" / "asr-serve.json"
if sys.argv[1:2] == ["dictation-models"]:
    m = {"id": "qwen3-asr-flash", "name": "Qwen3-ASR Flash", "backend": "dashscope", "size_mb": 0, "ram_mb": 0, "installed": True,
         "files": True, "builtin": False, "vocab": "context", "recommended": False, "fits": True}
    print(json.dumps({"ok": True, "configured": m["id"], "configured_installed": True, "recommended": m["id"], "selected": m["id"],
                      "selected_installed": True, "selected_cloud": True, "weak": False, "cloud_allowed": True, "ready": True,
                      "missing": [], "vad": True, "models": [m]}))
elif sys.argv[1:2] == ["serve"]:
    def one(c):
        f = c.makefile("rb")
        req = json.loads(f.readline() or b"{}")
        said = {"cmd": req.get("cmd"), "model": req.get("model_id"), "t": time.time()}
        a = {"ok": True, "pid": os.getpid(), "loaded": True, "language": "zh", "text": "", "speaker": {"match": True, "dropped": 0, "drop": []}}
        try:
            if req.get("cmd") == "stream":
                n = 0
                while d := f.read1(65536):
                    n += len(d)
                said.update(seconds=n / 32000, end="key-up")
                if (HOME / "refuse").exists():
                    a = {"ok": False, "code": "network", "error": "stand-in"}
                a["text"] = "边听边判断"
            elif req.get("cmd") == "note":
                a["text"] = "整段发送"
        except OSError:
            said["end"] = "reset"
        with open(HOME / "asked.jsonl", "a") as o:
            o.write(json.dumps(said) + "\\n")
        try:
            c.sendall((json.dumps(a, ensure_ascii=False) + "\\n").encode())
        except OSError:
            pass
        f.close(); c.close()
    s = socket.socket(); s.bind(("127.0.0.1", 0)); s.listen(8)
    RUN.parent.mkdir(parents=True, exist_ok=True)
    RUN.write_text(json.dumps({"pid": os.getpid(), "port": s.getsockname()[1], "token": "t"}))
    while True:
        threading.Thread(target=one, args=(s.accept()[0],), daemon=True).start()
else:
    print(json.dumps({"ok": False, "code": "error", "error": "stand-in"})); sys.exit(1)
'''


@unittest.skipUnless(sys.platform == "darwin" and os.environ.get("BLURT_GUI_TESTS") == "1", "GUI test")
class MyVoiceCloud(unittest.TestCase):
    def start(self, on: bool) -> None:
        self.tmp = Path(tempfile.mkdtemp()).resolve()
        app = Path(os.environ["BLURT_GUI_APP"]).expanduser() if os.environ.get("BLURT_GUI_APP") else gui.build_app(self.tmp)
        self.home, ws, skill = self.tmp / "home", self.tmp / "ws", self.tmp / "skill"
        shutil.copytree(gui.ROOT / "skills" / "blurt", skill, ignore=shutil.ignore_patterns("recorder", "__pycache__"))
        (skill / "scripts" / "transcribe.py").write_text(SERVER)
        for d in (self.home / "bin", ws):
            d.mkdir(parents=True)
        (self.home / "bin" / "uv").write_text(UV)
        (self.home / "bin" / "uv").chmod(0o755)
        (self.home / "config.json").write_text(json.dumps({
            "record": {"install_app": False, "dictation": {"cloud_hint_shown": True, "sounds": False, "style": "verbatim", "polish": False,
                                                           "only_my_voice": on, "asr_model": "qwen3-asr-flash"}},
            "skill_dir": str(skill), "app": {"onboarded": True}}))
        wav = self.tmp / "said.wav"
        subprocess.run(["say", "-o", str(wav), "--data-format=LEI16@16000", "one two three four five six"], check=True)
        self.app = gui.App(gui.isolated_copy(app, self.tmp), self.home, ws, "zh-Hans", self.tmp / "app.log")
        self.app.extra_env = {"PATH": f"{self.home / 'bin'}:/usr/bin:/bin:/usr/sbin:/sbin:{os.environ.get('PATH', '')}",
                              "BLURT_TEST_PASTEBOARD": f"dev.blurt.test.myvoice.{os.getpid()}"}
        self.app.start()
        self.addCleanup(self.app.stop)
        # until the app knows which model is chosen, a take is heard as a local one's
        self.app.do("dictation models -", "shell", 0)
        until, got = time.time() + 20, None
        while got != "qwen3-asr-flash" and time.time() < until:
            self.app.mark()
            self.app.do("dictation models state", "shell", 0.2)
            got = self.app.wait("dictation_models_state")["selected"]
        self.assertEqual(got, "qwen3-asr-flash")
        for c in ("dictation testpad", f"dictation wav {wav}"):
            self.app.do(c, "shell", 0.4)

    def asked(self, *cmds) -> list[dict]:
        p = self.home / "asked.jsonl"
        rows = [json.loads(line) for line in p.read_text().splitlines()] if p.exists() else []
        return [r for r in rows if r["cmd"] in cmds]

    def take(self, end: str = "dictation toggle") -> None:
        self.app.mark()
        self.app.do("dictation toggle", "shell", 0)
        self.app.wait("dictation_start", timeout=20)
        time.sleep(3)
        self.app.do(end, "shell", 0)

    def typed(self, text: str) -> None:
        until = time.time() + 20
        while time.time() < until:
            self.app.mark()
            self.app.do("dictation testpad text", "shell", 0)
            if text in (got := self.app.wait("dictation_testpad")["text"]):
                return
            time.sleep(0.3)
        self.fail(f"not typed: {got!r}; asked {self.asked('stream', 'note')}")

    def test_the_take_goes_out_while_it_is_said(self):
        self.start(True)
        self.take()
        self.typed("边听边判断")
        (s,) = self.asked("stream")
        self.assertEqual((s["model"], s["end"]), ("qwen3-asr-flash", "key-up"))
        # all of it: Windows once streamed a take without its first half second
        (kept,) = (self.home / "dictation" / "audio").glob("*.wav")
        with wave.open(str(kept)) as w:
            self.assertAlmostEqual(s["seconds"], w.getnframes() / w.getframerate(), delta=0.1)
        self.assertEqual(self.asked("note"), [], "sent once")

    def test_a_failed_one_is_sent_whole(self):
        self.start(True)
        (self.home / "refuse").touch()
        self.take()
        self.typed("整段发送")

    def test_a_cancelled_take_is_reset(self):
        self.start(True)
        self.take("dictation cancel")
        until = time.time() + 10
        while not self.asked("stream") and time.time() < until:
            time.sleep(0.2)
        self.assertEqual([s["end"] for s in self.asked("stream")], ["reset"])

    def test_off_the_take_goes_whole_at_key_up(self):
        self.start(False)
        self.take()
        self.typed("整段发送")
        self.assertEqual(self.asked("stream"), [])


if __name__ == "__main__":
    unittest.main()
