"""Scores gramma-cli --bench results against the reference corrections.

Usage: python3 bench/score.py bench/grammar-set.jsonl results/*.jsonl

The score compares word-level edits with the best-fitting reference of each text.
F0.5 counts precision (no wrong changes) twice as much as recall (no missed errors).
"false" is the number of correct texts (the first reference equals the text) that the model changed.
"""
import json, re, sys, difflib, statistics

def tok(s): return re.findall(r"\w+(?:['’]\w+)*|[^\w\s]", s.replace("’", "'"))

def edits(src, dst):
    a, b = tok(src), tok(dst)
    m = difflib.SequenceMatcher(a=a, b=b, autojunk=False)
    return {(i1, i2, " ".join(b[j1:j2])) for op, i1, i2, j1, j2 in m.get_opcodes() if op != "equal"}

ref = [json.loads(l) for l in open(sys.argv[1])]
rows = []
for path in sys.argv[2:]:
    out = [json.loads(l) for l in open(path) if l.startswith("{")]
    tp = fp = fn = exact = false_alarm = clean = 0
    for r, o in zip(ref, out):
        e_hyp = edits(r["text"], o["corrected"])
        # With several references, score against the one that fits best.
        e_ref = max((edits(r["text"], x) for x in r["refs"]), key=lambda e: len(e & e_hyp) - len(e ^ e_hyp))
        tp += len(e_ref & e_hyp); fp += len(e_hyp - e_ref); fn += len(e_ref - e_hyp)
        exact += any(tok(o["corrected"]) == tok(x) for x in r["refs"])
        if r["text"] == r["refs"][0]:
            clean += 1; false_alarm += bool(e_hyp)
    p = tp / (tp + fp) if tp + fp else 0; rc = tp / (tp + fn) if tp + fn else 0
    f05 = 1.25 * p * rc / (0.25 * p + rc) if p + rc else 0
    ct = statistics.median(o["correctSeconds"] for o in out)
    tps = statistics.median(o["correctTokensPerSecond"] for o in out if o["correctTokensPerSecond"] > 0)
    et = [o["explainSeconds"] for o in out if o["reasons"]]
    rows.append((path.split("/")[-1].removesuffix(".jsonl"), f05, p, rc, exact, len(ref), false_alarm, clean, ct, tps, statistics.median(et) if et else 0))
print(f"{'model':34} {'F0.5':>5} {'prec':>5} {'rec':>5} {'exact':>7} {'false':>6} {'corr s':>6} {'tok/s':>6} {'expl s':>6}")
for n, f, p, r, ex, tot, fa, cl, ct, tps, et in sorted(rows, key=lambda x: -x[1]):
    print(f"{n:34} {f:5.2f} {p:5.2f} {r:5.2f} {ex:3}/{tot:<3} {fa:2}/{cl:<3} {ct:6.2f} {tps:6.0f} {et:6.2f}")
