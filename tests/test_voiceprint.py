"""Only my voice (issue #26, docs/design/voiceprint.md): the voiceprint gate in transcribe.py. The user's voice
($BLURT_HOME/voiceprint.json) is compared with each VAD cut of a dictation piece; another speaker's cuts are silenced
out of what recognition hears, a piece that is all someone else is dropped before the model is even loaded, and the
verdict (with the dropped spans) goes back to the app. Only dictation is gated. No profile / no model: fail-open. No
speaker-embedding model needed here: Voiceprint's embed/target are faked, the gate's arithmetic is real.

  uv run --with numpy --with pytest pytest tests/test_voiceprint.py -q
"""
from __future__ import annotations

import json
import os
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from unittest import mock

import numpy as np

import test_asr_select as A

T = A.T
SR = A.SR

ME = np.eye(1, 192, 0, dtype=np.float32)[0]        # the user's voice
OTHER = np.eye(1, 192, 1, dtype=np.float32)[0]     # someone else (orthogonal: cosine 0)


class Settings(unittest.TestCase):
    def test_defaults_config_and_the_request_flag(self):
        with A.config({}):
            self.assertEqual(T.voiceprint_settings(None), (False, T.VP_THRESHOLD))
            self.assertEqual(T.voiceprint_settings(True), (True, T.VP_THRESHOLD))
        with A.config({"record": {"dictation": {"only_my_voice": True, "voiceprint_threshold": 0.4}}}):
            self.assertEqual(T.voiceprint_settings(None), (True, 0.4))
            self.assertEqual(T.voiceprint_settings(False), (False, 0.4))     # the request wins over the config
        with A.config({"record": {"dictation": {"voiceprint_threshold": "loud"}}}):
            self.assertEqual(T.voiceprint_settings(None), (False, T.VP_THRESHOLD))      # a bad value falls back

    def test_the_model_has_mirrors(self):
        self.assertEqual(len(T.VP_URLS), 3)
        self.assertTrue(all(u.endswith(T.VP_FILE) for u in T.VP_URLS))
        self.assertTrue(any("hf-mirror.com" in u for u in T.VP_URLS))


