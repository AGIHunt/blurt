# /// script
# requires-python = ">=3.10"
# dependencies = ["cryptography>=43,<60", "numpy==2.3.4; python_version >= '3.11'", "numpy==2.2.6; python_version < '3.11'", "sherpa-onnx==1.13.8", "truststore==0.10.5", "opencc-python-reimplemented==0.1.7"]
# ///
"""A personal speech model (docs/design/personal-model.md): the user's own recordings are sent to Blurt's training
service, which sends back a small file that makes Qwen3-ASR hear this one person better. Off unless the user turns it on
(record.dictation.personal_model_on); nothing is sent without `start`.

  personal_model.py status [--offline]     everything the page shows (see `status`)
  personal_model.py sources [--days N]     the dictations that could be used, by app → {"apps": [{"app", "minutes",
                                           "takes": [{"id", "t", "text", "seconds"}]}]}
  personal_model.py cards [--lang zh|en]   the speaking cards and which are recorded
  personal_model.py add-card --card ID --wav FILE        keep a recorded card (its earlier recording goes)
  personal_model.py delete-card ID
  personal_model.py start < {"takes": [ids], "cards": true, "words": true, "email": "", "llm": true, "lang": "zh"}
                                           packs and seals what was chosen; `refresh` sends it
  personal_model.py refresh                the next step of the training under way: sends what is left to send, asks how
                                           it is going, fetches the sentences to check, or the finished model
  personal_model.py review                 the sentences to check → {"items": [{"id", "audio", "start", "end", "options"}]}
  personal_model.py answer < {"answers": [{"id", "said"} | {"id", "drop": true}]}
  personal_model.py use ID | --stock       dictate with this model, or with the one everyone has
  personal_model.py cases ID               what it hears better → {"cases": [{"said", "before", "after", "audio", …}]}
  personal_model.py delete ID              a training or a model: here, on the server and on the GPU machine
  personal_model.py delete-all             all of it, the training folder too

Files, all in $BLURT_HOME/personal-model/ (0700): key (who we are to the service: random, made here), job/ (the training
under way: the takes as chosen, their sealed bundle, the key its answers come back under), set/ (the sentences and
recordings of finished trainings, for the next one: the service keeps none), cards/, models/<id>/. A folded model is in
$BLURT_HOME/models/asr/personal-<id>/.
Errors ({"ok": false, "code"}): network, full (not taking any now), one_at_a_time, monthly_limit, rate_limited,
too_little, too_large, bad_email, not_found, wrong_state, disk, no_base (the stock model isn't here), server.
"""
from __future__ import annotations

import argparse
import errno
import hashlib
import http.client
import io
import json
import os
import platform
import re
import secrets
import shutil
import socket
import ssl
import sys
import tarfile
import time
import urllib.error
import urllib.request
import wave
from datetime import datetime
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from _common import (  # noqa: E402
    DOWNLOAD_MANIFEST, IS_MAC, MODELS_DIR, blurt_home, file_lock, global_config, load_json, private_dir, read_global_config, save_json,
    use_system_certs)

ENDPOINT = "https://blurt-train.agihunt.info"
# The same service without Cloudflare in front: 0.15 s a request inside China instead of several seconds. Tried first; its
# certificate (below, public, until 2041) isn't one browsers know, so this client trusts exactly that one.
DIRECT = "blurt-train-direct.agihunt.info"
# what a bundle is sealed for: only the GPU machine has the other half of this key
WORKER_KEY = "5a9d76c8ae1a18b1112f6aa94faba7440f96466bcd5c74bdacd5881496d41947"
BASES = {"qwen3-asr-1.7b-mlx": "qwen3-asr-1.7b", "qwen3-asr-0.6b-mlx": "qwen3-asr-0.6b"}
MAX_MINUTES = 150           # one training's speech: the new dictations first, then the earlier trainings' own
MAX_NEW_MINUTES = 120
MIN_MINUTES = 6             # until the service says otherwise
MIN_NEW_SECONDS = 60        # a training with nothing new in it would only make the last model again
_SAFE = re.compile(r"[A-Za-z0-9_.-]{1,80}")


