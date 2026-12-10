"""Personal models (docs/design/personal-model.md): what personal_model.py packs and leaves out, that the server in
between only ever gets sealed bytes, sending that carries on where it stopped, the answers, the training folder, and
switching models without touching other settings. The service is a local stub; mock data only.

  uv run --with pytest --with cryptography --with numpy --with sherpa-onnx pytest tests/test_personal_model.py -q
"""
from __future__ import annotations

import io
import json
import sys
import tarfile
import threading
import wave
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import pytest

pytest.importorskip("cryptography")
ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "skills" / "blurt" / "scripts"))
import personal_model as P  # noqa: E402
import personal_seal as S  # noqa: E402
from cryptography.hazmat.primitives import serialization as ser  # noqa: E402
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey  # noqa: E402

PRIV = X25519PrivateKey.generate()
RAW = PRIV.private_bytes(ser.Encoding.Raw, ser.PrivateFormat.Raw, ser.NoEncryption())
PUB = PRIV.public_key().public_bytes(**S.RAW)
PART = 64 * 1024


def tone(path: Path, seconds: float) -> None:
    import array
    import random
    r = random.Random(str(path))
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(16000)
        w.writeframes(array.array("h", (r.randint(-9000, 9000) for _ in range(int(seconds * 16000)))).tobytes())


