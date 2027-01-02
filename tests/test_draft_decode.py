"""draft_decode: the answer is the model's own greedy one, whatever the draft (docs/design/dictation.md §Drafted decoding)."""
import random
import sys
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "skills" / "blurt" / "scripts"))
import draft_decode  # noqa: E402
import polish  # noqa: E402

EOS = 0


class Model:
    """Says `answer` whatever it is given, as a language model does: the token after n tokens depends on them being
    the right ones — a wrong one left in the cache shows as a wrong answer."""

    def __init__(self, answer):
        self.answer, self.cache, self.passes = [*answer, EOS], [], 0

    def step(self, tokens):
        self.passes += 1
        out = []
        for t in tokens:
            self.cache.append(t)
            n = len(self.cache)
            out.append(self.answer[n] if self.cache == self.answer[:n] and n < len(self.answer) else -1)
        return out

    def drop(self, n):
        del self.cache[len(self.cache) - n:]


def run(answer, draft, limit=10_000, stop=None):
    m = Model(answer)
    out, stats = draft_decode.decode(m.answer[0], draft, m.step, m.drop, {EOS}, limit, stop)
    return out, stats, m


class DraftDecode(unittest.TestCase):
    def test_the_answer_is_the_models_whatever_the_draft(self):
        rnd = random.Random(1)
        for _ in range(400):
            src = [rnd.randint(1, 40) for _ in range(rnd.randint(1, 80))]
            ans = []
            for t in src:                       # polish: some words left out, marks put in, a word changed
                r = rnd.random()
                if r < 0.1:
                    continue
                ans.append(rnd.randint(41, 60) if r < 0.15 else t)
                if r > 0.85:
                    ans.append(99)
            ans = ans or [1]
            for draft in (src, [], src[::-1], ans, [5] * 30, [*src, EOS]):
                out, _, _ = run(ans, draft)
                self.assertEqual(out, ans)

    def test_a_copy_takes_few_passes(self):
        src = list(range(1, 161))
        ans = [x for i, t in enumerate(src) for x in ([t, 999] if i % 20 == 19 else [t])]
        out, stats, _ = run(ans, src)
        self.assertEqual(out, ans)
        self.assertLess(stats["passes"], len(ans) / 4)

    def test_the_limit_and_stop_hold(self):
        src = list(range(1, 100))
        self.assertEqual(run(src, src, limit=10)[0], src[:10])
        out, _, _ = run(src, src, stop=lambda o: len(o) > 20)
        self.assertLess(len(out), 60)
        self.assertEqual(out, src[:len(out)])
        self.assertEqual(run([], src)[0], [])

    def test_one_draft_goes_on_through_the_parts_of_a_window(self):
        src = list(range(1, 91))
        d = draft_decode.Draft(src)
        for part in (src[:30], src[30:60], src[60:]):
            m = Model(part)
            out, stats = draft_decode.decode(part[0], d, m.step, m.drop, {EOS}, 999)
            self.assertEqual(out, part)
            self.assertLess(stats["passes"], 9)


class Hedged(unittest.TestCase):
    OK = {"text": "cloud", "fell_back": False, "ms": 1}

    def local(self):
        self.asked += 1
        return {"text": "local", "fell_back": False, "ms": 1}

    def setUp(self):
        self.asked = 0

    def test_a_quick_cloud_answer_is_alone(self):
        self.assertEqual(polish.hedged(lambda: self.OK, self.local, 0.5, 1)["text"], "cloud")
        self.assertEqual(self.asked, 0)

    def test_a_slow_one_still_wins_in_time_and_loses_after(self):
        def slow(s):
            return lambda: (time.sleep(s), self.OK)[1]
        self.assertEqual(polish.hedged(slow(0.15), self.local, 0.05, 1)["text"], "cloud")
        t0 = time.time()
        r = polish.hedged(slow(2), self.local, 0.05, 0.2)
        self.assertLess(time.time() - t0, 1)
        self.assertEqual((r["text"], r["cloud_error"]), ("local", "cloud_late"))

    def test_a_refused_or_broken_one_is_the_local_models(self):
        r = polish.hedged(lambda: {"fell_back": True, "reason": "cloud_auth", "ms": 3}, self.local, 0.5, 1)
        self.assertEqual((r["text"], r["cloud_error"]), ("local", "cloud_auth"))

        def broken():
            raise RuntimeError("x")
        self.assertEqual(polish.hedged(broken, self.local, 0.5, 1)["text"], "local")


