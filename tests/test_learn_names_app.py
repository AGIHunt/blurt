"""What the Words tab's review list gets from the user's own fixes, in the real app (opt-in GUI test: BLURT_GUI_TESTS=1 on macOS; run it in
the VM: tools/vm-test.py test tests/test_learn_names_app.py). Speech and the cloud model are stand-ins; the typing, the watch of the
field, polish.py and the word list are the app's own. 2026-12-20: 但她, 派子, 模型和, 题我在 had filled the founder's list
(docs/design/dictation.md §Auto-learn)."""
from __future__ import annotations

import http.server
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_gui_layout as gui  # noqa: E402
from test_warm_server_app import SERVER, UV  # noqa: E402

HEARD = "你派几个人去接空中语汇的接口，但他说下周再看。"
EDITED = "你派子个人去接空中云汇的接口，但她说下周再看。"


class Cloud(http.server.BaseHTTPRequestHandler):
    """The cloud service: polish hands the words back; asked about a fix, it knows one name."""
    asked: list = []

    def do_POST(self):
        msgs = json.loads(self.rfile.read(int(self.headers["Content-Length"])))["messages"]
        last = msgs[-1]["content"]
        if "they corrected the text by hand" in msgs[0]["content"]:
            Cloud.asked.append(last)
            text = "空中云汇" if "【空中云】" in last else "none"
        else:
            text = last.rsplit("Dictation: ", 1)[-1]
        out = json.dumps({"choices": [{"message": {"role": "assistant", "content": text}, "finish_reason": "stop"}], "usage": {}}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)

    def log_message(self, *a):
        pass


@unittest.skipUnless(sys.platform == "darwin" and os.environ.get("BLURT_GUI_TESTS") == "1", "GUI test")
class LearnNames(unittest.TestCase):
    def start(self, polish) -> None:
        Cloud.asked = []
        self.tmp = Path(tempfile.mkdtemp()).resolve()
        app = Path(os.environ["BLURT_GUI_APP"]).expanduser() if os.environ.get("BLURT_GUI_APP") else gui.build_app(self.tmp)
        srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Cloud)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        self.addCleanup(srv.shutdown)
        home, ws, skill = self.tmp / "home", self.tmp / "ws", self.tmp / "skill"
        shutil.copytree(gui.ROOT / "skills" / "blurt", skill, ignore=shutil.ignore_patterns("recorder", "__pycache__"))
        (skill / "scripts" / "transcribe.py").write_text(SERVER)
        for d in (home / "bin", home / "dictation", ws):
            d.mkdir(parents=True)
        (home / "bin" / "uv").write_text(UV)
        (home / "bin" / "uv").chmod(0o755)
        (home / "heard.txt").write_text(HEARD)
        # a suggestion from before, which nobody had judged
        (home / "dictation" / "vocabulary.json").write_text(json.dumps({"schema": 2, "terms": [
            {"term": "模型和", "sounds_like": ["模型而"], "source": "learned", "state": "suggested", "seen": 1}]}))
        (home / "config.json").write_text(json.dumps({
            "record": {"install_app": False, "dictation": {"cloud_hint_shown": True, "sounds": False, "style": "light"},
                       "cloud": {"v": 2, "services": [{"id": "custom-1", "preset": "custom-openai", "name": "Test",
                                                       "base_url": f"http://127.0.0.1:{srv.server_port}/v1"}], "jobs": {"polish": polish}}},
            "skill_dir": str(skill), "app": {"onboarded": True}}))
        wav = self.tmp / "said.wav"
        subprocess.run(["say", "-o", str(wav), "--data-format=LEI16@16000", "one two three four five six"], check=True)
        self.app = gui.App(gui.isolated_copy(app, self.tmp), home, ws, "zh-Hans", self.tmp / "app.log")
        self.app.extra_env = {"PATH": f"{home / 'bin'}:/usr/bin:/bin:/usr/sbin:/sbin:{os.environ.get('PATH', '')}",
                              "BLURT_TEST_CLOUD_KEY": "test", "BLURT_TEST_PASTEBOARD": f"dev.blurt.test.learn.{os.getpid()}"}
        self.app.start()
        self.addCleanup(self.app.stop)
        for c in ("dictation testpad", "dictation watch seconds 3", f"dictation wav {wav}"):
            self.do(c)

    def do(self, cmd, settle=0.4):
        self.app.do(cmd, "shell", settle)

    def pad(self) -> str:
        self.app.mark()
        self.do("dictation testpad text", settle=0)
        return self.app.wait("dictation_testpad")["text"]

    def words(self) -> dict:
        self.app.mark()
        self.do("dictation vocab list", settle=0)
        return self.app.wait("dictation_vocab_list")

    def dictate_and_fix(self) -> list[dict]:
        self.app.mark()
        self.do("dictation toggle", settle=0)
        self.app.wait("dictation_start", timeout=20)
        time.sleep(3)           # the words being said
        self.do("dictation toggle", settle=0)
        self.app.wait("dictation_watch", timeout=30, state="start")
        self.assertIn("空中语汇", self.pad())
        self.app.mark()
        self.do("dictation testpad set " + EDITED)
        n = self.app.wait("dictation_watch", timeout=15, state="learn")["fixes"]
        until = time.time() + 15
        while len(got := [e for e in self.app.events() if e.get("event") == "dictation_learn"]) < n and time.time() < until:
            time.sleep(0.1)
        return got

    def test_only_the_whole_name_waits_for_the_user(self):
        self.start({"service": "custom-1", "model": "test"})
        self.assertEqual(self.words()["suggestions"], [], "the unjudged one from before is gone")
        got = self.dictate_and_fix()
        self.assertEqual(len(Cloud.asked), len(got))
        self.assertGreater(len(got), 1)
        self.assertEqual([w.split("|")[0] for w in self.words()["suggestions"]], ["空中云汇"])
        self.assertEqual(sorted({e["result"] for e in got}), ["plain", 'suggested("空中云汇")'])

    def test_a_fix_sent_at_once_is_learned(self):
        """A chat's box holds only the dictation: fixed, sent within the second, and it shows its placeholder (#183, #224)."""
        self.start({"service": "custom-1", "model": "test"})
        self.do("dictation watch seconds 60")
        self.app.mark()
        self.do("dictation toggle", settle=0)
        self.app.wait("dictation_start", timeout=20)
        time.sleep(3)
        self.do("dictation toggle", settle=0)
        self.app.wait("dictation_watch", timeout=30, state="start")
        self.app.mark()
        self.do("dictation testpad set " + EDITED, settle=0)
        self.do("dictation watch key return", settle=0)
        self.do("dictation testpad set 发消息", settle=0)
        self.assertGreater(self.app.wait("dictation_watch", timeout=5, state="learn")["fixes"], 1)
        until = time.time() + 15
        while not self.words()["suggestions"] and time.time() < until:
            time.sleep(0.3)
        self.assertEqual([w.split("|")[0] for w in self.words()["suggestions"]], ["空中云汇"])

    def test_nothing_is_offered_with_polish_on_this_mac(self):
        self.start("local")
        got = self.dictate_and_fix()
        self.assertEqual({e["result"] for e in got}, {"plain"})
        self.assertEqual((self.words()["suggestions"], Cloud.asked), ([], []))


if __name__ == "__main__":
    unittest.main()
