"""The Mac app's sounds never hold its main thread (opt-in GUI test: BLURT_GUI_TESTS=1 on macOS). NSSound.play waited on
coreaudiod on the main thread until the output device answered: in the test VM, with its audio passed through, the whole
app stopped as a voice note's start peep played (docs/design/desktop-app.md §2.1, CueSounds.swift). Here the output is
made to take 3 s to answer each sound: the app still answers at once, and the peep, late, is dropped — nothing is heard.

  BLURT_GUI_TESTS=1 uv run pytest tests/test_sound_off_main.py -q -s       BLURT_GUI_APP=/path/Blurt.app: an app built already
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


@unittest.skipUnless(sys.platform == "darwin" and os.environ.get("BLURT_GUI_TESTS") == "1", "GUI test")
class SoundOffMain(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(os.environ.get("BLURT_GUI_OUT") or tempfile.mkdtemp())
        app = Path(os.environ["BLURT_GUI_APP"]) if os.environ.get("BLURT_GUI_APP") else gui.build_app(cls.tmp)
        home, ws = cls.tmp / "home", cls.tmp / "ws"
        for d in (home, ws):
            d.mkdir(parents=True, exist_ok=True)
        (home / "config.json").write_text(json.dumps({"record": {"install_app": False}, "skill_dir": str(gui.ROOT / "skills" / "blurt"),
                                                      "app": {"onboarded": True}}))
        cls.app = gui.App(gui.isolated_copy(app, cls.tmp), home, ws, "en", cls.tmp / "app.log")
        cls.app.start()
        time.sleep(1)

    @classmethod
    def tearDownClass(cls):
        cls.app.stop()

    def answer(self, cmd: str, timeout: float) -> tuple[dict, float]:
        self.app.mark()
        t = time.time()
        self.app.post(cmd)
        e = self.app.wait("wp6", timeout=timeout, cmd=cmd.split()[0])
        return e, time.time() - t

    def test_a_stalled_output_never_holds_the_app(self):
        e, _ = self.answer("soundstall 3", timeout=5)
        self.assertTrue(e.get("played"), e)
        since = self.app.pos
        # sent while the sound queue is still waiting on the "device": answered at once (the post itself takes ~0.2 s)
        _, took = self.answer("route blurt://open", timeout=2.5)
        self.assertLess(took, 1.5, f"the app took {took:.1f}s to answer while a sound was starting")
        late = self.app.wait("sound_late", timeout=6, since=since)
        self.assertEqual(late.get("sound"), "start")
        self.assertGreaterEqual(late.get("waited_ms", 0), 2900)


if __name__ == "__main__":
    unittest.main()
