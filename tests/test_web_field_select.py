"""Selecting words in a web page's text box (Claude, Lark, Notion, VS Code are Chromium), as a voice edit and reformat-last do before they write over
them: an isolated Blurt, a Chromium of Playwright's behind everything, and the page itself says what is really selected. No key is sent, nothing
is pasted, the focus stays where it is.

  BLURT_GUI_TESTS=1 uv run pytest tests/test_web_field_select.py -q -s       BLURT_GUI_APP=/path/Blurt.app: an app built already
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

CHROMIUM = sorted(Path.home().glob("Library/Caches/ms-playwright/chromium-*/*/*.app"))
PAGE = """<!doctype html><meta charset=utf-8><title>Blurt test</title>
<textarea aria-label=plain rows=4 cols=60>第一行很大。

第三行😀三点开会，周五三点再说。</textarea>
<div contenteditable role=textbox aria-multiline=true aria-label=rich><p>第一段很大。</p><p><br></p><p>第三段😀<b>加粗</b>三点开会。</p>
<ul><li><p>列表一</p></li><li><p>列表二三点</p></li></ul><p>软换行<br>后面 <span contenteditable=false>@小明</span> 末尾三点</p></div>
<script>
const a = document.querySelector('textarea'), b = document.querySelector('div');
(location.search === '?rich' ? b : a).focus();       // somebody edits where the focus is already
function now() {
  if (location.search !== '?rich') return [a.value.slice(a.selectionStart, a.selectionEnd), a.value.slice(0, a.selectionStart)];
  const s = getSelection(); if (!s.rangeCount) return ['', ''];
  const r = document.createRange(); r.setStart(b, 0); r.setEnd(s.getRangeAt(0).startContainer, s.getRangeAt(0).startOffset);
  const p = (n) => (n.nodeType === 1 ? n : n.parentElement).closest('p'), g = s.getRangeAt(0);
  return [s.toString(), r.toString(), p(g.startContainer) === p(g.endContainer)];
}
// ⇧→ as the keyboard gives it: a test build presses nothing
async function presses() { for (;;) { try { if ((await fetch('/press')).status === 200) getSelection().modify('extend', 'forward', 'character'); } catch (e) { await new Promise(r => setTimeout(r, 200)); } } }
presses();
fetch('/go').then(() => { location.search = location.search === '?rich' ? '?plain' : '?rich'; });
(async () => { for (;;) { try { await fetch('/ask'); await fetch('/is', {method: 'POST', body: JSON.stringify(now())}); } catch (e) { await new Promise(r => setTimeout(r, 200)); } } })();
</script>"""


class Page(http.server.BaseHTTPRequestHandler):
    wanted, told, pressed, go = threading.Event(), threading.Event(), threading.Event(), threading.Event()
    said: list = []

    page = 0                    # which load of the page is the current one

    def do_GET(self):
        flag = {"/ask": Page.wanted, "/press": Page.pressed, "/go": Page.go}.get(self.path)
        if flag is None:
            if self.path.split("?")[0] == "/":
                Page.page += 1
            return self.reply(PAGE.encode(), "text/html; charset=utf-8")
        mine = Page.page
        while not flag.wait(0.2):
            if mine != Page.page:
                return self.reply(b"", "text/plain")        # that page is gone: the next signal isn't for it
        if mine == Page.page:
            flag.clear()
        self.reply(b"", "text/plain")

    def do_POST(self):
        Page.said = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.reply(b"", "text/plain")
        Page.told.set()

    def reply(self, body: bytes, kind: str):
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


@unittest.skipUnless(sys.platform == "darwin" and os.environ.get("BLURT_GUI_TESTS") == "1" and CHROMIUM, "GUI test with Playwright's Chromium")
class WebFieldSelect(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(os.environ.get("BLURT_GUI_OUT") or tempfile.mkdtemp())
        app = Path(os.environ["BLURT_GUI_APP"]) if os.environ.get("BLURT_GUI_APP") else gui.build_app(cls.tmp)
        home, ws = cls.tmp / "home", cls.tmp / "ws"
        home.mkdir(exist_ok=True)
        ws.mkdir(exist_ok=True)
        (home / "config.json").write_text(json.dumps({"record": {"install_app": False}, "app": {"onboarded": True}}))
        cls.app = gui.App(gui.isolated_copy(app, cls.tmp), home, ws, "en", cls.tmp / "app.log")
        cls.app.child = True
        cls.app.start()
        cls.srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Page)
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()
        prof = cls.tmp / "chromium"
        subprocess.run(["open", "-g", "-n", "-a", str(CHROMIUM[-1]), "--args", f"--user-data-dir={prof}", "--no-first-run", "--no-default-browser-check",
                        "--force-renderer-accessibility", "--disable-backgrounding-occluded-windows", "--disable-renderer-backgrounding",
                        "--window-size=640,420", f"http://127.0.0.1:{cls.srv.server_port}/"], check=True)
        time.sleep(4)
        ps = subprocess.run(["ps", "-axo", "pid=,command="], capture_output=True, text=True).stdout.splitlines()
        cls.pid = next(int(x.split()[0]) for x in ps if f"--user-data-dir={prof}" in x and "--type=" not in x and "open -g" not in x)

    @classmethod
    def tearDownClass(cls):
        cls.app.stop()
        os.kill(cls.pid, 15)
        cls.srv.shutdown()

    def select(self, box: str, n: int, word: str) -> tuple[dict, list]:
        self.app.mark()
        self.app.do(f"dictation select-in {self.pid} {box} {n} {word}", "shell", 0)
        t0, e, n_pressed = time.time(), None, 0
        while e is None and time.time() - t0 < 10:
            seen = self.app.events(self.app.pos)
            presses = [x for x in seen if x["event"] == "dictation_test_press"]
            if len(presses) > n_pressed:
                self.assertTrue(presses[-1]["shift"])
                n_pressed = len(presses)
                Page.pressed.set()
            e = next((x for x in seen if x["event"] == "dictation_test_select"), None)
            time.sleep(0.003)
        time.sleep(0.05)
        Page.told.clear()
        Page.wanted.set()
        self.assertTrue(Page.told.wait(5), "the page didn't answer")
        return e, Page.said

    def test_every_word_is_selected_at_the_first_try(self):
        before = {"plain": {("三点", 1): "第三行😀", ("三点", 2): "周五", ("很大", 1): "第一行"},
                  "rich": {("三点", 1): "加粗", ("三点", 2): "列表二", ("三点", 3): "末尾", ("很大", 1): "第一段", ("小明", 1): "@",
                           ("软换行", 1): "列表二三点", ("开会。", 1): "三点", ("列表一", 1): ""}}
        took = []
        for i in range(8):
            for box, words in before.items():
                if i + (box == "rich"):
                    Page.go.set()               # the page with the focus in the other box
                    time.sleep(2)
                for (word, n), ahead in words.items():
                    e, (is_, left, *same) = self.select(box, n, word)
                    self.assertNotIn(False, same, ("reaches into the next paragraph", box, n, word, e))
                    self.assertEqual((e["result"], is_), ("yes", word), (box, n, word, e))
                    self.assertTrue(left.rstrip().endswith(ahead), (box, n, word, left))
                    took.append(e["ms"])
        print(f"\n{len(took)} selections, ms: median {sorted(took)[len(took) // 2]}, longest {max(took)}")


if __name__ == "__main__":
    unittest.main()
