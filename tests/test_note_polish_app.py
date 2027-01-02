"""A snap's spoken note is polished once it is saved, in the real Mac app (opt-in GUI test: BLURT_GUI_TESTS=1 on macOS; run it in the
VM: tools/vm-test.py test tests/test_note_polish_app.py). The words heard and the cloud model are stand-ins; the note, polish.py and
what is kept are the app's own (docs/design/dictation-styles.md, A snap's spoken note)."""
from __future__ import annotations

import http.server
import json
import os
import shutil
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_gui_layout as gui  # noqa: E402
from test_note_undo_app import still  # noqa: E402
from test_warm_server_app import UV  # noqa: E402

HEARD = "呃这个这个保存按钮颜色太浅了"
CLEAN = "这个保存按钮颜色太浅了。"


class Cloud(http.server.BaseHTTPRequestHandler):
    asked = 0

    def do_POST(self):
        self.rfile.read(int(self.headers["Content-Length"]))
        Cloud.asked += 1
        out = json.dumps({"choices": [{"message": {"role": "assistant", "content": CLEAN}, "finish_reason": "stop"}], "usage": {}}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)

    def log_message(self, *a):
        pass


@unittest.skipUnless(sys.platform == "darwin" and os.environ.get("BLURT_GUI_TESTS") == "1", "GUI test")
class NotePolish(unittest.TestCase):
    def start(self, **dictation) -> None:
        Cloud.asked = 0
        self.tmp = Path(tempfile.mkdtemp()).resolve()
        app = Path(os.environ["BLURT_GUI_APP"]).expanduser() if os.environ.get("BLURT_GUI_APP") else gui.build_app(self.tmp)
        srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Cloud)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        self.addCleanup(srv.shutdown)
        self.home, ws, skill = self.tmp / "home", self.tmp / "ws", self.tmp / "skill"
        shutil.copytree(gui.ROOT / "skills" / "blurt", skill, ignore=shutil.ignore_patterns("recorder", "__pycache__"))
        for d in (self.home / "bin", ws):
            d.mkdir(parents=True)
        (self.home / "bin" / "uv").write_text(UV)
        (self.home / "bin" / "uv").chmod(0o755)
        (self.home / "config.json").write_text(json.dumps({
            "record": {"install_app": False, "dictation": {"cloud_hint_shown": True, "sounds": False, **dictation},
                       "cloud": {"v": 2, "services": [{"id": "custom-1", "preset": "custom-openai", "name": "Test",
                                                       "base_url": f"http://127.0.0.1:{srv.server_port}/v1"}],
                                 "jobs": {"polish": {"service": "custom-1", "model": "test"}}}},
            "skill_dir": str(skill), "app": {"onboarded": True}}))
        self.ws = ws
        self.app = gui.App(gui.isolated_copy(app, self.tmp), self.home, ws, "zh-Hans", self.tmp / "app.log")
        self.app.extra_env = {"PATH": f"{self.home / 'bin'}:/usr/bin:/bin:/usr/sbin:/sbin:{os.environ.get('PATH', '')}",
                              "BLURT_TEST_CLOUD_KEY": "test", "BLURT_TEST_PASTEBOARD": f"dev.blurt.test.polish.{os.getpid()}",
                              "BLURT_TEST_NOTE_NO_KEY": "1", "BLURT_TEST_NOTE_KEEP_KEY": "1"}
        self.app.start()
        self.addCleanup(self.app.stop)
        time.sleep(2)
        self.png = still(self.tmp / "still.png")

    def do(self, cmd, settle=0.6):
        self.app.do(cmd, "shell", settle)

    def snap(self, *then: str) -> None:
        self.do(f"snapregion 100,100,400,300 {self.png}", settle=1.5)
        self.do(f"notewords {HEARD}")
        for c in then:
            self.do(c)
        self.app.mark()
        self.do("commit", settle=0)

    def note(self) -> dict:
        out: dict = {}
        for f in sorted([*self.home.rglob("shots.jsonl"), *self.ws.rglob("shots.jsonl")]):
            for line in f.read_text().splitlines():
                out.update(json.loads(line))
        return out

    def test_the_words_heard_are_polished(self):
        self.start()
        self.snap()
        self.assertTrue(self.app.wait("note_polish", timeout=30)["changed"])
        time.sleep(0.5)
        n = self.note()
        self.assertEqual((n["said"], n["said_raw"]), (CLEAN, HEARD))

    def test_words_taken_into_the_field_stay(self):
        self.start()
        self.snap("notekey tab")
        time.sleep(4)
        n = self.note()         # (no microphone in the VM: without a recording the words taken are kept as typed ones)
        self.assertEqual((n.get("said") or n["text"], n.get("said_raw"), Cloud.asked), (HEARD, None, 0))

    def test_verbatim_stays_as_heard(self):
        self.start(styles={"default": "verbatim"})
        self.snap()
        time.sleep(4)
        self.assertEqual((self.note()["said"], Cloud.asked), (HEARD, 0))


if __name__ == "__main__":
    unittest.main()
