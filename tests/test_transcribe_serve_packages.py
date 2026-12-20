"""A model switch never restarts the speech server in the middle of a request.

2026-10-31, the founder switched dictation to Whisper large-v3-turbo and dictation hung: the warm server had been
started for Qwen3-ASR (`uv run --with mlx-qwen3-asr`), and the first request for Whisper made it exec itself under
`uv run --with … mlx-whisper` right inside that request — no answer, and until the new process was up its run file
named a live pid with a closed port, so every piece of the take went to a cold CLI run (a ~30 s Whisper load each).
Now a server starts with the package of every installed model (serve_packages), and one it still lacks is a clean
restart between requests (NeedsRestart → "restarting"). Whisper also loads from its folder, not its repo id (no
huggingface.co round trip per load). No model, no network.

  uv run pytest tests/test_transcribe_serve_packages.py -q
"""
from __future__ import annotations

import argparse
import sys
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "skills" / "blurt" / "scripts"))
import transcribe as T  # noqa: E402


def model(mid, backend, platforms=("darwin-arm64",), local=True):
    return {"id": mid, "backend": backend, "platforms": list(platforms), "local": local}


class ServePackages(unittest.TestCase):
    def test_every_installed_local_model_on_this_platform(self):
        ms = [model("qwen3-asr-1.7b-mlx", "qwen3-asr-mlx"), model("whisper-large-v3-turbo-mlx", "mlx-whisper"),
              model("whisper-large-v3-turbo-q4-mlx", "mlx-whisper"), model("sensevoice-small", "sensevoice", ["*"]),
              model("whisper-large-v3-turbo-ct2", "faster-whisper", ["linux-x86_64"])]
        installed = {"qwen3-asr-1.7b-mlx", "whisper-large-v3-turbo-mlx", "sensevoice-small", "whisper-large-v3-turbo-ct2"}
        with mock.patch.object(T, "entries", return_value=ms), \
                mock.patch.object(T, "platform_key", return_value="darwin-arm64"), \
                mock.patch.object(T, "installed", side_effect=lambda m: m["id"] in installed):
            self.assertEqual(T.serve_packages(), ["mlx-qwen3-asr", "mlx-whisper"])

    def test_nothing_installed_nothing_added(self):
        with mock.patch.object(T, "entries", return_value=[model("whisper-large-v3-turbo-mlx", "mlx-whisper")]), \
                mock.patch.object(T, "platform_key", return_value="darwin-arm64"), \
                mock.patch.object(T, "installed", return_value=False):
            self.assertEqual(T.serve_packages(), [])


class EnsurePackage(unittest.TestCase):
    def setUp(self):
        self.addCleanup(setattr, T, "SERVING", False)
        p = mock.patch.dict(T.os.environ, {"BLURT_ASR_REEXEC": "mlx-qwen3-asr"})
        p.start()
        self.addCleanup(p.stop)

    def test_inside_a_server_it_is_a_restart_not_an_exec(self):
        T.SERVING = True
        with mock.patch.object(T, "_has_package", return_value=False), mock.patch.object(T, "_reexec_with") as rx:
            with self.assertRaises(T.NeedsRestart) as c:
                T.ensure_package("mlx-whisper")
        self.assertEqual(c.exception.pkg, "mlx-whisper")
        rx.assert_not_called()

    def test_a_cli_run_still_reruns_itself(self):
        with mock.patch.object(T, "_has_package", return_value=False), mock.patch.object(T, "_reexec_with") as rx:
            T.ensure_package("mlx-whisper")
        rx.assert_called_once_with(["mlx-whisper"])

    def test_a_package_already_tried_is_a_deps_failure_not_a_loop(self):
        T.SERVING = True
        with mock.patch.object(T, "_has_package", return_value=False), \
                mock.patch.object(T.os, "execvp") as ex:
            with self.assertRaises(T.Fail) as c:
                T.ensure_package("mlx-qwen3-asr")
        self.assertEqual(c.exception.code, "deps")
        ex.assert_not_called()

    def test_reexec_keeps_the_packages_already_added(self):
        with mock.patch.object(T.os, "execvp") as ex, mock.patch.object(T.shutil, "which", return_value=sys.executable), \
                mock.patch.object(T.sys, "argv", ["transcribe.py", "serve", "--preload"]):
            T._reexec_with(["mlx-whisper"])
        argv = ex.call_args[0][1]
        withs = [argv[i + 1] for i, x in enumerate(argv) if x == "--with"]
        self.assertEqual(withs, [T.PACKAGE_PINS["mlx-qwen3-asr"], T.PACKAGE_PINS["mlx-whisper"]])
        self.assertEqual(argv[-2:], ["serve", "--preload"])
        self.assertEqual(T.os.environ["BLURT_ASR_REEXEC"], "mlx-qwen3-asr,mlx-whisper")


