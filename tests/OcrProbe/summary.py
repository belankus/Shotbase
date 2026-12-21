"""Create an aggregate report without reproducing recognized text."""
import json
import statistics
from pathlib import Path

root = Path("artifacts/ocr-comparison")
engines = [json.loads((root/f"{name}.json").read_text(encoding="utf8"))
           for name in ("windows","paddle","paddle960")]
base = engines[0]
for engine in engines:
    assert [(r["case"],r["expected"]) for r in engine["rows"]] == [
        (r["case"],r["expected"]) for r in base["rows"]]
    print(engine["engine"], "repeats",engine["repeats"],"init ms",engine["initMs"],
          "peak MiB",engine["peakMiB"],"CPU %",engine["cpuPct"],"CER %",engine["cerPct"],
          "median of medians ms",round(statistics.median(r["p50"] for r in engine["rows"]),1),
          "CPU ms/image",round(1000*sum(r["cpuSeconds"] for r in engine["rows"])/
          (engine["repeats"]*len(engine["rows"])),1))
    if not all(r["stable"] for r in engine["rows"]):
        print("Warning: first and last OCR output differ")
print("| Input | Windows | Paddle | Paddle 960 |")
print("|---|---:|---:|---:|")
for cases in zip(*(e["rows"] for e in engines),strict=True):
    values = [f'{r["p50"]:.1f} / {r["p95"]:.1f} / {r["edits"]}' for r in cases]
    print("|",cases[0]["case"],"|"," | ".join(values),"|")
