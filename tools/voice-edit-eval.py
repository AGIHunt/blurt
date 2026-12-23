#!/usr/bin/env python3
"""Voice edit's cases (tests/fixtures/voice_edit.jsonl) against a real cloud model, through the app's own code
(voice_edit.edit: the prompt, the placing, the second try).

    BLURT_EVAL_KEY=… python3 tools/voice-edit-eval.py [--provider deepseek] [--model …] [--runs 2] [--only id,id] [--show]

The key comes from the environment only and is never printed. A run of all cases is about 100 requests a round.
"""
from __future__ import annotations

import argparse
import json
import os
import statistics
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "skills" / "blurt" / "scripts"))
import polish_cloud  # noqa: E402
import voice_edit  # noqa: E402


def judge(case: dict, r: dict) -> list[str]:
    v, exp = case["vars"], case["expect"]
    target = v["target_text"]
    out = r.get("result", target)
    f = []
    if exp.get("results") and out not in exp["results"]:
        f.append("not one of the expected texts")
    f += [f"missing {s!r}" for s in exp.get("contains", []) if s not in out]
    f += [f"missing {s!r}" for s in exp.get("contains_ci", []) if s.lower() not in out.lower()]
    f += [f"has {s!r}" for s in exp.get("absent", []) if s in out]
    f += [f"has {s!r}" for s in exp.get("absent_ci", []) if s.lower() in out.lower()]
    f += [f"none of {g!r}" for g in exp.get("any_of", []) if not any(s in out for s in g)]
    if not out.startswith(exp.get("keeps_prefix", "")) or not out.endswith(exp.get("keeps_suffix", "")):
        f.append("changed text outside the part the instruction names")
    if exp.get("shorter_than") and len(out) > exp["shorter_than"] * len(target):
        f.append("not shorter")
    # "shape" in the cases is what the model answered with; what counts here is whether it waits for a yes
    if exp.get("shape") == "rewrite" and r["kind"] != "rewrite":
        f.append("written without asking")
    f += [f"remember lacks {w!r}" for w in exp.get("remember", []) if w not in r["remember"]]
    if exp.get("remember_none") and r["remember"]:
        f.append(f"remembered {r['remember']!r}")
    return f


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--provider", default="deepseek")
    ap.add_argument("--model", default="")
    ap.add_argument("--runs", type=int, default=2)
    ap.add_argument("--only", default="")
    ap.add_argument("--show", action="store_true", help="print what a failed case became")
    a = ap.parse_args()
    key = os.environ.get("BLURT_EVAL_KEY")
    if not key:
        ap.error("set BLURT_EVAL_KEY")
    cloud = {"provider": a.provider, "model": a.model, "key": key}
    cases = [json.loads(x) for x in (ROOT / "tests/fixtures/voice_edit.jsonl").read_text("utf-8").splitlines()]
    if a.only:
        cases = [c for c in cases if c["id"] in a.only.split(",")]

    def one(c: dict) -> tuple[dict, list[str], dict]:
        v = c["vars"]
        words = v.get("words") or []
        req = {"target": v["target_text"], "kind": v["target_kind"], "instruction": v["instruction"], "cloud": cloud,
               "before": v.get("field_before"), "after": v.get("field_after"), "just_said": v.get("just_said"),
               "vocab": [{"term": w} for w in (words if isinstance(words, list) else [words])]}
        try:
            r = voice_edit.edit(req)
        except polish_cloud.CloudError as e:
            return c, [f"cloud error: {e.code}"], {}
        return c, judge(c, r), r

    with ThreadPoolExecutor(6) as ex:
        done = list(ex.map(one, [c for c in cases for _ in range(a.runs)]))
    bad: dict[str, list] = {}
    for c, f, r in done:
        if f:
            bad.setdefault(c["id"], []).append((f, r))
    for cid, rows in bad.items():
        print(f"{cid}  {len(rows)}/{a.runs} failed: {'; '.join(rows[0][0])}")
        if a.show:
            print("   →", json.dumps(rows[0][1].get("result"), ensure_ascii=False))
    ms = sorted(r["ms"] for _, _, r in done if r)
    print(f"{len(done) - sum(map(len, bad.values()))} / {len(done)} right")
    if ms:
        print(f"median {statistics.median(ms) / 1000:.2f} s · p90 {ms[int(len(ms) * .9)] / 1000:.2f} s · slowest {ms[-1] / 1000:.2f} s"
              f" · second tries {sum(r.get('tries', 0) > 1 for _, _, r in done)}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