class OwnServer(unittest.TestCase):
    """A server on this computer shares the GPU with the local model: asked alone, the local one only after it failed (#223)."""
    def run_with(self, url, answer, slow=0.0):
        from unittest import mock
        import threading
        e, seen = polish.Engine(), []
        busy = threading.Event()

        def cloud(*a, **k):
            busy.set()
            time.sleep(slow)
            busy.clear()
            return dict(answer)

        def light(*a, **k):
            seen.append("beside" if busy.is_set() else "after")
            return {"ok": True, "text": "local", "fell_back": False, "ms": 1}
        with mock.patch.object(polish, "cloud_polish", cloud), mock.patch.object(polish, "selected", lambda: "m"), \
             mock.patch.object(polish, "cloud_patience", lambda t: (0.05, 0.1)), \
             mock.patch.object(e, "_light", light), mock.patch.object(e, "_structure", light), \
             mock.patch.object(e, "cased", lambda r, *a: r):
            c = {"provider": "custom", "base_url": url, "model": "x", "key": "k"}
            return e.polish("一句话说完了", cloud=c), e.structure("一句话说完了", cloud=c), seen

    def test_a_slow_one_is_waited_for_alone(self):
        ok = {"ok": True, "text": "cloud", "fell_back": False, "ms": 1}
        for url in ("http://localhost:11434/v1", "http://127.0.0.1:1234/v1"):
            p, s, seen = self.run_with(url, ok, 0.3)
            self.assertEqual((p["text"], s["text"], seen), ("cloud", "cloud", []))
        _, _, seen = self.run_with("https://api.deepseek.com", ok, 0.3)
        self.assertEqual(seen, ["beside", "beside"])            # a service elsewhere: as before

    def test_one_that_failed_gives_way(self):
        p, s, seen = self.run_with("http://localhost:11434/v1", {"ok": True, "text": "x", "fell_back": True, "reason": "cloud_network"})
        self.assertEqual((p["text"], p["cloud_error"], s["text"], seen), ("local", "cloud_network", "local", ["after", "after"]))


class Room(unittest.TestCase):
    def test_a_warm_server_stays_while_the_mac_has_room(self):
        from _common import SERVE_IDLE, room_idle, serve_exit_reason
        self.assertEqual(room_idle(SERVE_IDLE, "pro", 1, 60), float("inf"))
        self.assertEqual(room_idle(SERVE_IDLE, "standard", 1, 60), 1800)
        self.assertEqual(room_idle(SERVE_IDLE, "pro", 1, 10), SERVE_IDLE)           # memory short
        self.assertEqual(room_idle(SERVE_IDLE, "standard", 1, 30), SERVE_IDLE)
        self.assertEqual(room_idle(SERVE_IDLE, "light", 1, 90), SERVE_IDLE)
        self.assertEqual(room_idle(SERVE_IDLE, "pro", None, 90), SERVE_IDLE)        # nobody to end it
        self.assertEqual(room_idle(SERVE_IDLE, "pro", 1, None), SERVE_IDLE)         # not a Mac
        self.assertEqual(room_idle(300, "pro", 1, 90), 300)                         # asked for
        self.assertIsNone(serve_exit_reason(True, 90_000, 90_000, [], "pro", float("inf"), 1800))


if __name__ == "__main__":
    unittest.main()