CERTIFICATE = """-----BEGIN CERTIFICATE-----
MIIEpDCCA4ygAwIBAgIUXHfzgsJt8YUPBCVRo9Wnq1/WSTgwDQYJKoZIhvcNAQEL
BQAwgYsxCzAJBgNVBAYTAlVTMRkwFwYDVQQKExBDbG91ZEZsYXJlLCBJbmMuMTQw
MgYDVQQLEytDbG91ZEZsYXJlIE9yaWdpbiBTU0wgQ2VydGlmaWNhdGUgQXV0aG9y
aXR5MRYwFAYDVQQHEw1TYW4gRnJhbmNpc2NvMRMwEQYDVQQIEwpDYWxpZm9ybmlh
MB4XDTI2MDMyMjE2MjEwMFoXDTQxMDMxODE2MjEwMFowYjEZMBcGA1UEChMQQ2xv
dWRGbGFyZSwgSW5jLjEdMBsGA1UECxMUQ2xvdWRGbGFyZSBPcmlnaW4gQ0ExJjAk
BgNVBAMTHUNsb3VkRmxhcmUgT3JpZ2luIENlcnRpZmljYXRlMIIBIjANBgkqhkiG
9w0BAQEFAAOCAQ8AMIIBCgKCAQEAsJE0IkKsv5I6gTfxs0i8/XVqZ4DZ38M6aQaB
YUCjm+Gwi0/lCUgu2Y0Oao8aEsUqh8+gu0n3zrsWD5p0nibxPrZfKdDtPC3WLxXm
kWsjKThMeRdlzeF/+nVE8s+6mJP//QWaG5MtiVOELdEZV7fnF7g501qD60yp5lay
Lj0up92JdGMeFZgs+k1/rKUMIkP8TerPYvPFguKAsw6feaOpDg/cUsKyo+uQ0+o9
D5M0n6cj16kdqt57/x0jzwfq+SjuyEIxzh9v7kNLM9/OHyXrAg41o0cD/tqGW+LZ
BV48is6TFjo9rJfOnnVXqmgtizoUwLUeuPWrdVpgaiHrNyh5FwIDAQABo4IBJjCC
ASIwDgYDVR0PAQH/BAQDAgWgMB0GA1UdJQQWMBQGCCsGAQUFBwMCBggrBgEFBQcD
ATAMBgNVHRMBAf8EAjAAMB0GA1UdDgQWBBQkWdYdlCQLyN4xncM/N3C1iBspTjAf
BgNVHSMEGDAWgBQk6FNXXXw0QIep65TbuuEWePwppDBABggrBgEFBQcBAQQ0MDIw
MAYIKwYBBQUHMAGGJGh0dHA6Ly9vY3NwLmNsb3VkZmxhcmUuY29tL29yaWdpbl9j
YTAnBgNVHREEIDAegg4qLmFnaWh1bnQuaW5mb4IMYWdpaHVudC5pbmZvMDgGA1Ud
HwQxMC8wLaAroCmGJ2h0dHA6Ly9jcmwuY2xvdWRmbGFyZS5jb20vb3JpZ2luX2Nh
LmNybDANBgkqhkiG9w0BAQsFAAOCAQEAM6WexSbkBDg2+SfKvOM4IhL7+a4QaKX1
yEQlex7sx3+zzWp++oLjHHGdaJcAJqUWO3njmHNeVSbk0y6BE0V0ppFvmNp3DV01
vkMD6YjXHBDklpape9Q5N/GUQOzLA67An4cRe+GK57rVHlGT1ldZuXJL4AYDD63u
PYwKXGLfeuCfYRVGdGo9DGSd8/mUhrvVwzhXyGrs3kj0jEwrwELqwnZg9FfMtJ1d
sy1QIoxWnRoodnmqjxcQpE8p49DMTs0svF9PaTGGj4dw54V3TUmw/n4bpeEpf/E9
M7GQXBdWioPj/hHM+yxhBAaO3Rl3UfrwDo4q5GTs7LKjvA99+nWWog==
-----END CERTIFICATE-----
"""


class Fail(Exception):
    def __init__(self, message: str, code: str = "error"):
        super().__init__(message)
        self.code = code


def emit(obj: dict) -> None:
    print(json.dumps(obj, ensure_ascii=False), flush=True)


def root() -> Path:
    return private_dir(blurt_home() / "personal-model")


def job_dir() -> Path:
    return root() / "job"


def job() -> dict | None:
    return load_json(job_dir() / "job.json", None)


def save_job(new: bool = False, **kw) -> dict:
    """Notes something about the training under way. One deleted meanwhile (by another process) stays deleted."""
    j = job()
    if j is None and not new:
        raise Fail("deleted", "not_found")
    j = {**(j or {}), **kw}
    save_json(job_dir() / "job.json", j)
    return j


# ------------------------------------------------------------------ the service
def key() -> str:
    p = root() / "key"
    if not p.exists():
        fd = os.open(p, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "w") as f:
            f.write(secrets.token_urlsafe(32))
    return p.read_text().strip()


class _Direct(http.client.HTTPSConnection):
    def connect(self):
        s = socket.create_connection((DIRECT, 443), 4)
        s.settimeout(self.timeout)
        self.sock = self._context.wrap_socket(s, server_hostname=self.host)


# made before use_system_certs() hands certificates to macOS, which refuses this one ("not standards compliant")
_CONTEXT = ssl.create_default_context(cadata=CERTIFICATE)
_CONTEXT.verify_flags |= ssl.VERIFY_X509_PARTIAL_CHAIN
_direct_ok: bool | None = None


def _request(method: str, path: str, data: bytes | None, headers: dict, timeout: float):
    """The answer, opened: straight to the server, or through Cloudflare where that doesn't get through."""
    global _direct_ok
    own = os.environ.get("BLURT_TRAIN_URL")
    if not own and _direct_ok is not False:
        c = _Direct(ENDPOINT.removeprefix("https://"), timeout=timeout, context=_CONTEXT)
        try:
            if _direct_ok is None:
                c.connect()
            _direct_ok = True
        except OSError:
            _direct_ok = False
            c.close()
        else:
            c.request(method, path, data, headers)
            return c.getresponse()
    req = urllib.request.Request((own or ENDPOINT).rstrip("/") + path, data, headers, method=method)
    try:
        return urllib.request.urlopen(req, timeout=timeout)
    except urllib.error.HTTPError as e:
        return e


