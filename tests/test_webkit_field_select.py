"""Selecting words in a rich text box of Safari's engine (the WeChat Official Accounts editor, Mail), as a voice edit does before it writes over them:
pictures, empty paragraphs and the page above the box put every position off. An isolated Blurt, a web view in a window behind everything, and the
page itself says what is really selected. No key is sent, nothing is pasted, the focus stays where it is.

  BLURT_GUI_TESTS=1 uv run pytest tests/test_webkit_field_select.py -q -s       BLURT_GUI_APP=/path/Blurt.app: an app built already
"""
from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_gui_layout as gui  # noqa: E402

HOST = r"""
import AppKit
import WebKit
setvbuf(stdout, nil, _IOLBF, 0)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let w = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 700, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
let v = WKWebView(frame: w.contentView!.bounds)
w.title = "Blurt test"
w.contentView!.addSubview(v)
class Ready: NSObject, WKNavigationDelegate { func webView(_ x: WKWebView, didFinish n: WKNavigation!) { print("ready") } }
let d = Ready()
v.navigationDelegate = d
v.loadHTMLString(try! String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8), baseURL: nil)
w.makeFirstResponder(v)
w.orderBack(nil)
Thread { while let l = readLine() { DispatchQueue.main.async { v.evaluateJavaScript(l) { r, e in print(r as? String ?? "error \(String(describing: e))") } } }; exit(0) }.start()
app.run()
"""
IMG = "<img style='width:90px;height:30px;display:block' src=\"data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg'/>\">"
# the paragraphs as ProseMirror writes them in that editor
PAGE = f"""<!doctype html><meta charset=utf-8><h1>图文消息编辑</h1><p>工具栏 文字 图片</p><textarea aria-label=plain rows=3>标题三点第一行

第二行😀三点</textarea>
<div contenteditable class=ProseMirror aria-label=rich style="white-space:pre-wrap"><section><span leaf="">有群友发来评测，三点开会：</span></section>
<section><span leaf="">{IMG}</span></section><section><span leaf=""><br class="ProseMirror-trailingBreak"></span></section>
<section><span leaf="">可以看我</span><strong><span leaf="">之前</span></strong><span leaf="">的文章：</span></section>
<section>{IMG}</section><section><span leaf="">他的 M1 Pro😀 三点被配了较重的模型。</span></section><ol><li>有序一</li><li>有序二三点<br>软换行</li></ol>
<table><tr><td>格一</td><td>格二号</td></tr></table><ul><li><p>列表一</p></li><li><p>列表二三点</p></li></ul>
<section><span leaf=""><br class="ProseMirror-trailingBreak"></span></section><section><span leaf="">还有预告：</span></section>
<section><span leaf="">将支持对于已经输入的文字进行修改。</span></section></div><p>页脚</p>
<script>
const a = document.querySelector('textarea'), b = document.querySelector('div');
b.innerHTML = b.innerHTML.replace(/>\\n</g, '><');
function to(box) {{ if (box === 'plain') {{ a.focus(); a.selectionStart = a.selectionEnd = a.value.length; }} else {{ b.focus(); const s = getSelection(); s.selectAllChildren(b.lastChild); s.collapseToEnd(); }} return 'ok'; }}
function now(box) {{
  if (box === 'plain') return JSON.stringify([a.value.slice(a.selectionStart, a.selectionEnd), a.value.slice(0, a.selectionStart)]);
  const g = getSelection().getRangeAt(0), r = document.createRange(); r.setStart(b, 0); r.setEnd(g.startContainer, g.startOffset);
  return JSON.stringify([getSelection().toString(), r.toString()]);
}}
function write(t) {{ const n = b.childNodes.length; document.execCommand('insertText', false, t); return JSON.stringify([b.childNodes.length - n, b.textContent]); }}
</script>"""
WORDS = {
    "plain": {("三点", 1): "标题", ("三点", 2): "第二行😀", ("标题", 1): ""},
    "rich": {("有群友", 1): "", ("三点", 1): "评测，", ("开会：", 1): "三点", ("可以看我之前的", 1): "开会：", ("文章：", 1): "之前的", ("三点", 2): "Pro😀 ",
             ("模型。", 1): "较重的", ("有序一", 1): "模型。", ("三点", 3): "有序二", ("软换行", 1): "三点", ("格一", 1): "软换行", ("二号", 1): "格", ("列表一", 1): "格二号", ("三点", 4): "列表二", ("还有预告：", 1): "列表二三点", ("已经输入", 1): "将支持对于", ("修改。", 1): "进行"},
}


