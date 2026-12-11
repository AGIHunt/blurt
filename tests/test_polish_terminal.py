"""What a dictation into a terminal may become (polish.py terminal_verdict / terminal_check, docs/design/dictation.md §Terminal)."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "skills" / "blurt" / "scripts"))
import polish  # noqa: E402


class Verdict(unittest.TestCase):
    def test_commands_made_of_what_was_said(self):
        for said, out in (("find 点竖线Grip。MD Dollar。", "find . | grep .md$"), ("get status", "git status"),
                          ("Docker PS 杠 A 竖线 grip redis。", "docker ps -a | grep redis"), ("LS 杠 LA。", "ls -la"),
                          ("cd 波浪线斜杠 workspace 斜杠 bug 杠 agent。", "cd ~/workspace/bug-agent"),
                          ("Kill 杠 九 一二三四五。", "kill -9 12345"), ("kill dash nine 123", "kill -9 123"),
                          ("NPM run build 然后 and and NPM test。", "npm run build && npm test"), ("斜杠 compact。", "/compact"),
                          ("Git commit 杠 M 引号 修复登录 引号。", 'git commit -m "修复登录"'),
                          ("Brew install F F mpeg。", "brew install ffmpeg")):
            self.assertIsNone(polish.terminal_verdict(said, out), (said, out))

    def test_nothing_is_made_up(self):
        for said, out in (("查看当前目录下所有的 MD 文件。", "ls *.md"), ("find 点竖线 Grip MD", "find . -exec grep md {} +"),
                          ("Docker PS 竖线 redis。", "docker ps --filter name=redis"), ("RM node modules。", "rm -rf node_modules"),
                          ("get status", "git status --short"), ("Tail logs", "tail -n 100 logs")):
            self.assertEqual(polish.terminal_verdict(said, out), "added", (said, out))
        self.assertEqual(polish.terminal_verdict("LS", "ls\npwd"), "lines")
        self.assertEqual(polish.terminal_verdict("LS", " "), "empty")

    def test_a_name_on_the_screen_may_stand_for_a_misheard_one(self):
        self.assertEqual(polish.terminal_verdict("cd Coperni", "cd copilot"), "added")
        self.assertIsNone(polish.terminal_verdict("cd Coperni", "cd copilot", {"copilot"}))

    def test_a_sentence_goes_by_lights_checks(self):
        self.assertEqual(polish.terminal_verdict("帮我看一下这个报错", "帮我看一下这个报错。"), "prose")
        self.assertIsNone(polish.terminal_check("嗯帮我看一下这个报错是什么原因", "帮我看一下这个报错是什么原因？", [], None))
        self.assertIsNotNone(polish.terminal_check("帮我看一下这个报错是什么原因", "这个报错是因为端口被占用了，换一个端口试试。", [], None))

    def test_the_window_is_in_the_message(self):
        ctx = {"title": "app — -zsh", "before": "ls\nfoo\n(base) ➜  app ", "app": "终端"}
        m = polish.messages("get status", [], ctx, "terminal")
        self.assertIn("Window: app — -zsh\nLine: (base) ➜  app\nDictation: get status", m[-1]["content"])


if __name__ == "__main__":
    unittest.main()