class WhisperLoadsFromItsFolder(unittest.TestCase):
    def test_resolve_backend_gives_whisper_its_snapshot_folder(self):
        m = T.entry("whisper-large-v3-turbo-mlx")
        a = argparse.Namespace(backend=None, model=None, model_id="whisper-large-v3-turbo-mlx", language=None, prompt=None)
        snap = Path("/tmp/hf/models--mlx-community--whisper-large-v3-turbo/snapshots/abc")
        with mock.patch.object(T, "select", return_value=m), mock.patch.object(T, "model_path", return_value=snap):
            self.assertEqual(T.resolve_backend(a, "note"), "mlx-whisper")
        self.assertEqual(a.model, str(snap))

    def test_not_downloaded_keeps_the_repo_id(self):
        m = T.entry("whisper-large-v3-turbo-mlx")
        a = argparse.Namespace(backend=None, model=None, model_id=m["id"], language=None, prompt=None)
        with mock.patch.object(T, "select", return_value=m), mock.patch.object(T, "model_path", return_value=None):
            T.resolve_backend(a, "note")
        self.assertEqual(a.model, m["model"])



class FunASRNano(unittest.TestCase):
    """Fun-ASR-Nano (mlx-audio): its package goes into the server with the others, pinned; it loads from its folder;
    it hears a piece or window whole (never VAD-trimmed), a longer one cut in the pauses (pause_spans)."""

    def test_its_package_is_added_and_pinned(self):
        ms = [model("qwen3-asr-0.6b-mlx", "qwen3-asr-mlx"), model("fun-asr-nano-mlx", "fun-asr-mlx")]
        with mock.patch.object(T, "entries", return_value=ms), \
                mock.patch.object(T, "platform_key", return_value="darwin-arm64"), \
                mock.patch.object(T, "installed", return_value=True):
            self.assertEqual(T.serve_packages(), ["mlx-audio", "mlx-qwen3-asr"])
        self.assertEqual(T.PACKAGE_PINS["mlx-audio"], "mlx-audio==0.6.3")
        self.assertEqual(T.entry("fun-asr-nano-mlx")["package"], "mlx-audio")
        self.assertEqual(T.entry("fun-asr-nano-mlx")["languages"], ["zh", "en", "ja"])

    def test_it_loads_from_its_folder(self):
        m = T.entry("fun-asr-nano-mlx")
        a = argparse.Namespace(backend=None, model=None, model_id=m["id"], language=None, prompt=None)
        snap = Path("/tmp/hf/models--mlx-community--Fun-ASR-Nano-2512/snapshots/abc")
        with mock.patch.object(T, "select", return_value=m), mock.patch.object(T, "model_path", return_value=snap):
            self.assertEqual(T.resolve_backend(a, "note"), "fun-asr-mlx")
        self.assertEqual(a.model, str(snap))

    def spans(self, segs, dur, max_len=30):
        with mock.patch.object(T, "vad_segments", return_value=segs):
            return T.pause_spans(T.np.zeros(int(dur * T.SR), T.np.float32), max_len)

    def test_pause_spans_cut_in_the_pauses_and_cover_the_speech(self):
        # a 42.8 s take of seven pieces: two spans, cut in the middle of the pause nearest under 30 s
        segs = [(0.2, 4.8), (5.0, 9.2), (9.4, 14.9), (15.1, 20.8), (21.0, 27.4), (27.6, 34.2), (34.4, 42.7)]
        self.assertEqual(self.spans(segs, 42.8), [(0.0, 27.5), (27.5, 42.8)])
        # one stretch of speech longer than a span: hard cuts
        self.assertEqual(self.spans([(0.2, 50.0)], 50.5), [(0.0, 30.0), (30.0, 50.5)])
        # a span with no speech in it is left out; nothing heard, nothing decoded
        self.assertEqual(self.spans([(1, 5), (40, 45)], 60), [(0.0, 22.5), (22.5, 52.5)])
        self.assertEqual(self.spans([], 10), [])

    def test_a_piece_is_heard_whole(self):
        class Whole:
            whole_spans, max_chunk = True, 30
            seen: list = []

            def transcribe(self, x):
                self.seen.append(len(x))
                return [(0.0, len(x) / T.SR, "好", "zh")]
        b = Whole()
        x = T.np.zeros(int(5.9 * T.SR), T.np.float32)
        # the VAD only says whether there is speech: the piece is never trimmed to it
        with mock.patch.object(T, "vad_segments", return_value=[(2.0, 2.6)]):
            r, speech, blank = T.transcribe_track(x, b, "fun-asr-mlx", 1, quiet=True)
        self.assertEqual(b.seen, [len(x)])          # every sample, the silence at its edges too
        self.assertEqual((r[0][2], speech, blank), ("好", 5.9, 0.0))

    def test_a_piece_without_speech_isnt_decoded(self):
        """Room noise handed whole to an LLM decoder came back as an invented sentence (Windows dogfood 2026-11-02).
        Only the ONNX build is gated (vad_gate); the Mac's MLX model keeps its measured path."""
        class Whole:
            whole_spans, vad_gate, max_chunk = True, True, 30
            seen: list = []

            def transcribe(self, x):
                self.seen.append(len(x))
                return [(0.0, len(x) / T.SR, "我感觉我这个头发有点长。", "zh")]
        b = Whole()
        x = T.np.zeros(int(6 * T.SR), T.np.float32)
        with mock.patch.object(T, "vad_segments", return_value=[]):
            r, speech, _ = T.transcribe_track(x, b, "fun-asr-nano-onnx", 1, quiet=True)
        self.assertEqual((b.seen, r, speech), ([], [], 0))

    def test_the_app_is_named_unless_the_words_are_built_in(self):
        class Words:
            max_terms, got = 24, None

            def set_vocab(self, ts):
                self.got = [t["term"] for t in ts]
                return True

        class Built(Words):
            app_hint = False      # FunAsrOnnx: a new word list is a new recognizer
        w, b = Words(), Built()
        terms = [{"term": "Kubernetes", "sounds_like": [], "source": "manual"}]
        T.bias(w, terms, app="Windows PowerShell")
        T.bias(b, terms, app="Windows PowerShell")
        self.assertEqual(w.got[0], "Windows PowerShell")
        self.assertEqual(b.got, ["Kubernetes"])
        self.assertFalse(T.FunAsrOnnx.app_hint)
        self.assertTrue(T.FunAsrOnnx.sticky_vocab)

    def test_sticky_vocab_avoids_rebuilds_across_takes_and_clears_for_voice_notes(self):
        """#157: FunAsrOnnx rebuilds its ONNX recognizer whenever hotwords change (~3 s on CPU).
        Consecutive dictation pieces (even with changing prior/hint) must not rebuild, and a following
        voice note (vocab=None) still clears hotwords before decoding."""
        import tempfile
        import test_asr_select as A

        class StickyFake(A.FakeBackend):
            max_terms = 24
            app_hint = False
            sticky_vocab = True
            builds = []

            def __init__(self, args):
                super().__init__(args)
                self.hotwords = getattr(args, "hotwords", "") or ""
                StickyFake.builds.append(self.hotwords)

            def set_vocab(self, terms):
                hw = T.dictation_vocab.hotwords(terms[: self.max_terms])
                if hw != self.hotwords:
                    self.hotwords = hw
                    StickyFake.builds.append(hw)
                return bool(hw)

            def transcribe(self, x):
                return [(0.0, len(x) / A.SR, "带上星河计划的材料", "zh")]

        old_backends, old_vad = T.BACKENDS, T.vad_segments
        T.BACKENDS = {**T.BACKENDS, "sensevoice": StickyFake}
        T.vad_segments = lambda x, max_speech=25: [(0.0, len(x) / A.SR)]
        real = A.fake_installed("sensevoice-small")
        try:
            with tempfile.TemporaryDirectory() as d, A.config({"asr": {"auto": False, "backend": "sensevoice"}}):
                wav = A.write_wav(Path(d) / "n.wav", 1.5)
                eng = T.NoteEngine()
                vocab = [{"term": "星河计划"}, {"term": "CodexBar"}]
                # Cold load with vocab builds ONCE directly with hotwords (no empty "" build + rebuild)
                eng.note(wav, vocab=vocab)
                # Second piece with different prior & hint triggers ZERO rebuilds
                eng.note(wav, vocab=vocab, prior="刚才提到了CodexBar", hint="星河计划 - VS Code")
                # Third piece with same vocab: still ZERO rebuilds
                eng.note(wav, vocab=vocab, app="Terminal")
                # Subsequent voice note (vocab=None) lazily clears hotwords so voice notes aren't biased
                eng.note(wav, vocab=None)
                # Another voice note: ZERO rebuilds
                eng.note(wav, vocab=None)
        finally:
            T.BACKENDS, T.vad_segments, T.installed = old_backends, old_vad, real

        self.assertEqual(StickyFake.builds, ["CodexBar; 星河计划", ""])

    def test_built_in_words_change_only_for_a_word_on_the_screen(self):
        """Fun-ASR on the CPU takes 24 words and ~3 s to take others: it keeps its list, and a word that is on the screen
        but not in the list gets a new one. #177 fixed the list for good: with more words than fit, the ones the user was
        about to say were mostly not in it."""
        class Built:
            max_terms, app_hint, sticky_vocab = 24, False, True
            got, builds = None, 0

            def set_vocab(self, ts):
                names = [t["term"] for t in ts]
                if names != self.got:
                    self.got, self.builds = names, self.builds + 1
                return bool(names)
        b = Built()
        terms = [{"term": f"Word{i:02}x", "source": "learned", "hits": 100 - i} for i in range(40)]
        T.bias(b, terms, hint="a chat")
        self.assertEqual((b.builds, len(b.got), "Word39x" in b.got), (1, 24, False))
        # other windows, the text so far, words that are in the list already: the same list
        T.bias(b, terms, hint="another window about Word03x")
        T.bias(b, terms, prior="I said Word38x", hint="another window about Word03x")
        self.assertEqual(b.builds, 1)
        # on the screen and not in the list: chosen anew, once for the take; kept in the next window
        for prior in (None, "first piece", "first piece, second"):
            T.bias(b, terms, prior=prior, hint="notes on Word39x")
        self.assertEqual((b.builds, "Word39x" in b.got), (2, True))
        T.bias(b, terms, hint="a chat")
        self.assertEqual(b.builds, 2)
        # the user's own change counts at once: a word added by hand, a word taken away
        mine = terms + [{"term": "Zebra", "source": "manual"}]
        T.bias(b, mine, hint="a chat")
        self.assertEqual((b.builds, "Zebra" in b.got), (3, True))
        T.bias(b, [t for t in mine if t["term"] != b.got[0]], hint="a chat")
        self.assertEqual(b.builds, 4)
        # more words on the screen than fit: the same window doesn't change the list again and again
        full = " ".join(t["term"] for t in terms)
        T.bias(b, terms, hint=full)
        n = b.builds
        T.bias(b, terms, hint=full)
        self.assertEqual(b.builds, n)
        # a voice note gets none, and the dictation after it the list it had
        T.bias(b, None)
        self.assertEqual(b.got, [])

    def test_a_repetition_loop_is_kept_once(self):
        loop = "where it appeared that he should have been able to discover a practical case, "
        text = "I went home. " + loop * 25 + "where it appea"
        self.assertEqual(T.collapse_repeats(text), "I went home. " + loop.strip())
        self.assertEqual(T.collapse_repeats("我们说过了" * 5), "我们说过了")
        # not a loop: left as said
        for said in ("very very very good", "今天下午三点的评审改到明天上午十点，记得通知大家。"):
            self.assertEqual(T.collapse_repeats(said), said)


if __name__ == "__main__":
    unittest.main()