@unittest.skipUnless(sys.platform == "darwin" and os.environ.get("BLURT_GUI_TESTS") == "1", "GUI test")
class WebKitFieldSelect(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(os.environ.get("BLURT_GUI_OUT") or tempfile.mkdtemp())
        app = Path(os.environ["BLURT_GUI_APP"]) if os.environ.get("BLURT_GUI_APP") else gui.build_app(cls.tmp)
        home, ws = cls.tmp / "home", cls.tmp / "ws"
        home.mkdir(exist_ok=True)
        ws.mkdir(exist_ok=True)
        (home / "config.json").write_text(json.dumps({"record": {"install_app": False}, "app": {"onboarded": True}}))
        (cls.tmp / "host.swift").write_text(HOST)
        (cls.tmp / "page.html").write_text(PAGE)
        subprocess.run(["swiftc", str(cls.tmp / "host.swift"), "-o", str(cls.tmp / "host")], check=True, capture_output=True)
        cls.app = gui.App(gui.isolated_copy(app, cls.tmp), home, ws, "en", cls.tmp / "app.log")
        cls.app.child = True
        cls.app.start()
        cls.host = subprocess.Popen([str(cls.tmp / "host"), str(cls.tmp / "page.html")], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        assert cls.host.stdout.readline().strip() == "ready"
        for _ in range(20):             # the first look at a page wakes its Accessibility tree
            time.sleep(0.5)
            if cls.select(cls, "plain", 1, "三点")["result"] != "no_field":
                break

    @classmethod
    def tearDownClass(cls):
        cls.app.stop()
        cls.host.kill()

    def js(self, code: str) -> str:
        self.host.stdin.write(code + "\n")
        self.host.stdin.flush()
        return self.host.stdout.readline().strip()

    def select(self, box: str, n: int, word: str) -> dict:
        self.app.mark()
        self.app.do(f"dictation select-in {self.host.pid} {box} {n} {word}", "shell", 0)
        t0, e = time.time(), None
        while e is None and time.time() - t0 < 10:
            e = next((x for x in self.app.events(self.app.pos) if x["event"] == "dictation_test_select"), None)
            time.sleep(0.01)
        return e or {"result": "no answer"}

    def test_every_word_is_selected_at_the_first_try(self):
        took = []
        for _ in range(4):
            for box, words in WORDS.items():
                self.js(f"to('{box}')")
                for i, ((word, n), ahead) in enumerate(words.items()):
                    e = self.select(box, n, word)
                    is_, left = json.loads(self.js(f"now('{box}')"))
                    self.assertEqual((e["result"], is_.strip("\n")), ("yes", word), (box, n, e))
                    self.assertTrue(left.rstrip().endswith(ahead.rstrip()), (box, n, word, left))
                    if i == 0:
                        self.assertEqual(e["cursor"], e["chars"], "the cursor was at the end")
                    took.append(e["ms"])
        print(f"\n{len(took)} selections, ms: median {sorted(took)[len(took) // 2]}, longest {max(took)}")

    def test_the_start_of_a_tables_second_cell_is_refused(self):
        """Safari takes the cell before it along, however it is asked: no edit is better than one that writes over both."""
        self.js("to('rich')")
        self.assertNotEqual(self.select("rich", 1, "格二")["result"], "yes")

    def test_writing_over_the_words_keeps_the_paragraphs(self):
        self.js("to('rich')")
        for word, n, new in (("输入", 1, "写好"), ("模型。", 1, "方案。"), ("可以看我", 1, "请看")):
            self.assertEqual(self.select("rich", n, word)["result"], "yes")
            more, text = json.loads(self.js(f"write('{new}')"))
            self.assertEqual(more, 0, "no paragraph was joined or added")
            self.assertIn(new, text)
            self.assertNotIn(word, text)
        self.assertIn("对于已经写好的文字", text)


if __name__ == "__main__":
    unittest.main()