def call(method: str, path: str, body=None, headers: dict | None = None, to: Path | None = None, timeout: float = 30):
    """One request. `body`: a dict (JSON) or bytes; `to`: the answer goes into this file."""
    data = json.dumps(body).encode() if isinstance(body, dict) else body
    try:
        with _request(method, path, data, {"Authorization": "Bearer " + key(), "User-Agent": "Blurt",
                                           "Content-Type": "application/octet-stream", **(headers or {})}, timeout) as r:
            if r.status >= 400:
                try:
                    code = json.loads(r.read()).get("code") or "server"
                except ValueError:
                    code = "server"
                raise Fail(f"HTTP {r.status}", code)
            if to is None:
                return json.loads(r.read())
            with open(to, "wb") as f:
                shutil.copyfileobj(r, f)
            return None
    except (OSError, http.client.HTTPException, ValueError) as e:
        raise Fail(f"{type(e).__name__}", "network") from None


# ------------------------------------------------------------------ what there is to train on
def history() -> list[dict]:
    """The dictations whose recording is still here and is the user's own voice only: not one with another speaker's
    words left out (voice_dropped), not a translation (what was typed isn't what was said)."""
    import dictation  # noqa: PLC0415
    base = (blurt_home() / "dictation").resolve()
    out = []
    for e in dictation.load(base / "history.jsonl"):
        a = e.get("audio")
        if not isinstance(a, str) or e.get("voice_dropped") or e.get("translate"):
            continue
        p = (base / a).resolve()
        if p.is_relative_to(base) and p.is_file() and float(e.get("duration") or 0) >= 1 and _SAFE.fullmatch(str(e["id"])):
            out.append({**e, "_wav": p})
    return out


def speech_seconds(e: dict) -> float:
    ps = e.get("pieces") or []
    return sum(max(0.0, float(p["end"]) - float(p["start"])) for p in ps) if ps else float(e.get("duration") or 0)


def training_set() -> list[dict]:
    return [t for t in load_json(root() / "set" / "takes.json", []) or [] if (root() / "set" / t["audio"]).is_file()]


def forget_deleted() -> None:
    """A dictation the user deleted from the history goes from the training folder too. One that only got old stays."""
    gone: set = set()
    try:
        for ln in (blurt_home() / "dictation" / "history.jsonl").read_text(encoding="utf-8").splitlines():
            if '"op"' in ln:
                try:
                    o = json.loads(ln)
                except ValueError:
                    continue
                gone |= set(o.get("ids") or []) if o.get("op") == "delete" else set()
                if o.get("op") == "clear":
                    gone |= {t["id"] for t in training_set() if not t["id"].startswith("card-")}
            elif gone and (m := re.search(r'"id": ?"([^"]+)"', ln)):
                gone.discard(m[1])          # written again: the delete was undone
    except OSError:
        return
    rows = training_set()
    if any(t["id"] in gone for t in rows):
        for t in rows:
            if t["id"] in gone:
                (root() / "set" / t["audio"]).unlink(missing_ok=True)
        save_json(root() / "set" / "takes.json", [t for t in rows if t["id"] not in gone])


def card_takes() -> list[dict]:
    d = root() / "cards"
    return [c for c in load_json(d / "cards.json", []) or [] if (d / c["audio"]).is_file()]