class Service:
    """The job server as the client sees it: one job, its parts, and whatever state the test puts it in."""

    def __init__(self):
        self.job, self.parts, self.sent, self.files, self.answers, self.drop = None, {}, [], {}, None, set()
        outer = self

        class H(BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def out(self, o, status=200):
                b = o if isinstance(o, bytes) else json.dumps(o).encode()
                self.send_response(status)
                self.send_header("Content-Length", str(len(b)))
                self.end_headers()
                self.wfile.write(b)

            def run(self):
                body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
                outer.handle(self, self.command, self.path, body)
            do_GET = do_POST = do_PUT = do_DELETE = run
        self.http = ThreadingHTTPServer(("127.0.0.1", 0), H)
        threading.Thread(target=self.http.serve_forever, daemon=True).start()
        self.url = f"http://127.0.0.1:{self.http.server_port}"

    def handle(self, h, method, path, body):
        if path == "/v1/status":
            return h.out({"ok": True, "open": True, "min_minutes": 0.02, "ahead": 2, "minutes": 30, "worker_online": True, "email": False})
        if method == "POST" and path == "/v1/jobs":
            d = json.loads(body)
            if not self.job:
                self.job = {"id": "Ab_-" * 8, "state": "uploading", "size": d["size"], "parts": -(-d["size"] // PART), "part_size": PART}
                self.request = d
            return h.out({"ok": True, "job": {**self.job, "have": sorted(self.parts)}}, 201)
        if "/parts/" in path:
            i = int(path.rsplit("/", 1)[1])
            self.sent.append(i)
            if i in self.drop:
                return h.out({"ok": False, "code": "bad_length"}, 400)
            self.parts[i] = body
            return h.out({"ok": True})
        if path.endswith("/uploaded"):
            self.job["state"] = "waiting"
        elif path.endswith("/answers"):
            self.answers, self.job["state"] = body, "queued"
        elif path.endswith(("/review", "/model")):
            return h.out(self.files[path.rsplit("/", 1)[1]])
        elif path.endswith("/installed"):
            self.installed = True
        elif method == "DELETE":
            self.deleted = True
        return h.out({"ok": True, "job": self.job})

    def bundle(self) -> tuple[dict, dict]:
        raw = b"".join(self.parts[i] for i in sorted(self.parts))
        out = io.BytesIO()
        S.open_from(RAW, "bundle", io.BytesIO(raw), out)
        files = {}
        with tarfile.open(fileobj=io.BytesIO(out.getvalue())) as t:
            for m in t:
                assert (m.uname, m.uid, m.mtime) == ("", 0, 0)
                files[m.name] = t.extractfile(m).read()
        return json.loads(files["manifest.json"]), files


@pytest.fixture
def svc(tmp_path, monkeypatch):
    h = tmp_path / "home"
    (h / "dictation" / "audio").mkdir(parents=True)
    rows = []
    for i, extra in (("d-1", {}), ("d-2", {}), ("other-voice", {"voice_dropped": [[0, 1]]}), ("translated", {"translate": {"to": "en"}}),
                     ("no-audio", {})):
        tone(h / "dictation" / "audio" / f"{i}.wav", 3)
        rows.append({"id": i, "t": f"2026-12-01T10:00:0{len(rows)}+08:00", "app": "Notes", "bundle": "com.apple.Notes", "duration": 3.0,
                     "raw": f"heard {i}", "text": f"typed {i}", "audio": f"audio/{i}.wav", "context": "SECRET around the cursor",
                     "pieces": [{"start": 0, "end": 1.5, "asr_text": f"one {i}", "raw": "x"}, {"start": 1.5, "end": 3, "raw": f"two {i}"}], **extra})
    (h / "dictation" / "audio" / "no-audio.wav").unlink()
    (h / "dictation" / "history.jsonl").write_text("".join(json.dumps(r) + "\n" for r in rows))
    (h / "config.json").write_text(json.dumps({"language": "en", "record": {"fps": 60, "dictation": {"polish": "light", "asr_model": "qwen3-asr-1.7b-mlx"}}}))
    s = Service()
    for k, v in {"BLURT_HOME": str(h), "BLURT_TRAIN_URL": s.url, "BLURT_TRAIN_KEY": PUB.hex()}.items():
        monkeypatch.setenv(k, v)
    monkeypatch.setenv("NO_PROXY", "127.0.0.1")
    monkeypatch.setattr(P, "blurt_home", lambda: h)
    monkeypatch.setattr(P, "MODELS_DIR", h / "models")
    monkeypatch.setattr(P, "MIN_NEW_SECONDS", 1)
    monkeypatch.setattr(P, "global_config", lambda: json.loads((h / "config.json").read_text()))
    monkeypatch.setattr(P, "read_global_config", lambda: (json.loads((h / "config.json").read_text()), True))
    monkeypatch.setattr(P, "base_model", lambda: {"id": "qwen3-asr-1.7b-mlx", "name": "Qwen3-ASR 1.7B", "installed": True, "size_mb": 1})
    monkeypatch.setattr(P, "eligible", lambda _b: {"ok": True})
    s.home = h
    P.status()      # learns the service's least minutes
    yield s
    s.http.shutdown()


def result(s: Service, names: dict[str, bytes]) -> None:
    raw, out = io.BytesIO(), io.BytesIO()
    with tarfile.open(fileobj=raw, mode="w") as t:
        for n, b in names.items():
            i = tarfile.TarInfo(n)
            i.size = len(b)
            t.addfile(i, io.BytesIO(b))
    S.seal((P.job_dir() / "reply.key").read_bytes(), "model", io.BytesIO(raw.getvalue()), out)
    s.files["model"] = out.getvalue()


def start(**kw):
    return P.start({"takes": ["d-1", "d-2", "other-voice", "translated", "no-audio"], **kw})


def test_only_the_users_own_recordings_count(svc):
    (app,) = P.sources(0)["apps"]
    assert {t["id"] for t in app["takes"]} == {"d-1", "d-2"} and app["minutes"] == 0.1


def test_what_is_sent(svc):
    start(llm=False)
    for p in P.job_dir().glob("bundle*"):
        assert p.name == "bundle.sealed" and b"typed d-1" not in p.read_bytes()
    P.refresh()
    man, files = svc.bundle()
    assert man["llm"] is False and {t["id"] for t in man["takes"]} == {"d-1", "d-2"}
    assert "SECRET" not in json.dumps(man) and "Notes" not in json.dumps(man)        # nothing around the cursor, no app names
    t = next(t for t in man["takes"] if t["id"] == "d-1")
    assert [p["text"] for p in t["pieces"]] == ["one d-1", "two d-1"] and t["typed"] == "typed d-1" and t["audio"] in files
    assert svc.request["consent"] == 1 and "typed" not in json.dumps(svc.request)
    assert P.job()["state"] == "waiting" and not (P.job_dir() / "bundle.sealed").exists()


def test_too_little_and_one_at_a_time(svc):
    with pytest.raises(P.Fail) as e:
        P.start({"takes": []})
    assert e.value.code == "too_little" and not P.job_dir().exists()


def test_sending_carries_on(svc):
    start()
    svc.drop = {2}
    with pytest.raises(P.Fail):
        P.refresh()
    assert P.job()["state"] == "uploading" and P.job()["sent"] == 2 * PART
    svc.drop, svc.sent = set(), []
    P.refresh()
    assert 0 not in svc.sent and 1 not in svc.sent and svc.sent[0] == 2 and svc.bundle()[0]["takes"]


def test_check_and_answer(svc):
    start()
    P.refresh()
    out = io.BytesIO()
    items = [{"id": "d-1/0", "take": "d-1", "n": 0, "start": 0, "end": 1.5, "options": ["one", "won"]}]
    S.seal((P.job_dir() / "reply.key").read_bytes(), "review", io.BytesIO(json.dumps(items).encode()), out)
    svc.files["review"] = out.getvalue()
    svc.job.update(state="review", review=1)
    P.refresh()
    (i,) = P.review()["items"]
    assert Path(i["audio"]).is_file() and i["options"] == ["one", "won"]
    P.answer({"answers": [{"id": "d-1/0", "said": "won"}]})
    got = io.BytesIO()
    assert b"won" not in svc.answers
    S.unseal((P.job_dir() / "reply.key").read_bytes(), "answers", io.BytesIO(svc.answers), got)
    assert json.loads(got.getvalue()) == [{"id": "d-1/0", "said": "won"}] and P.job()["state"] == "queued"


def test_finished_then_again(svc, monkeypatch):
    folded = []
    monkeypatch.setattr(P, "fold", folded.append)
    start()
    P.refresh()
    labels = [{"take": "d-1", "n": 0, "start": 0, "end": 1.5, "said": "right words", "how": "agreed"}]
    result(svc, {"labels.json": json.dumps(labels).encode(), "cases.json": b'[{"take": "d-1", "said": "a", "before": "b", "after": "a"}]',
                 "lora.safetensors": b"weights", "../evil": b"x"})
    svc.job.update(state="ready", available=True, result={"fixed": 1, "tested": 4})
    s = P.refresh()
    (m,) = s["models"]
    assert s["job"] is None and m["state"] == "ready" and folded == [m["id"]] and svc.installed and not m["active"]
    assert not list(svc.home.rglob("evil")) and P.cases(m["id"])["cases"][0]["audio"].endswith(".flac") or not P.IS_MAC
    assert [t["id"] for t in P.training_set()] == ["d-1"]               # only what has labels is kept, with its recording
    assert {t["id"] for t in P.sources(0)["apps"][0]["takes"]} == {"d-2"}
    svc.job = None
    svc.parts.clear()
    (svc.home / "dictation" / "history.jsonl").open("a").write(json.dumps({
        "id": "d-9", "t": "2026-12-05T10:00:00+08:00", "duration": 61, "raw": "r", "text": "t", "audio": "audio/d-9.wav"}) + "\n")
    tone(svc.home / "dictation" / "audio" / "d-9.wav", 61)
    P.start({"takes": ["d-9"]})
    P.refresh()
    old = next(t for t in svc.bundle()[0]["takes"] if t["id"] == "d-1")
    assert old["pieces"] == [{"n": 0, "start": 0, "end": 1.5, "said": "right words"}]


def test_a_file_not_from_the_gpu_machine_is_refused(svc, monkeypatch):
    start()
    P.refresh()
    out = io.BytesIO()
    S.seal(b"x" * 32, "model", io.BytesIO(b"forged"), out)
    svc.files["model"] = out.getvalue()
    svc.job.update(state="ready", available=True)
    with pytest.raises(P.Fail):
        P.refresh()
    assert not P.models() and P.job()


def test_switching_keeps_every_other_setting(svc, monkeypatch):
    md = P.root() / "models" / "abc"
    md.mkdir(parents=True)
    (md / "lora.safetensors").write_bytes(b"x")
    P.save_json(md / "model.json", {"id": "abc", "created": 1, "base": "qwen3-asr-0.6b-mlx", "state": "ready"})

    def fold(mid):
        P.folder(mid).mkdir(parents=True)
        P.save_json(P.folder(mid) / P.DOWNLOAD_MANIFEST, [])
    monkeypatch.setattr(P, "fold", fold)
    P.use("abc")
    c = P.global_config()
    assert c["language"] == "en" and c["record"]["fps"] == 60 and c["record"]["dictation"]["polish"] == "light"
    assert c["record"]["dictation"]["asr_model"] == "qwen3-asr-0.6b-mlx"
    P.use("abc")                        # twice: what was there before isn't forgotten
    P.use(None)
    d = P.global_config()["record"]["dictation"]
    assert d == {"polish": "light", "asr_model": "qwen3-asr-1.7b-mlx"}
    for bad in ("../../x", "nope"):
        with pytest.raises(P.Fail):
            P.use(bad)


def test_dictation_loads_the_personal_folder(svc, monkeypatch):
    T = pytest.importorskip("transcribe")
    f = svc.home / "models" / "asr" / "personal-abc"
    f.mkdir(parents=True)
    (f / T.DOWNLOAD_MANIFEST if hasattr(T, "DOWNLOAD_MANIFEST") else f / ".blurt-manifest.json").write_text("[]")
    monkeypatch.setattr(T, "MODELS_DIR", svc.home / "models")
    cfg = {"record": {"dictation": {"personal_model_on": True, "personal_model": {"id": "abc", "base": "qwen3-asr-0.6b-mlx"}}}}
    monkeypatch.setattr(T, "global_config", lambda: cfg)
    assert T.personal_folder("qwen3-asr-0.6b-mlx") == f
    assert T.personal_folder("qwen3-asr-1.7b-mlx") is None
    cfg["record"]["dictation"]["personal_model_on"] = False
    assert T.personal_folder("qwen3-asr-0.6b-mlx") is None
    cfg["record"]["dictation"]["personal_model_on"] = True
    cfg["record"]["dictation"]["personal_model"]["id"] = "../x"
    assert T.personal_folder("qwen3-asr-0.6b-mlx") is None


def test_the_answer_to_uploaded_got_lost(svc):
    start()
    P.refresh()
    P.save_job(state="uploading")       # as the Mac remembers it when the lid closed on the answer
    svc.job["state"], svc.sent = "preparing", []
    P.refresh()
    assert P.job()["state"] == "preparing" and not svc.sent


def test_another_speech_model_chosen_meanwhile_stands(svc, monkeypatch):
    md = P.root() / "models" / "abc"
    md.mkdir(parents=True)
    (md / "lora.safetensors").write_bytes(b"x")
    P.save_json(md / "model.json", {"id": "abc", "created": 1, "base": "qwen3-asr-0.6b-mlx", "state": "ready"})
    monkeypatch.setattr(P, "fold", lambda mid: P.folder(mid).mkdir(parents=True) or P.save_json(P.folder(mid) / P.DOWNLOAD_MANIFEST, []))
    P.use("abc")
    (P.folder("abc").with_name(".personal-old.tmp")).mkdir()
    P.set_dictation(asr_model="sensevoice-small")
    assert P.active() is None
    P.delete("abc")
    d = P.global_config()["record"]["dictation"]
    assert d["asr_model"] == "sensevoice-small" and "personal_model" not in d


def test_deleting_a_dictation_deletes_its_training_copy(svc, monkeypatch):
    monkeypatch.setattr(P, "fold", lambda _m: None)
    start()
    P.refresh()
    labels = [{"take": t, "n": 0, "start": 0, "end": 1.5, "said": "x"} for t in ("d-1", "d-2")]
    result(svc, {"labels.json": json.dumps(labels).encode()})
    svc.job.update(state="no_gain", available=True)
    P.refresh()
    assert {t["id"] for t in P.training_set()} == {"d-1", "d-2"}
    with (svc.home / "dictation" / "history.jsonl").open("a") as f:
        f.write(json.dumps({"op": "delete", "ids": ["d-1"]}) + "\n")
    P.status(offline=True)
    assert [t["id"] for t in P.training_set()] == ["d-2"] and len(list((P.root() / "set" / "a").iterdir())) == 1


def test_delete_all_leaves_nothing(svc):
    start()
    P.refresh()
    P.delete_all()
    assert svc.deleted and not (svc.home / "personal-model").exists()
