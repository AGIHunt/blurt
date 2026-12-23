"""Voice edit in the Mac app, end to end (opt-in GUI test: BLURT_GUI_TESTS=1 on macOS): an isolated copy of the app, its own test pad as the
field, `say` as the voice (no microphone), a cloud service of our own on 127.0.0.1 whose answers the test writes, the real speech model.

  BLURT_GUI_TESTS=1 uv run pytest tests/test_voice_edit_app.py -q -s       BLURT_GUI_APP=/path/Blurt.app: an app built already
"""
from __future__ import annotations

import http.server
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_gui_layout as gui  # noqa: E402

MODELS = Path.home() / ".blurt" / "models"


class Service(http.server.BaseHTTPRequestHandler):
    answers: list = []          # what the next requests get; the last one stays
    asked: list = []
    delay = 0.0
    status = 200

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        Service.asked.append(body["messages"][-1]["content"])
        time.sleep(Service.delay)
        a = Service.answers.pop(0) if len(Service.answers) > 1 else Service.answers[0]
        out = json.dumps({"choices": [{"message": {"role": "assistant", "content": json.dumps(a, ensure_ascii=False)},
                                       "finish_reason": "stop"}], "usage": {}}).encode()
        if Service.status != 200:
            out = json.dumps({"error": {"message": "refused by the test"}}).encode()
        self.send_response(Service.status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        try:
            self.wfile.write(out)
        except OSError:
            pass                # the app stopped waiting

    def log_message(self, *a):
        pass


@unittest.skipUnless(sys.platform == "darwin" and os.environ.get("BLURT_GUI_TESTS") == "1" and MODELS.exists(), "GUI test")
class VoiceEdit(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(os.environ.get("BLURT_GUI_OUT") or tempfile.mkdtemp())
        app = Path(os.environ["BLURT_GUI_APP"]) if os.environ.get("BLURT_GUI_APP") else gui.build_app(cls.tmp)
        cls.srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Service)
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()
        home, ws = cls.tmp / "home", cls.tmp / "ws"
        home.mkdir(exist_ok=True)
        ws.mkdir(exist_ok=True)
        if not (home / "models").exists():
            (home / "models").symlink_to(MODELS)
        cls.config = home / "config.json"
        cls.config.write_text(json.dumps({
            "record": {"install_app": False, "dictation": {"cloud_hint_shown": True, "sounds": False, "polish": "off"},
                       "cloud": {"v": 2, "services": [{"id": "custom-1", "preset": "custom-openai", "name": "Test",
                                                       "base_url": f"http://127.0.0.1:{cls.srv.server_port}/v1"}],
                                 "jobs": {"polish": {"service": "custom-1", "model": "test"}}}},
            "skill_dir": str(gui.ROOT / "skills" / "blurt"), "app": {"onboarded": True}}))
        cls.wav = {}
        for name, voice, text in (("edit", "Tingting", "把三点改成四点"), ("said", "Tingting", "明天下午三点开会")):
            f = cls.tmp / f"{name}.wav"
            subprocess.run(["say", "-v", voice, "-o", str(f), "--data-format=LEI16@16000", text], check=True)
            cls.wav[name] = f
        cls.app = gui.App(gui.isolated_copy(app, cls.tmp), home, ws, "zh-Hans", cls.tmp / "app.log")
        cls.app.extra_env = {"BLURT_TEST_CLOUD_KEY": "test", "BLURT_TEST_PASTEBOARD": f"dev.blurt.test.edit.{os.getpid()}",
                             # the pad takes a selection as late as a web page does (Claude, Lark, VS Code: 3–16 ms)
                             "BLURT_TEST_SELECT_LAG": "30"}
        cls.app.start()
        time.sleep(3)
        cls.app.do("dictation testpad", "shell")

    @classmethod
    def tearDownClass(cls):
        if os.environ.get("BLURT_GUI_KEEP") != "1":
            cls.app.stop()
        cls.srv.shutdown()

    def setUp(self):
        Service.asked, Service.delay, Service.status = [], 0.0, 200
        self.do("dictation style app com.apple.TextEdit")

    def do(self, cmd, settle=0.4):
        self.app.do(cmd, "shell", settle)

    def pad(self) -> str:
        self.app.mark()
        self.do("dictation testpad text")
        return self.app.wait("dictation_testpad")["text"]

    def speak(self, name: str, start: str, stop: str):
        self.do(f"dictation wav {self.wav[name]}")
        self.app.mark()
        self.do(start)
        self.app.wait("dictation_start", timeout=20)
        time.sleep(3.2)
        self.do(stop, settle=0)

    def edit(self, *answers, wait="dictation_edit"):
        Service.answers = list(answers)
        self.speak("edit", "dictation edit down", "dictation edit down")
        if wait:
            return self.app.wait(wait, timeout=60)

    def toast(self, text: str):
        self.app.wait("island_toast", timeout=10, text=text)

    FIX = {"replacements": [{"old": "三点", "new": "四点"}]}

    def test_1_a_word_and_undo(self):
        self.do("dictation testpad set 明天下午三点开会。")
        self.edit(self.FIX)
        self.toast("三点 → 四点")
        self.assertEqual(self.pad(), "明天下午四点开会。")
        self.assertIn("三点", Service.asked[0])
        self.assertIn("<instruction>", Service.asked[0])
        self.do("dictation edit undo", settle=1)
        self.assertEqual(self.pad(), "明天下午三点开会。")

    def test_2_a_rewrite_waits_for_apply(self):
        self.do("dictation testpad set 明天下午三点开会，别迟到。")
        self.edit({"rewrite": "各位好，明天下午四点开会，请准时参加。"})
        self.toast("改写 · 未应用")
        self.assertEqual(self.pad(), "明天下午三点开会，别迟到。")
        self.do("dictation edit click", settle=1)
        self.assertEqual(self.pad(), "各位好，明天下午四点开会，请准时参加。")
        self.edit({"rewrite": "改成另外一种完全不同的写法。"})
        self.do("dictation edit discard")
        self.assertEqual(self.pad(), "各位好，明天下午四点开会，请准时参加。")

    def test_3_only_the_selection(self):
        self.do("dictation testpad set 周一三点，周二三点")
        self.do("dictation testpad select 周一三点")
        self.edit(self.FIX)
        self.toast("三点 → 四点")
        self.assertEqual(self.pad(), "周一四点，周二三点")
        self.assertIn('kind="selection">周一三点<', Service.asked[0])

    def test_4_nothing_is_written_when_it_should_not_be(self):
        self.do("dictation testpad set 明天下午三点开会。")
        self.edit({"replacements": [{"old": "八点", "new": "四点"}]})
        self.toast("未找到要修改的内容。")
        self.assertEqual(len(Service.asked), 2)             # asked once more, silently
        self.assertEqual(self.pad(), "明天下午三点开会。")
        # typed meanwhile
        Service.delay = 2.5
        self.edit(self.FIX, wait=None)
        t0 = time.time()
        while len(Service.asked) < 3 and time.time() - t0 < 40:
            time.sleep(0.1)
        self.do("dictation testpad replace 开会 => 见面", settle=0)
        self.toast("文字有变动，已取消修改。")
        self.assertEqual(self.pad(), "明天下午三点见面。")
        # Esc while it is on its way
        self.edit(self.FIX, wait=None)
        t0 = time.time()
        while len(Service.asked) < 4 and time.time() - t0 < 40:
            time.sleep(0.1)
        self.do("dictation cancel", settle=3)
        self.assertEqual(self.pad(), "明天下午三点见面。")

    def test_5_the_last_dictation_in_a_terminal(self):
        self.do("dictation style app com.apple.Terminal")
        self.do("dictation testpad set $ ")
        self.speak("said", "dictation toggle", "dictation toggle")
        self.app.wait("dictation_landed", timeout=60)
        time.sleep(1)
        said = self.pad()
        three = next(x for x in ("三点", "3 点", "3点", "三 点") if x in said)        # as the speech model writes it
        fix = {"replacements": [{"old": three, "new": "四点"}]}
        self.edit(fix)
        self.toast(f"{three} → 四点")
        self.assertEqual(self.pad(), said.replace(three, "四点"))
        self.assertNotIn("$", Service.asked[0].split("<target")[1].split("</target>")[0])      # never the screen
        self.do("dictation edit undo", settle=1)
        self.assertEqual(self.pad(), said)
        # a key since: the line isn't known any more
        self.do("dictation edit touch")
        self.edit(fix, wait="dictation_edit_failed")
        self.assertEqual(self.pad(), said)

    def test_5b_several_dictations_in_a_terminal(self):
        self.do("dictation style app com.apple.Terminal")
        self.do("dictation edit touch")
        self.do("dictation testpad set $ ")
        for _ in range(2):
            self.speak("said", "dictation toggle", "dictation toggle")
            self.app.wait("dictation_landed", timeout=60)
            time.sleep(1)
        said = self.pad()
        three = next(x for x in ("三点", "3 点", "3点", "三 点") if x in said)
        self.assertEqual(said.count(three), 2)
        self.edit({"replacements": [{"old": three, "new": "四点", "occurrence": 1}]})       # the first of the two, not the last dictation
        self.toast(f"{three} → 四点")
        self.assertEqual(self.pad(), said.replace(three, "四点", 1))
        self.do("dictation edit undo", settle=1)
        self.assertEqual(self.pad(), said)

    def test_6_said_at_the_start(self):
        self.do("dictation testpad set \\n")
        self.do("dictation edit touch")
        self.app.mark()
        self.do("dictation edit down")
        self.toast("没有可修改的内容。")
        self.do("dictation edit up")

    def test_7_held(self):
        self.do("dictation testpad set 明天下午三点开会。")
        Service.answers = [self.FIX]
        self.speak("edit", "dictation edit down", "dictation edit up")
        self.toast("三点 → 四点")
        self.assertEqual(self.pad(), "明天下午四点开会。")

    def test_8_the_service_refuses(self):
        self.do("dictation testpad set 明天下午三点开会。")
        for status, said in ((401, "云端服务的 Key 无效。"), (402, "云端服务额度已用完或请求过多。")):
            with self.subTest(status):
                Service.status = status
                self.edit(self.FIX, wait="dictation_edit_failed")
                self.toast(said)
                self.assertEqual(self.pad(), "明天下午三点开会。")

    def test_0_the_button_beside_a_dictation(self):
        self.do("dictation testpad set \\n")
        self.speak("said", "dictation toggle", "dictation toggle")
        self.app.wait("live_foot", timeout=60, label=None, buttons=["修改"])
        said = self.pad()
        three = next(x for x in ("三点", "3 点", "3点", "三 点") if x in said)
        Service.answers = [{"replacements": [{"old": three, "new": "四点"}]}]
        self.do(f"dictation wav {self.wav['edit']}")
        self.app.mark()
        self.do("dictation edit press 修改")
        self.app.wait("live_foot", timeout=20, label="修改", buttons=["取消", "完成"])
        time.sleep(3.2)
        self.do("dictation edit press 完成", settle=0)
        self.toast(f"{three} → 四点")
        self.assertEqual(self.pad(), said.replace(three, "四点"))
        # Cancel: nothing is asked
        n = len(Service.asked)
        self.do("dictation edit down", settle=2)
        self.do("dictation edit press 取消", settle=2)
        self.assertEqual(len(Service.asked), n)

    def test_9_from_the_phone(self):
        self.do("dictation testpad set 明天下午三点开会。")
        Service.answers = [{"rewrite": "各位好，明天下午四点开会，请准时参加。"}]
        self.speak("edit", "dictation edit phone-down", "dictation edit phone-up")
        self.toast("改写 · 未应用")
        self.do("dictation edit discard")
        self.assertEqual(self.pad(), "明天下午三点开会。")

    def test_z_no_service(self):
        c = json.loads(self.config.read_text())
        c["record"]["cloud"] = {"v": 2, "services": [], "jobs": {}}
        self.app.stop()
        self.config.write_text(json.dumps(c))
        self.app.start()
        time.sleep(3)
        self.do("dictation testpad")
        self.do("dictation testpad set 明天下午三点开会。")
        self.app.mark()
        self.do("dictation edit down", settle=2)
        self.toast("语音修改需要连接云端服务。")
        self.assertFalse([e for e in self.app.events(self.app.pos) if e.get("event") == "dictation_start"])


if __name__ == "__main__":
    unittest.main()