class ModelFile(unittest.TestCase):
    """Issue #182: a model file cut short or written by two downloads at once was taken as installed, and every
    enrollment after it failed ("Couldn't save your voice (error)") without downloading it again."""

    DATA = bytes(range(256)) * 4096         # 1 MB

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        data, self.cut, self.asked = self.DATA, None, []
        test = self

        class H(BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def do_GET(self):
                start = int((self.headers.get("Range") or "bytes=0-")[6:].split("-")[0])
                test.asked.append(start)
                self.send_response(206 if start else 200)
                self.send_header("Content-Length", str(len(data) - start))
                self.end_headers()
                end = test.cut or len(data)
                for at in range(start, end, 1 << 16):
                    self.wfile.write(data[at:min(end, at + (1 << 16))])
                    time.sleep(0.03)
                self.close_connection = True
                test.cut = None             # the connection drops once

        srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        self.addCleanup(srv.server_close)
        self.addCleanup(srv.shutdown)
        self.url = f"http://127.0.0.1:{srv.server_port}/m.onnx"
        home = Path(self.tmp.name)
        for p in (mock.patch.object(T, "MODELS_DIR", home / "models"), mock.patch.object(T, "VP_URLS", [self.url] * 2),
                  mock.patch.object(T, "VP_FILES", {T.VP_FILE: len(data)}),
                  mock.patch.dict(os.environ, {"BLURT_HOME": str(home), "NO_PROXY": "127.0.0.1"})):
            p.start()
            self.addCleanup(p.stop)
        self.file = home / "models" / T.VP_FILE

    def test_a_dropped_download_goes_on_and_ends_whole(self):
        self.cut = len(self.DATA) // 3
        self.assertEqual(T.download(T.VP_FILE).read_bytes(), self.DATA)
        self.assertEqual(self.asked, [0, len(self.DATA) // 3])      # the second source continues it

    def test_a_dropped_download_of_unknown_size_is_no_file(self):
        with mock.patch.object(T, "VP_FILES", {}):
            self.cut = 1000
            with mock.patch.object(T, "VP_URLS", [self.url]), self.assertRaises(T.Fail) as e:
                T.download(T.VP_FILE)
        self.assertEqual(e.exception.code, "network")
        self.assertFalse(self.file.exists())

    def test_a_damaged_file_is_downloaded_again(self):
        self.file.parent.mkdir(parents=True)
        for bad in (self.DATA[:-5000], self.DATA + bytes(5000)):
            self.file.write_bytes(bad)
            self.assertFalse(T.file_whole(T.VP_FILE))
            self.assertEqual(T.download(T.VP_FILE).read_bytes(), self.DATA)

    def test_the_publishers_other_build_is_whole_too(self):
        """Its file grew by a byte with a new upload: nobody downloads it again for that."""
        self.file.parent.mkdir(parents=True)
        self.file.write_bytes(self.DATA[:-1])
        self.assertTrue(T.file_whole(T.VP_FILE))
        T.download(T.VP_FILE)
        self.assertEqual(self.asked, [])

    def test_two_at_once_download_it_once(self):
        """The sheet's prepare and the enrollment, as two processes."""
        code = ("import sys; sys.path.insert(0, sys.argv[1]); import transcribe as T; T.VP_URLS[:] = [sys.argv[2]]; "
                "T.VP_FILES[T.VP_FILE] = int(sys.argv[3]); T.download(T.VP_FILE)")
        argv = [sys.executable, "-c", code, str(Path(T.__file__).parent), self.url, str(len(self.DATA))]
        a, b = subprocess.Popen(argv), subprocess.Popen(argv)
        self.assertEqual((a.wait(60), b.wait(60)), (0, 0))
        self.assertEqual(self.file.read_bytes(), self.DATA)
        self.assertEqual(self.asked, [0])


class GateMath(unittest.TestCase):
    """The gate itself: speakers (faked: who spoke when, and how like the user) → kept / dropped → ramped silencing."""

    def setUp(self):
        self.real = (T.Voiceprint.target, T.Voiceprint.enrolled, T.Voiceprint.embed, T.Voiceprint.learn,
                     T.Voiceprint.speakers, T.vad_segments)
        T.Voiceprint.target = classmethod(lambda cls: ME)
        T.Voiceprint.enrolled = classmethod(lambda cls: ME)
        T.Voiceprint.embed = classmethod(lambda cls, x: ME)
        self.learned = []
        T.Voiceprint.learn = classmethod(lambda cls, e: self.learned.append(e))
        T.vad_segments = lambda x, **k: [(0.0, len(x) / SR)]
        self.x = np.full(8 * SR, 0.3, dtype=np.float32)

    def tearDown(self):
        (T.Voiceprint.target, T.Voiceprint.enrolled, T.Voiceprint.embed, T.Voiceprint.learn,
         T.Voiceprint.speakers, T.vad_segments) = self.real

    def gate(self, speakers, interim=False):
        """speakers: [(turns, sim)] — each turn (s, e) in seconds."""
        spk = [{"turns": turns, "sim": sim, "seconds": sum(e - s for s, e in turns),
                "audio": np.zeros(int(sum(e - s for s, e in turns) * SR), np.float32)} for turns, sim in speakers]
        T.Voiceprint.speakers = classmethod(lambda cls, x, t: spk)
        return T.Voiceprint.gate(self.x, T.VP_THRESHOLD, interim=interim)

    def test_all_mine_passes_untouched(self):
        r, y = self.gate([([(0.0, 3.0), (4.0, 6.0)], 0.8)])
        self.assertEqual((r["match"], r["dropped"], r["drop"]), (True, 0, []))
        self.assertTrue(np.array_equal(y, self.x))

    def test_all_someone_else_is_dropped(self):
        r, y = self.gate([([(0.0, 3.0)], 0.1)])
        self.assertEqual((r["match"], r["dropped"], r["drop"]), (False, 1, [[0.0, 3.0]]))
        self.assertTrue(np.array_equal(y, self.x))      # the caller returns blank without recognising

    def test_a_reply_right_after_me_is_silenced(self):
        # the founder's friend: "把那个字改成灰色" between two of his sentences, no pause to cut at
        r, y = self.gate([([(0.0, 2.6), (5.1, 7.0)], 0.76), ([(2.6, 5.1)], 0.18)])
        self.assertEqual((r["match"], r["dropped"], r["drop"]), (True, 1, [[2.6, 5.1]]))
        self.assertAlmostEqual(float(np.abs(y[:2 * SR]).max()), 0.3)                 # my sentences kept
        self.assertAlmostEqual(float(np.abs(y[int(5.2 * SR):7 * SR]).max()), 0.3)
        self.assertLess(float(np.abs(y[3 * SR:5 * SR]).max()), 1e-6)                 # theirs gone

    def test_a_voice_close_to_mine_is_dropped_by_the_margin(self):
        r, _ = self.gate([([(0.0, 3.0)], 0.8), ([(3.5, 6.0)], 0.35)])
        self.assertEqual(r["drop"], [[3.5, 6.0]])
        r, _ = self.gate([([(0.0, 3.0)], 0.8), ([(3.5, 6.0)], 0.5)])      # surely mine: not dropped
        self.assertEqual(r["drop"], [])

    def test_a_short_stretch_goes_with_me_but_not_alone(self):
        r, _ = self.gate([([(0.0, 3.0)], 0.8), ([(3.5, 4.3)], 0.33)])      # my 0.8 s "丫头": kept
        self.assertEqual(r["drop"], [])
        r, _ = self.gate([([(0.0, 3.0)], 0.1), ([(3.5, 4.3)], 0.33)])      # beside someone else: no piece of mine
        self.assertFalse(r["match"])
        r, _ = self.gate([([(0.0, 3.0)], 0.1), ([(3.5, 3.8)], None)])      # too short to score: goes with the rest
        self.assertFalse(r["match"])

    def test_where_two_talk_at_once_my_turn_wins(self):
        r, y = self.gate([([(0.0, 3.0)], 0.8), ([(2.0, 5.0)], 0.1)])
        self.assertAlmostEqual(float(np.abs(y[int(2.5 * SR)]).max()), 0.3)
        self.assertLess(float(np.abs(y[4 * SR])), 1e-6)

    def test_no_speech_passes_as_ever(self):
        T.vad_segments = lambda x, **k: []
        r, y = self.gate([])
        self.assertEqual((r["match"], r["similarity"], r["dropped"]), (True, None, 0))
        self.assertTrue(np.array_equal(y, self.x))

    def test_no_enrolled_voice_fails_open(self):
        T.Voiceprint.target = classmethod(lambda cls: None)
        with self.assertRaises(T.Fail) as cm:
            T.Voiceprint.gate(self.x, 0.3)
        self.assertEqual(cm.exception.code, "not_enrolled")

    def test_an_interim_request_judges_only_speakers_long_enough(self):
        r, _ = self.gate([([(0.0, 0.8)], 0.1)], interim=True)        # too little to tell while it is said
        self.assertEqual((r["match"], r["dropped"]), (True, 0))
        r, _ = self.gate([([(0.0, 2.0)], 0.1)], interim=True)
        self.assertEqual((r["match"], r["dropped"]), (False, 1))
        self.assertEqual(self.learned, [])                     # nothing is learned from the live words

    def test_only_a_long_piece_of_one_voice_is_learned(self):
        self.gate([([(0.0, 4.0)], 0.8)])
        self.assertEqual(len(self.learned), 1)
        self.gate([([(0.0, 2.0)], 0.8)])                        # too short to learn from
        self.gate([([(0.0, 4.0)], 0.8), ([(4.5, 7.0)], 0.1)])  # two voices: never learned (v1 learned a friend)
        self.assertEqual(len(self.learned), 1)


class FakeVad:
    """Silero's stand-in: a 0.1 s block louder than 0.05 is speech; ≥ 0.3 s of quiet ends it."""

    def __init__(self, _max):
        self.out, self.n, self.open, self.quiet = [], 0, None, 0

    def accept_waveform(self, x):
        if np.abs(x).max(initial=0) > 0.05:
            self.open, self.quiet = self.n if self.open is None else self.open, 0
        elif self.open is not None:
            self.quiet += len(x)
            if self.quiet >= 0.3 * SR:
                self._end(self.n + len(x) - self.quiet)
        self.n += len(x)

    def _end(self, at):
        self.out.append(mock.Mock(start=self.open, samples=range(at - self.open)))
        self.open, self.quiet = None, 0

    def flush(self):
        if self.open is not None:
            self._end(self.n - self.quiet)

    def empty(self):
        return not self.out

    @property
    def front(self):
        return self.out[0]

    def pop(self):
        self.out.pop(0)


class WhileItIsSaid(unittest.TestCase):
    """A take judged as it comes says the same as the whole take judged at key-up, and is mostly judged by then."""

    def setUp(self):
        self.asked = []
        diar = mock.Mock()

        def process(part):
            self.asked.append(len(part) / SR)
            return mock.Mock(sort_by_start_time=lambda: [mock.Mock(speaker=0, start=0.0, end=len(part) / SR)])
        diar.process = process
        for p in (mock.patch.object(T, "make_vad", lambda m: (FakeVad(m), SR // 10)),
                  mock.patch.object(T.Voiceprint, "diarizer", classmethod(lambda cls: diar)),
                  mock.patch.object(T.Voiceprint, "target", classmethod(lambda cls: ME)),
                  mock.patch.object(T.Voiceprint, "enrolled", classmethod(lambda cls: ME)),
                  mock.patch.object(T.Voiceprint, "learn", classmethod(lambda cls, e: None)),
                  # louder than 0.5: someone else
                  mock.patch.object(T.Voiceprint, "embed", classmethod(lambda cls, x: OTHER if x.max() > 0.5 else ME))):
            p.start()
            self.addCleanup(p.stop)

    def take(self, *parts):
        """(seconds, loudness) …"""
        return np.concatenate([np.full(int(s * SR), v, np.float32) for s, v in parts])

    def test_the_same_verdict_either_way(self):
        x = self.take((3, 0.3), (0.6, 0), (4, 0.3), (0.5, 0), (6, 0.9), (0.5, 0), (5, 0.3), (1, 0), (23, 0.3), (0.5, 0), (2, 0.3))
        whole, y = T.Voiceprint.gate(x, T.VP_THRESHOLD)
        self.assertEqual(whole["dropped"], 1)
        for step in (160, 1600, 50000):
            j = T.TakeListener(ME, T.VP_THRESHOLD)
            for i in range(0, len(x), step):
                j.feed(x[i:i + step])
            j.end()
            r, z = j.verdict(x)
            self.assertEqual(r, whole)
            self.assertTrue(np.array_equal(y, z))

    def test_little_is_left_at_key_up(self):
        h = T.Listener(ME)
        h.feed(self.take(*[(3, 0.3), (0.5, 0)] * 12))       # 42 s
        before = sum(self.asked)
        h.finish()
        self.assertGreater(before, 30)
        self.assertLessEqual(sum(self.asked) - before, 2 * T.VP_SPAN)

    def test_a_take_it_could_not_judge_goes_through(self):
        with mock.patch.object(T.Voiceprint, "diarizer", classmethod(lambda cls: (_ for _ in ()).throw(RuntimeError("bad model")))):
            j = T.TakeListener(ME, T.VP_THRESHOLD)
            x = self.take((3, 0.3))
            j.feed(x)
            j.end()
            r, y = j.verdict(x)
        self.assertIsNone(r)
        self.assertIs(y, x)


class CloudTake(unittest.TestCase):
    """serve "stream" with Only my voice on, for a cloud model that wants the take whole: judged while it is said, asked
    once at key-up, never with another speaker's words, never for a cancelled take."""

    def setUp(self):
        self.sent = []

        class Cloud(A.FakeBackend):
            max_chunk = 50

            def transcribe(b, x):
                self.sent.append(x)
                return [(0.0, len(x) / SR, "heard")]
        for p in (mock.patch.dict(T.BACKENDS, {"dashscope": Cloud}), mock.patch.object(T, "local_only", return_value=False),
                  mock.patch.object(T, "file_whole", return_value=True), mock.patch.object(T, "TakeListener", self.Judge),
                  mock.patch.dict(os.environ, {"DASHSCOPE_API_KEY": "sk-test"}),
                  mock.patch.object(T.Voiceprint, "target", classmethod(lambda cls: ME))):
            p.start()
            self.addCleanup(p.stop)
        self.Judge.answer = ({"match": True, "dropped": 1, "drop": [[0.0, 1.0]]}, 0.5)

    class Judge:
        """Halves the audio, so a test can tell what was sent."""
        def __init__(self, target, threshold): pass
        def feed(self, x): pass
        def end(self): pass
        def drop(self): pass
        def verdict(self, x, wait=None): return self.answer[0], x * self.answer[1]

    def stream(self, pcm, cancel=False, on=True, model="qwen3-asr-flash"):
        app, srv = socket.socketpair() if not cancel else tcp_pair()
        with A.config({"record": {"dictation": {"only_my_voice": on}}}):
            t = threading.Thread(target=T.serve_stream, args=(srv, {"model_id": model, "language": "auto"}, b""))
            t.start()
            app.sendall(pcm)
            if cancel:
                app.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
                app.close()
                t.join(10)
                return None
            app.shutdown(socket.SHUT_WR)
            buf = b"".join(iter(lambda: app.recv(65536), b""))
            t.join(10)
        app.close()
        return json.loads(buf)

    PCM = (np.full(2 * SR, 0.4) * 32767).astype("<i2").tobytes()

    def test_only_what_the_user_said_is_sent_and_once(self):
        r = self.stream(self.PCM)
        self.assertEqual((r["ok"], r["text"], r["streamed"], r["speaker"]["dropped"]), (True, "heard", True, 1), r)
        self.assertEqual([len(x) for x in self.sent], [2 * SR])
        self.assertAlmostEqual(float(self.sent[0].max()), 0.2, places=3)

    def test_all_someone_else_is_never_sent(self):
        self.Judge.answer = ({"match": False, "dropped": 1, "drop": [[0.0, 2.0]]}, 1)
        r = self.stream(self.PCM)
        self.assertEqual((r["ok"], r["text"], self.sent), (True, "", []))

    def test_a_take_that_could_not_be_judged_is_sent_as_it_is(self):
        self.Judge.answer = (None, 1)
        r = self.stream(self.PCM)
        self.assertEqual((r["text"], len(self.sent)), ("heard", 1))
        self.assertNotIn("speaker", r)

    def test_a_cancelled_take_is_never_sent(self):
        self.stream(self.PCM, cancel=True)
        self.assertEqual(self.sent, [])

    def test_off_or_on_this_computer_it_takes_no_stream(self):
        self.assertEqual(self.stream(self.PCM, on=False)["code"], "usage")
        self.assertEqual(self.stream(self.PCM, model="sensevoice-small")["code"], "usage")
        self.assertEqual(self.sent, [])


def tcp_pair():
    with socket.create_server(("127.0.0.1", 0)) as s:
        a = socket.create_connection(s.getsockname())
        return a, s.accept()[0]


class Utterances(unittest.TestCase):
    """A stream's text (Volcengine) without another speaker's sentences, by their times."""

    U = [{"text": "我在写代码。", "start_time": 0, "end_time": 2500},
         {"text": "今天中午吃什么？", "start_time": 3100, "end_time": 5800},
         {"text": "先把测试跑完。", "start_time": 6500, "end_time": 8000}]

    def test_their_sentence_is_left_out(self):
        sp = {"match": True, "drop": [[3.0, 6.0]]}
        self.assertEqual(T.voiceprint_utterances("全文", self.U, sp), "我在写代码。先把测试跑完。")

    def test_english_keeps_its_spaces(self):
        u = [{"text": "Hello there.", "start_time": 0, "end_time": 2000},
             {"text": "Lunch?", "start_time": 3200, "end_time": 5000},
             {"text": "Run the tests.", "start_time": 6400, "end_time": 8000}]
        self.assertEqual(T.voiceprint_utterances("x", u, {"match": True, "drop": [[3.0, 5.5]]}),
                         "Hello there. Run the tests.")

    def test_all_someone_else_and_nothing_to_go_by(self):
        self.assertEqual(T.voiceprint_utterances("全文", self.U, {"match": False, "drop": []}), "")
        self.assertEqual(T.voiceprint_utterances("全文", None, {"match": True, "drop": [[3.0, 6.0]]}), "全文")
        self.assertEqual(T.voiceprint_utterances("全文", self.U, {"match": True, "drop": []}), "全文")


class Quick(A.FakeBackend):
    """A backend that takes interim requests (SenseVoice-like)."""
    quick_decode = True


class GateInNote(unittest.TestCase):
    """note() consults the gate before the model is loaded, for dictation only."""

    def setUp(self):
        self.patches = {"BACKENDS": T.BACKENDS, "vad_segments": T.vad_segments}
        T.vad_segments = lambda x, **k: [(0.0, len(x) / SR)]
        T.BACKENDS = {**self.patches["BACKENDS"], "sensevoice": Quick}
        self.real_installed = A.fake_installed("sensevoice-small")
        self.wav = A.write_wav(A.Path(A.tempfile.mkdtemp()) / "w.wav", 1.0)
        self.asked = []
        # the gate is a class method: it goes back on the class. (Put back as T.gate it wasn't, and the last fake
        # stayed for every test after: GateMath, which unittest runs after this class, failed 10 of 10.)
        self.real_gate = T.Voiceprint.gate

    def tearDown(self):
        for k, v in self.patches.items():
            setattr(T, k, v)
        T.Voiceprint.gate = self.real_gate
        T.installed = self.real_installed

    def fake_gate(self, match: bool):
        def g(cls, x, t, interim=False):
            self.asked.append(interim)
            return {"match": match, "similarity": 0.9 if match else 0.1, "threshold": t,
                    "dropped": 0 if match else 1, "drop": [] if match else [[0.0, 1.0]]}, x
        T.Voiceprint.gate = classmethod(g)

    def note(self, e, purpose="dictation", **kw):
        with A.config({"asr": {"auto": False, "backend": "sensevoice"},
                       "record": {"dictation": {"only_my_voice": True}}}):
            return e.note(self.wav, purpose=purpose, model_id="sensevoice-small", **kw)

    def test_a_piece_that_is_all_someone_else_never_loads_the_model(self):
        self.fake_gate(False)
        e = T.NoteEngine()
        r = self.note(e)
        self.assertEqual((r["ok"], r["text"]), (True, ""))
        self.assertEqual((r["speaker"]["match"], r["speaker"]["drop"]), (False, [[0.0, 1.0]]))
        self.assertIsNone(e.backend)                       # dropped before the model was even loaded

    def test_my_piece_is_recognised_with_the_speaker_verdict(self):
        self.fake_gate(True)
        r = self.note(T.NoteEngine())
        self.assertEqual((r["ok"], r["text"]), (True, "heard 1.0s"))
        self.assertEqual((r["speaker"]["match"], r["speaker"]["dropped"]), (True, 0))

    def test_off_in_the_config_the_gate_is_not_even_asked(self):
        self.fake_gate(True)
        with A.config({"asr": {"auto": False, "backend": "sensevoice"}, "record": {"dictation": {}}}):
            r = T.NoteEngine().note(self.wav, purpose="dictation", model_id="sensevoice-small")
        self.assertEqual((r["text"], self.asked), ("heard 1.0s", []))
        self.assertNotIn("speaker", r)

    def test_a_voice_note_is_never_gated(self):
        # a voice note or a recording keeps everyone who speaks: the switch is dictation's
        self.fake_gate(False)
        r = self.note(T.NoteEngine(), purpose=None)
        self.assertEqual((r["text"], self.asked), ("heard 1.0s", []))

    def test_the_app_can_say_a_window_is_already_judged(self):
        self.fake_gate(False)
        r = self.note(T.NoteEngine(), voiceprint=False)
        self.assertEqual((r["text"], self.asked), ("heard 1.0s", []))

    def test_an_interim_request_is_gated_as_interim(self):
        self.fake_gate(True)
        r = self.note(T.NoteEngine(), stop=lambda: False)
        self.assertEqual((r["ok"], r["text"], self.asked), (True, "heard 1.0s", [True]))

    def test_no_profile_fails_open(self):
        T.Voiceprint.gate = classmethod(lambda cls, x, t, interim=False: (_ for _ in ()).throw(
            T.Fail("no voice enrolled", "not_enrolled")))
        r = self.note(T.NoteEngine())
        self.assertEqual((r["ok"], r["text"]), (True, "heard 1.0s"))
        self.assertNotIn("speaker", r)


class Enrollment(unittest.TestCase):
    """enroll / status / clear / learn against a scratch $BLURT_HOME profile (embed_windows faked)."""

    def setUp(self):
        self.path = T.Voiceprint.PROFILE
        self.old = self.path.read_bytes() if self.path.exists() else None
        self.path.unlink(missing_ok=True)
        self.real = T.Voiceprint.embed_windows
        T.Voiceprint._target = None
        T.Voiceprint._learned_at = 0.0

    def tearDown(self):
        T.Voiceprint.embed_windows = self.real
        T.Voiceprint._target = None
        if self.old is None:
            self.path.unlink(missing_ok=True)
        else:
            self.path.write_bytes(self.old)

    def test_enroll_status_learn_clear(self):
        T.Voiceprint.embed_windows = classmethod(lambda cls, x: [ME, ME, ME])
        wav = A.write_wav(A.Path(A.tempfile.mkdtemp()) / "me.wav", 1.0)
        r = T.Voiceprint.enroll(wav)
        self.assertEqual((r["ok"], r["enrolled"], r["takes"]), (True, True, 1))
        self.assertEqual(T.Voiceprint.enroll(wav)["takes"], 2)        # takes accumulate (the voice and room drift)
        self.assertAlmostEqual(float(T.Voiceprint.target() @ ME), 1.0, places=4)
        T.Voiceprint.learn(ME)
        T.Voiceprint.learn(ME)                                         # within VP_LEARN_EVERY: not again
        self.assertEqual(T.Voiceprint.status()["learned"], 1)
        self.assertEqual(T.Voiceprint.enroll(wav)["learned"], 1)      # re-recording keeps what dictation taught
        for _ in range(T.Voiceprint.TAKES + 2):
            T.Voiceprint.enroll(wav)
        self.assertEqual(T.Voiceprint.status()["takes"], T.Voiceprint.TAKES)
        s = T.Voiceprint.clear()
        self.assertEqual((s["enrolled"], s["takes"], s["learned"]), (False, 0, 0))
        self.assertFalse(self.path.exists())
        self.assertIsNone(T.Voiceprint.target())

    def test_what_v1_learned_is_forgotten(self):
        # v1 learned whole cuts, a friend's reply inside one included
        self.path.write_text(json.dumps({"model": T.VP_FILE, "embeddings": [ME.tolist()], "learned": [OTHER.tolist()]}))
        self.assertEqual(T.Voiceprint.status()["learned"], 0)
        self.assertAlmostEqual(float(T.Voiceprint.target() @ ME), 1.0, places=4)

    def test_a_profile_from_another_model_is_stale(self):
        self.path.write_text(json.dumps({"model": "old.onnx", "embeddings": [[1.0] * 512]}))
        s = T.Voiceprint.status()
        self.assertEqual((s["enrolled"], s["stale"]), (False, True))
        self.assertIsNone(T.Voiceprint.target())                       # never compared across models

    def test_room_tone_is_never_learned(self):
        T.Voiceprint.embed_windows = classmethod(lambda cls, x: [ME])  # one window: too little speech
        wav = A.write_wav(A.Path(A.tempfile.mkdtemp()) / "quiet.wav", 1.0)
        self.assertEqual(T.Voiceprint.enroll(wav)["code"], "too_short")
        self.assertFalse(self.path.exists())

    def test_a_missing_wav_is_a_clean_error(self):
        self.assertEqual(T.Voiceprint.enroll(A.Path("/no/such.wav"))["code"], "not_found")

    def test_a_corrupt_profile_is_treated_as_empty_instead_of_crashing(self):
        self.path.write_text('{"model": "' + T.VP_FILE + '", "embeddings": [[1.0]]}}', encoding="utf-8")
        self.assertEqual(T.Voiceprint.profile(), {})
        self.assertIsNone(T.Voiceprint.target())
        self.assertEqual(T.Voiceprint.status()["enrolled"], False)


if __name__ == "__main__":
    unittest.main()
