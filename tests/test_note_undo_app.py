"""⌘Z in a snap's note, in the Mac app (opt-in GUI test: BLURT_GUI_TESTS=1 on macOS). An undo that empties the field once never
ended: the app stood still at 100 % CPU (docs/design/snap-and-live.md). The bubble never takes the keyboard here.

  BLURT_GUI_TESTS=1 uv run pytest tests/test_note_undo_app.py -q -s       BLURT_GUI_APP=/path/Blurt.app: an app built already
"""
from __future__ import annotations

import json
import os
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_gui_layout as gui  # noqa: E402

TEXT = "这次应该写得很长很长才能换行，所以再多写一些字，看它换不换行，换了再说，好不好呢你说"


def still(path: Path) -> Path:
    """A plain picture for the snap: nothing of the screen is read."""
    import struct
    import zlib
    w, h = 400, 300
    rows = b"".join(b"\0" + b"\xd8\xe4\xdd" * w for _ in range(h))
    chunk = lambda k, d: struct.pack(">I", len(d)) + k + d + struct.pack(">I", zlib.crc32(k + d))
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                     + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))
    return path


@unittest.skipUnless(sys.platform == "darwin" and os.environ.get("BLURT_GUI_TESTS") == "1", "GUI test")
class NoteUndo(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(os.environ.get("BLURT_GUI_OUT") or tempfile.mkdtemp())
        app = Path(os.environ["BLURT_GUI_APP"]) if os.environ.get("BLURT_GUI_APP") else gui.build_app(cls.tmp)
        home, ws = cls.tmp / "home", cls.tmp / "ws"
        for d in (home, ws):
            d.mkdir(parents=True, exist_ok=True)
        (home / "config.json").write_text(json.dumps({"record": {"install_app": False}, "skill_dir": str(gui.ROOT / "skills" / "blurt"),
                                                      "app": {"onboarded": True}}))
        cls.app = gui.App(gui.isolated_copy(app, cls.tmp), home, ws, "zh-Hans", cls.tmp / "app.log")
        cls.app.extra_env = {"BLURT_TEST_PASTEBOARD": f"dev.blurt.test.undo.{os.getpid()}", "BLURT_TEST_NOTE_NO_KEY": "1",
                             "BLURT_TEST_NOTE_KEEP_KEY": "1"}
        cls.app.start()
        time.sleep(2)
        cls.png = still(cls.tmp / "still.png")

    @classmethod
    def tearDownClass(cls):
        cls.app.stop()

    def tearDown(self):
        self.do("cancel")
        self.do("deleteall", settle=1)      # "edit last": the test's own card

    def do(self, cmd, settle=0.6):
        self.app.do(cmd, "shell", settle)

    def ask(self, cmd, event) -> dict:
        self.app.mark()
        self.do(cmd, settle=0)
        return self.app.wait(event, timeout=8)

    def undo_and_redo(self, first: str):
        self.do(f"notetype {TEXT}")
        self.assertEqual(self.ask("notestate", "note_state")["field"], first + TEXT)
        gone = self.ask("noteundo", "note_undone")              # (never came: the app was stuck in it)
        self.assertTrue(gone["could"])
        self.assertEqual(gone["text"], first)
        # the bubble followed: what it thinks is typed is what the field has
        now = self.ask("notestate", "note_state")
        self.assertEqual((now["field"], now["typed"]), (first, bool(first)))
        back = self.ask("noteundo redo", "note_redone")
        self.assertEqual((back["could"], back["text"]), (True, first + TEXT))
        self.assertTrue(self.ask("notestate", "note_state")["typed"])
        self.assertEqual(self.ask("noteundo", "note_undone")["text"], first)

    def test_edit_note_undone_to_nothing(self):
        self.do(f"snapregion 100,100,400,300 {self.png} quiet", settle=1.5)
        self.do("edit last", settle=1)
        self.undo_and_redo("")

    def test_a_fresh_snaps_note_undone_to_nothing(self):
        self.do(f"snapregion 100,100,400,300 {self.png}", settle=1.5)
        self.undo_and_redo("")

    def test_the_words_heard_all_deleted_stay_away(self):
        self.do(f"snapregion 100,100,400,300 {self.png}", settle=1.5)
        self.do("notewords 这个保存按钮颜色太浅了")
        # the first key takes the words into the field and lands after them (NoteKeys goesOnFromWords)
        self.do("notekey tab")
        now = self.ask("notestate", "note_state")
        self.assertEqual((now["field"], now["taken"]), ("这个保存按钮颜色太浅了", True))
        self.do("noteclear")
        now = self.ask("notestate", "note_state")
        self.assertEqual((now["field"], now["heard"], now["words_in_field"], now["typed"]), ("", "", None, False))
        # words that come in late don't put them back
        self.do("notewords 这个保存按钮颜色太浅了，换成主色")
        self.assertEqual(self.ask("notestate", "note_state")["field"], "")
        # and a note typed since is the note alone
        self.do("notetype 改成主色")
        now = self.ask("notestate", "note_state")
        self.assertEqual((now["field"], now["typed"]), ("改成主色", True))

    def test_edit_note_undone_to_what_it_said(self):
        self.do(f"snapregion 100,100,400,300 {self.png}", settle=1.5)
        self.do("notetype hello")
        self.do("commit", settle=1.5)
        self.do("edit last", settle=1)
        self.undo_and_redo("hello")


if __name__ == "__main__":
    unittest.main()