def all_cards(lang: str) -> list[dict]:
    """The speaking cards. A model learns the words a person keeps saying, once it has heard them about six times, and
    next to nothing from sentences about anything else (measured: docs/design/personal-model.md). So: the user's own Words first,
    each in six sentences with other words between, then things of their own to talk about, and a few plain sentences."""
    d = load_json(Path(__file__).parent / "personal_cards.json", {}) or {}
    lg = "zh" if lang.startswith("zh") else "en"
    own = (d.get("words") or {}).get(lg) or {}
    lines, mine = own.get("lines") or [], own_words()[:8]
    tag = {w: "w" + hashlib.sha256(w.encode()).hexdigest()[:10] for w in mine}
    cards = [{"id": f"{tag[w]}-{i}", "topic": own["topic"], "say": own["say"], "read": line.replace("{w}", w)}
             for i, line in enumerate(lines) for w in mine]
    rest = d.get(lg) or []
    return cards[:len(cards) // 2] + rest[:5] + cards[len(cards) // 2:] + rest[5:]


def words() -> list[str]:
    try:
        import dictation_vocab  # noqa: PLC0415
        return [t["term"] for t in dictation_vocab.load() if t.get("state", "active") == "active"][:64]
    except Exception:  # noqa: BLE001 — a training without the Words is still a training
        return []


def own_words() -> list[str]:
    """The Words the user put there (or their project did): not what Blurt ships with, not what it guessed from corrections."""
    try:
        import dictation_vocab  # noqa: PLC0415
        return [t["term"] for t in dictation_vocab.load() if t.get("source") in ("manual", "project")]
    except Exception:  # noqa: BLE001
        return []


# ------------------------------------------------------------------ the stock model a personal one is made from
def _transcribe():
    import transcribe  # noqa: PLC0415
    return transcribe


def base_model() -> dict:
    """Which stock model this Mac's personal one is made for: the Qwen3-ASR dictation runs on, else the one that fits."""
    t = _transcribe()
    d = t.dictation_models()
    mid = d["selected"] if d["selected"] in BASES else None
    if not mid:
        rows = {r["id"]: r for r in d["models"]}
        big = (d.get("plan") or {}).get("recognizer") == t.QWEN_MLX_17
        mid = next((m for m in ((t.QWEN_MLX_17,) if big else ()) + (t.QWEN_MLX,) if (rows.get(m) or {}).get("fits")), t.QWEN_MLX)
    m = t.entry(mid)
    return {"id": mid, "name": m["name"], "installed": t.model_path(m) is not None, "size_mb": m["size_mb"]}


def eligible(base: dict) -> dict:
    if not IS_MAC or platform.machine() != "arm64":
        return {"ok": False, "reason": "chip"}
    need = base["size_mb"] + 600 + (0 if base["installed"] else base["size_mb"])
    if shutil.disk_usage(blurt_home()).free < need * 1_000_000:
        return {"ok": False, "reason": "disk", "need_mb": need}
    return {"ok": True}


# ------------------------------------------------------------------ status
def models() -> list[dict]:
    cur = active()
    out = []
    for p in (root() / "models").glob("*/model.json"):
        m = load_json(p, None)
        if m:
            out.append({**m, "active": bool(cur and cur.get("id") == m["id"])})
    return sorted(out, key=lambda m: -m["created"])


def active() -> dict | None:
    """The personal model dictation runs on. Another speech model chosen in Settings since then: none."""
    d = (global_config().get("record") or {}).get("dictation") or {}
    p = d.get("personal_model")
    return p if isinstance(p, dict) and p.get("id") and d.get("asr_model") == p.get("base") else None


def set_dictation(**kw) -> None:
    """Writes these record.dictation keys (None: removes one) and leaves every other setting as it is."""
    path = blurt_home() / "config.json"
    with file_lock(path.parent / ".config.lock"):
        cfg, ok = read_global_config()
        if not ok:
            raise Fail("config.json can't be read", "config")
        d = cfg.setdefault("record", {}).setdefault("dictation", {})
        for k, v in kw.items():
            if v is None:
                d.pop(k, None)
            else:
                d[k] = v
        save_json(path, cfg)


def status(offline: bool = False) -> dict:
    base = base_model()
    forget_deleted()
    used = {t["id"] for t in training_set()}
    hist = history()
    new = [e for e in hist if e["id"] not in used]
    cards = [c for c in card_takes() if c["id"] not in used]
    minutes = lambda xs: round(sum(xs) / 60, 1)  # noqa: E731
    svc = None
    if not offline:
        try:
            svc = call("GET", "/v1/status", timeout=8)
            save_json(root() / "service.json", {"min_minutes": svc.get("min_minutes") or MIN_MINUTES})
        except Fail as e:
            svc = {"ok": False, "code": e.code}
    least = (load_json(root() / "service.json", {}) or {}).get("min_minutes", MIN_MINUTES)
    j = job()
    return {"ok": True, "eligible": eligible(base), "base": base, "service": svc, "min_minutes": least,
            "library": {"dictation_minutes": minutes(speech_seconds(e) for e in new), "dictations": len(new),
                        "card_minutes": minutes(c["seconds"] for c in cards), "cards": len(cards),
                        "set_minutes": minutes(t["seconds"] for t in training_set()), "set_mb": _size_mb(root() / "set"),
                        "words": words()},
            "job": public(j) if j else None, "models": models(), "active": active()}


def public(j: dict) -> dict:
    return {k: j.get(k) for k in ("id", "state", "created", "minutes", "takes", "base", "progress", "stage", "queue", "error",
                                  "review", "review_until", "result", "sent", "total", "email")}


def _size_mb(d: Path) -> float:
    return round(sum(p.stat().st_size for p in d.rglob("*") if p.is_file()) / 1e6, 1) if d.is_dir() else 0


def sources(days: int) -> dict:
    used = {t["id"] for t in training_set()}
    apps: dict[str, dict] = {}
    for e in history():
        if e["id"] in used:
            continue
        a = apps.setdefault(e.get("bundle") or e.get("app") or "", {"bundle": e.get("bundle"), "app": e.get("app") or "",
                                                                   "seconds": 0.0, "takes": []})
        s = speech_seconds(e)
        a["seconds"] += s
        a["takes"].append({"id": e["id"], "t": e["t"], "text": e.get("text") or e.get("raw") or "", "seconds": round(s, 1)})
    rows = sorted(apps.values(), key=lambda a: -a["seconds"])
    return {"ok": True, "apps": [{**a, "minutes": round(a.pop("seconds") / 60, 1)} for a in rows],
            "most_minutes": MAX_NEW_MINUTES}


# ------------------------------------------------------------------ the cards
def add_card(card: str, wav: Path, lang: str) -> dict:
    c = next((c for c in all_cards(lang) if c["id"] == card), None)
    if not c:
        raise Fail("no such card", "not_found")
    with wave.open(str(wav)) as w:
        sec = w.getnframes() / w.getframerate()
    d = private_dir(root() / "cards")
    with file_lock(d / ".lock"):
        rows = load_json(d / "cards.json", []) or []
        for old in [r for r in rows if r["card"] == card]:
            (d / old["audio"]).unlink(missing_ok=True)
        cid = f"card-{card}-{int(time.time())}"
        shutil.copyfile(wav, d / f"{cid}.wav")
        rows = [r for r in rows if r["card"] != card]
        rows.append({"id": cid, "card": card, "t": datetime.now().astimezone().isoformat(timespec="seconds"),
                     "audio": f"{cid}.wav", "seconds": round(sec, 1), "situation": c.get("say", ""), "read": c.get("read", "")})
        save_json(d / "cards.json", rows)
    return {"ok": True, "id": cid, "seconds": round(sec, 1)}


def delete_card(card: str) -> dict:
    d = root() / "cards"
    with file_lock(private_dir(d) / ".lock"):
        rows = load_json(d / "cards.json", []) or []
        for r in [r for r in rows if card in (r["card"], r["id"])]:
            (d / r["audio"]).unlink(missing_ok=True)
        save_json(d / "cards.json", [r for r in rows if card not in (r["card"], r["id"])])
    return {"ok": True}


# ------------------------------------------------------------------ start: choose, pack, seal
def _flac(wav: Path, out: Path) -> Path:
    import feedback  # noqa: PLC0415 — the same lossless conversion
    f = feedback.compress(wav, out)
    return f or Path(shutil.copy(wav, out / wav.name))


def start(o: dict) -> dict:
    """Freezes what the user chose: what is sent later is exactly this, whatever happens to the history meanwhile."""
    if job():
        raise Fail("a training is under way", "one_at_a_time")
    base = base_model()
    forget_deleted()
    if not (e := eligible(base))["ok"]:
        raise Fail("this Mac can't use it", e["reason"])
    want = set(o.get("takes") or [])
    new = []
    for h in sorted((h for h in history() if h["id"] in want), key=lambda h: h["t"], reverse=True):
        new.append({"id": h["id"], "t": h["t"], "wav": h["_wav"], "typed": h.get("text") or "", "seconds": speech_seconds(h),
                    "by": str(h.get("asr_model") or ""),
                    "pieces": [{"n": i, "start": p["start"], "end": p["end"], "text": p.get("asr_text") or p.get("raw") or ""}
                               for i, p in enumerate(h.get("pieces") or [])]})
    if o.get("cards", True):
        used = {t["id"] for t in training_set()}
        new += [{"id": c["id"], "t": c["t"], "wav": root() / "cards" / c["audio"], "typed": "", "seconds": c["seconds"],
                 "situation": c["situation"], "read": c["read"], "pieces": []} for c in card_takes() if c["id"] not in used]
    picked, total = [], 0.0
    for t in new:
        if total + t["seconds"] <= MAX_NEW_MINUTES * 60:
            picked.append(t)
            total += t["seconds"]
    fresh = total
    again = {t["id"].rsplit("-", 1)[0] for t in picked if t["id"].startswith("card-")}
    for t in sorted(training_set(), key=lambda t: t["t"], reverse=True):
        if t["id"].startswith("card-") and t["id"].rsplit("-", 1)[0] in again:
            continue            # the card was recorded again: its newer recording stands for it
        if total + t["seconds"] <= MAX_MINUTES * 60:
            picked.append({**t, "wav": root() / "set" / t["audio"], "typed": ""})
            total += t["seconds"]
    least = (load_json(root() / "service.json", {}) or {}).get("min_minutes", MIN_MINUTES)
    if total < least * 60 or fresh < MIN_NEW_SECONDS:
        raise Fail("not enough recordings yet", "too_little")
    d = job_dir()
    shutil.rmtree(d, ignore_errors=True)
    private_dir(d)
    (d / "a").mkdir()
    reply = secrets.token_bytes(32)
    (d / "reply.key").write_bytes(reply)
    os.chmod(d / "reply.key", 0o600)
    takes = []
    try:
        with tarfile.open(d / "bundle.tar", "w") as tar:
            for i, t in enumerate(picked):
                f = t["wav"] if t["wav"].suffix == ".flac" else _flac(t["wav"], d / "a")
                f = Path(shutil.copy(f, d / "a" / f"{i}{f.suffix}")) if f.parent != d / "a" else f.rename(d / "a" / f"{i}{f.suffix}")
                tar.add(f, f"a/{f.name}", filter=_plain)
                takes.append({**{k: t[k] for k in ("id", "t", "typed", "pieces", "situation", "read", "seconds", "by") if t.get(k)},
                              "audio": f"a/{f.name}"})
            man = {"schema": 1, "base": BASES[base["id"]], "words": words() if o.get("words", True) else [], "llm": bool(o.get("llm", True)),
                   "reply_key": reply.hex(), "takes": takes}
            raw = json.dumps(man, ensure_ascii=False).encode()
            info = tarfile.TarInfo("manifest.json")
            info.size = len(raw)
            tar.addfile(info, io.BytesIO(raw))
        import personal_seal  # noqa: PLC0415
        pub = bytes.fromhex(os.environ.get("BLURT_TRAIN_KEY") or WORKER_KEY)
        with open(d / "bundle.tar", "rb") as a, open(d / "bundle.sealed", "wb") as b:
            personal_seal.seal_to(pub, "bundle", a, b)
        (d / "bundle.tar").unlink()
        save_json(d / "takes.json", takes)
        j = save_job(True, state="sealed", created=time.time(), minutes=round(total / 60, 1), takes=len(takes), base=base["id"],
                     email=str(o.get("email") or ""), lang=str(o.get("lang") or ""), sent=0,
                     total=(d / "bundle.sealed").stat().st_size, sha256=_sha(d / "bundle.sealed"))
    except BaseException:
        shutil.rmtree(d, ignore_errors=True)
        raise
    return {"ok": True, "job": public(j)}


def _plain(t: tarfile.TarInfo) -> tarfile.TarInfo:
    t.uid = t.gid = 0           # nothing about this Mac's account goes along
    t.uname = t.gname = ""
    t.mtime = 0
    return t


def _sha(p: Path) -> str:
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()


# ------------------------------------------------------------------ refresh: whatever comes next
def refresh() -> dict:
    with file_lock(root() / ".refresh.lock", timeout=1):
        shutil.rmtree(root() / "job.done", ignore_errors=True)      # what a quit in the middle of finish() left
        j = job()
        if j and j["state"] in ("sealed", "uploading"):
            upload(j)
            j = job()
        if j and j.get("id") and j["state"] not in ("failed", "done"):
            follow(j)
    return status()


def upload(j: dict) -> None:
    """Sends the sealed bundle in parts; what arrived before a lost connection or a closed lid isn't sent again."""
    sealed = job_dir() / "bundle.sealed"
    if j.get("id"):     # all of it may have arrived, and only the answer got lost (a lid closed)
        try:
            r = call("GET", f"/v1/jobs/{j['id']}")["job"]
        except Fail as e:
            if e.code != "not_found":
                raise
        else:
            if r["state"] not in ("uploading", "expired"):
                save_job(state=r["state"], queue=r.get("queue"))
                sealed.unlink(missing_ok=True)
                return
    r = call("POST", "/v1/jobs", {"size": j["total"], "sha256": j["sha256"], "seconds": j["minutes"] * 60, "takes": j["takes"],
                                  "base": BASES[j["base"]], "consent": 1, "email": j["email"], "lang": j["lang"]})["job"]
    if not re.fullmatch(r"[A-Za-z0-9_-]{32}", str(r["id"])):
        raise Fail("not a job", "server")
    save_job(id=r["id"], state="uploading")
    if r["state"] != "uploading":
        return upload(job())
    have = set(r.get("have") or [])
    size = r["part_size"]
    with open(sealed, "rb") as f:
        for i in range(r["parts"]):
            if i not in have:
                f.seek(i * size)
                b = f.read(size)
                for k in range(4):
                    try:
                        call("PUT", f"/v1/jobs/{r['id']}/parts/{i}", b, {"X-Sha256": hashlib.sha256(b).hexdigest()}, timeout=300)
                        break
                    except Fail as e:
                        if k == 3 or e.code != "network":
                            raise
                        time.sleep(2 ** k)
            save_job(sent=min((i + 1) * size, j["total"]))
    r = call("POST", f"/v1/jobs/{r['id']}/uploaded", {}, timeout=120)["job"]
    save_job(state=r["state"], queue=r.get("queue"))
    sealed.unlink(missing_ok=True)


def room_for(mb: float) -> None:
    if shutil.disk_usage(blurt_home()).free < (mb + 300) * 1_000_000:
        raise Fail("not enough free space", "disk")


def follow(j: dict) -> None:
    try:
        r = call("GET", f"/v1/jobs/{j['id']}")["job"]
    except Fail as e:
        if e.code == "not_found":
            save_job(state="failed", error="expired")
            return
        raise
    d = job_dir()
    now = {k: r.get(k) for k in ("state", "stage", "progress", "queue", "error", "review", "review_until", "result")}
    if r["state"] == "review" and not (d / "review.json").exists():
        _fetch(f"/v1/jobs/{j['id']}/review", "review", d / "review.json")
    if r["state"] in ("ready", "no_gain"):
        if not (d / "result.tar").exists():
            if not r.get("available"):
                save_job(state="failed", error="expired")
                return
            room_for(150)
            _fetch(f"/v1/jobs/{j['id']}/model", "model", d / "result.tar", timeout=900)
        finish(j, r)
        return
    save_job(**now)


def _fetch(path: str, purpose: str, to: Path, timeout: float = 60) -> None:
    import personal_seal  # noqa: PLC0415
    tmp, raw = to.with_suffix(".sealed"), to.with_suffix(".part")
    call("GET", path, to=tmp, timeout=timeout)
    try:
        with open(tmp, "rb") as a, open(raw, "wb") as b:
            personal_seal.unseal((job_dir() / "reply.key").read_bytes(), purpose, a, b)
    except Exception:  # noqa: BLE001 — cut off, or not from the GPU machine
        raw.unlink(missing_ok=True)
        raise Fail("the file didn't arrive whole", "network") from None
    finally:
        tmp.unlink(missing_ok=True)
    raw.replace(to)


def finish(j: dict, r: dict) -> None:
    """The training is over: its labels and recordings join the training folder; a better model is put together here."""
    d = job_dir()
    mid = hashlib.sha256(j["id"].encode()).hexdigest()[:10]      # ours, not a name the service chose
    md = root() / "models" / mid
    private_dir(md)
    with tarfile.open(d / "result.tar") as tar:
        for m in tar:
            if m.isfile() and m.name in ("labels.json", "cases.json", "lora.safetensors") and m.size < 200 << 20:
                (md / m.name).write_bytes(tar.extractfile(m).read())
    takes = {t["id"]: t for t in load_json(d / "takes.json", []) or []}
    labels: dict[str, list] = {}
    for p in load_json(md / "labels.json", []) or []:
        labels.setdefault(p["take"], []).append({k: p[k] for k in ("n", "start", "end", "said", "lang") if k in p})
    s = private_dir(root() / "set")
    (s / "a").mkdir(exist_ok=True)
    rows = {t["id"]: t for t in training_set()}
    for i, ps in labels.items():
        t = takes.get(i)
        if not t:
            continue
        dst = s / "a" / (i + Path(t["audio"]).suffix)
        if not dst.exists():
            shutil.copy(d / t["audio"], dst)
        rows[i] = {"id": i, "t": t["t"], "audio": f"a/{dst.name}", "seconds": t.get("seconds") or 0, "pieces": ps}
    save_json(s / "takes.json", sorted(rows.values(), key=lambda t: t["t"]))
    (md / "labels.json").unlink(missing_ok=True)
    good = r["state"] == "ready" and (md / "lora.safetensors").exists()
    save_json(md / "model.json", {"id": mid, "job": j["id"], "created": time.time(), "base": j["base"], "state": r["state"],
                                  "minutes": j["minutes"], "takes": j["takes"], "result": r.get("result") or {}})
    if good:
        fold(mid)
    try:
        call("POST", f"/v1/jobs/{j['id']}/installed", {})     # the service's copy can go
    except Fail:
        pass                                                  # it goes by itself after 7 days
    shutil.rmtree(d.with_name("job.done"), ignore_errors=True)
    d.rename(d.with_name("job.done"))           # gone at once for everyone who looks, then its files
    shutil.rmtree(d.with_name("job.done"), ignore_errors=True)


# ------------------------------------------------------------------ the sentences to check
def review() -> dict:
    j = job()
    items = load_json(job_dir() / "review.json", None)
    if not j or j["state"] != "review" or items is None:
        raise Fail("nothing to check", "wrong_state")
    audio = {t["id"]: t["audio"] for t in load_json(job_dir() / "takes.json", []) or []}
    return {"ok": True, "items": [{"id": i["id"], "audio": str(job_dir() / audio[i["take"]]), "start": i["start"], "end": i["end"],
                                   "options": i["options"]} for i in items if i["take"] in audio]}


def answer(o: dict) -> dict:
    j = job()
    if not j or j["state"] != "review":
        raise Fail("nothing to check", "wrong_state")
    import personal_seal  # noqa: PLC0415
    out = io.BytesIO()
    raw = json.dumps([a for a in o.get("answers") or [] if isinstance(a, dict)], ensure_ascii=False).encode()
    personal_seal.seal((job_dir() / "reply.key").read_bytes(), "answers", io.BytesIO(raw), out)
    r = call("PUT", f"/v1/jobs/{j['id']}/answers", out.getvalue())["job"]
    (job_dir() / "review.json").unlink(missing_ok=True)
    return {"ok": True, "job": public(save_job(state=r["state"], queue=r.get("queue"), review=None))}


# ------------------------------------------------------------------ the model on this Mac
def folder(mid: str) -> Path:
    return MODELS_DIR / "asr" / f"personal-{mid}"


def fold(mid: str) -> None:
    """Puts the small file into a copy of the stock model: the same layers, names and size, so it runs as fast. Each 8-bit
    weight is opened, gets scale · B · A added and is packed again the same way."""
    t = _transcribe()
    if not t._has_package("mlx_qwen3_asr"):
        t._reexec_with(["mlx-qwen3-asr"])
    import mlx.core as mx  # noqa: PLC0415
    tmp = folder(mid).with_name(f".personal-{mid}.tmp")
    shutil.rmtree(tmp, ignore_errors=True)
    m = load_json(root() / "models" / mid / "model.json", None)
    stock = t.model_path(t.entry(m["base"])) if m else None
    if not stock:
        raise Fail("the stock model isn't on this Mac", "no_base")
    room_for((stock / "model.safetensors").stat().st_size / 1e6)
    lora, meta = mx.load(str(root() / "models" / mid / "lora.safetensors"), return_metadata=True)
    if meta.get("base") != BASES[m["base"]]:
        raise Fail("made for another model", "server")
    q = json.loads((stock / "config.json").read_text())["quantization"]
    bits, group, scale = int(q["bits"]), int(q["group_size"]), float(meta["scale"])
    w = mx.load(str(stock / "model.safetensors"))
    for n in sorted({k.rsplit(".", 1)[0] for k in lora}):
        delta = scale * (lora[n + ".lora_b"].astype(mx.float32) @ lora[n + ".lora_a"].astype(mx.float32))
        old = w[n + ".weight"]
        if n + ".scales" in w:
            full = mx.dequantize(old, w[n + ".scales"], w[n + ".biases"], group_size=group, bits=bits).astype(mx.float32)
            new, s, b = mx.quantize((full + delta).astype(mx.float16), group_size=group, bits=bits)
            w[n + ".scales"], w[n + ".biases"] = s.astype(w[n + ".scales"].dtype), b.astype(w[n + ".biases"].dtype)
        else:
            new = (old.astype(mx.float32) + delta).astype(old.dtype)
        if new.shape != old.shape:
            raise Fail("made for another model", "server")
        w[n + ".weight"] = new
        mx.eval(new)            # one layer at a time: an 8 GB Mac has no room for all of them opened at once
    try:
        tmp.mkdir(parents=True)
        mx.save_safetensors(str(tmp / "model.safetensors"), w, metadata={"format": "mlx"})
        for f in stock.iterdir():
            if f.is_file() and f.name != "model.safetensors" and not f.name.startswith("."):
                shutil.copy(f, tmp / f.name)
        save_json(tmp / DOWNLOAD_MANIFEST, [{"path": f.name, "size": f.stat().st_size} for f in sorted(tmp.iterdir())
                                            if f.name != DOWNLOAD_MANIFEST])
        shutil.rmtree(folder(mid), ignore_errors=True)
        tmp.rename(folder(mid))
    except (OSError, RuntimeError) as e:        # MLX says a full disk as a RuntimeError
        raise Fail(f"{type(e).__name__}", "disk") from None
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def use(mid: str | None) -> dict:
    """Dictate with this personal model, or (None) with the stock one. The model not in use is taken apart again: its
    small file stays, so going back takes seconds."""
    cfg = ((global_config().get("record") or {}).get("dictation") or {})
    cur = active()
    if mid is None:
        if cur:
            set_dictation(personal_model=None, asr_model=cur.get("before"))
        elif cfg.get("personal_model"):
            set_dictation(personal_model=None)      # the user chose another model meanwhile: that choice stands
        return {"ok": True, "active": None}
    m = load_json(root() / "models" / mid / "model.json", None) if _SAFE.fullmatch(mid) else None
    if not m or not (root() / "models" / mid / "lora.safetensors").exists():
        raise Fail("no such model", "not_found")
    if not (folder(mid) / DOWNLOAD_MANIFEST).exists():
        fold(mid)
    before = cur.get("before") if cur else cfg.get("asr_model")
    set_dictation(asr_model=m["base"], personal_model={"id": mid, "base": m["base"], "before": before})
    sweep_folded(keep=folder(mid))
    return {"ok": True, "active": mid}


def sweep_folded(keep: Path | None = None) -> None:
    """Folded models nobody uses, and what an interrupted fold left."""
    for p in [*(MODELS_DIR / "asr").glob("personal-*"), *(MODELS_DIR / "asr").glob(".personal-*.tmp")]:
        if p != keep:
            shutil.rmtree(p, ignore_errors=True)


def cases(mid: str) -> dict:
    if not _SAFE.fullmatch(mid):
        raise Fail("no such model", "not_found")
    audio = {t["id"]: str(root() / "set" / t["audio"]) for t in training_set()}
    return {"ok": True, "cases": [{**c, "audio": audio.get(c["take"])} for c in
                                  load_json(root() / "models" / mid / "cases.json", []) or []]}


def delete(i: str) -> dict:
    j = job()
    if j and i in ("job", j.get("id")):
        if j.get("id"):
            try:
                call("DELETE", f"/v1/jobs/{j['id']}")
            except Fail as e:
                if e.code != "not_found":
                    raise
        shutil.rmtree(job_dir(), ignore_errors=True)
        return {"ok": True}
    if not _SAFE.fullmatch(i) or not (root() / "models" / i).is_dir():
        raise Fail("no such model", "not_found")
    named = ((global_config().get("record") or {}).get("dictation") or {}).get("personal_model")
    if isinstance(named, dict) and named.get("id") == i:
        use(None)
    shutil.rmtree(folder(i), ignore_errors=True)
    shutil.rmtree(root() / "models" / i, ignore_errors=True)
    return {"ok": True}


def delete_all() -> dict:
    if (root() / "key").exists():       # no key: the service never heard of this Mac
        call("DELETE", "/v1/jobs")      # first: if it can't be reached, nothing here says "deleted" yet
    use(None)
    sweep_folded()
    shutil.rmtree(root(), ignore_errors=True)
    return {"ok": True}


def main() -> None:
    p = argparse.ArgumentParser(prog="personal_model.py", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("status").add_argument("--offline", action="store_true")
    sub.add_parser("sources").add_argument("--days", type=int, default=0)
    c = sub.add_parser("cards")
    c.add_argument("--lang", default="zh")
    c = sub.add_parser("add-card")
    c.add_argument("--card", required=True)
    c.add_argument("--wav", type=Path, required=True)
    c.add_argument("--lang", default="zh")
    for n in ("delete-card", "cases", "delete"):
        sub.add_parser(n).add_argument("id")
    c = sub.add_parser("use")
    c.add_argument("id", nargs="?")
    c.add_argument("--stock", action="store_true")
    for n in ("start", "refresh", "review", "answer", "delete-all"):
        sub.add_parser(n)
    a = p.parse_args()
    use_system_certs()
    try:
        body = json.loads(sys.stdin.read() or "{}") if a.cmd in ("start", "answer") else {}
        if a.cmd == "use" and not a.id and not a.stock:
            raise Fail("which model?", "usage")
        if a.cmd == "cards":
            done, used = {c["card"]: c for c in card_takes()}, {t["id"] for t in training_set()}
            emit({"ok": True, "cards": [{**c, **({"seconds": d["seconds"], "audio": str(root() / "cards" / d["audio"]),
                                                  "used": d["id"] in used} if (d := done.get(c["id"])) else {"seconds": None})}
                                        for c in all_cards(a.lang)]})
            return
        emit({"status": lambda: status(a.offline), "sources": lambda: sources(a.days), "start": lambda: start(body),
              "add-card": lambda: add_card(a.card, a.wav, a.lang), "delete-card": lambda: delete_card(a.id),
              "refresh": refresh, "review": review, "answer": lambda: answer(body), "cases": lambda: cases(a.id),
              "use": lambda: use(None if a.stock else a.id), "delete": lambda: delete(a.id), "delete-all": delete_all}[a.cmd]())
    except (Fail, _transcribe().Fail) as e:
        emit({"ok": False, "code": e.code, "error": str(e)})
        sys.exit(1)
    except OSError as e:
        if isinstance(e, TimeoutError):
            emit({"ok": False, "code": "busy", "error": "another refresh is running"})
        else:
            emit({"ok": False, "code": "disk" if e.errno == errno.ENOSPC else "failed", "error": type(e).__name__})
        sys.exit(1)


if __name__ == "__main__":
    main()
