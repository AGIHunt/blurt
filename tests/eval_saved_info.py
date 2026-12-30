"""Saved info: insert vs keep on tests/fixtures/saved_info_cases.jsonl with the local polish model (docs/design/dictation.md
§Saved info). Not a pytest test (it needs the model):
  cd skills/blurt/scripts && uv run -q --with mlx-lm==0.32.2 python ../../../tests/eval_saved_info.py
Prints each case's margin and the wrong-insert / miss counts."""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "skills" / "blurt" / "scripts"))
import polish  # noqa: E402

cases = [json.loads(l) for l in (ROOT / "tests" / "fixtures" / "saved_info_cases.jsonl").read_text().splitlines() if l.strip()]
eng = polish.Engine()
got, margins = [], []
for k in range(0, len(cases), 8):
    r = eng.saved(cases[k:k + 8])
    got += r["insert"]
    margins += r.get("margin", [0.0] * len(r["insert"]))
wrong = miss = 0
for c, g, m in zip(cases, got, margins):
    want = c["want"] == "insert"
    wrong += g and not want
    miss += want and not g
    flag = "" if g == want else ("WRONG-INSERT" if g else "miss")
    print(f"{m:6.2f} {'insert' if g else 'keep  '} {flag:12} {c['before']}【{c['name']}】{c['after']}")
print(json.dumps({"n": len(cases), "wrong_insert": wrong, "miss": miss}))
