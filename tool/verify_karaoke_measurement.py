"""Independently gate real-stage receipts, including slow frame/IPC lateness.

The build-time estimate bounds early submission. The native counter read after
the post-frame message bounds late submission (Original rate, same generation).
Their maximum is conservative and works with older rows without paint duration.
This does not measure raster completion, physical pixels, or audible latency.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("report", type=Path)
parser.add_argument("--output", type=Path, required=True)
args = parser.parse_args()
raw = args.report.read_bytes()
report = json.loads(raw)
rows = report["samples"]
assert report["sourcePositionMs"] >= 1_200_000, "Missing twenty-minute runtime"
assert len(rows) >= 2000, "Insufficient actual frame samples"
upper = []
signed = []
receipt_signed = []
cue_times = []
for row in rows:
    assert row["generation"] == row["nativeGeneration"] == report["generation"]
    assert row["nativeStatus"] == "playing" and row["nativeAdvancing"]
    cue = row["cueTimeMs"]
    estimate = row.get("submissionSourcePositionMs", row["sourcePositionMs"])
    mapped = max(abs(estimate - cue), abs(row["sourcePositionMs"] - cue)) + row["anchorUncertaintyMs"] + row["frameClockUncertaintyMs"]
    late = max(0, row["nativePositionMs"] - cue)
    upper.append(max(mapped, late))
    signed.append(estimate - cue)
    receipt_signed.append(row["nativePositionMs"] - cue)
    cue_times.append(cue)
upper.sort()
p95 = upper[int(len(upper) * .95)]
expected = report["sourcePositionMs"] // 500 - 2  # generated cue0/500/1000 excluded
coverage = len(set(cue_times)) / expected
batch = 200
mean = lambda values: sum(values) / len(values)
source_change = mean(signed[-batch:]) - mean(signed[:batch])
receipt_change = mean(receipt_signed[-batch:]) - mean(receipt_signed[:batch])
assert coverage >= .95, "Missing cue coverage"
assert len(set(cue_times)) == len(cue_times), "Repeated/backwards cue paints"
assert p95 <= 100, f"Joint source/frame error bound p95 {p95} ms exceeds100 ms"
assert abs(source_change) <= 50, "Accumulating mapped-source drift"
assert abs(receipt_change) <= 50, "Growing post-frame receipt lateness"
result = {
    "passed": True,
    "verifiedAtUtc": datetime.now(timezone.utc).isoformat(),
    "input": str(args.report),
    "inputSha256": hashlib.sha256(raw).hexdigest(),
    "metric": "max(mapped source/submission absolute error plus clock bounds, later native receipt lateness)",
    "p95ErrorUpperMs": p95,
    "maxErrorUpperMs": upper[-1],
    "samples": len(rows),
    "cueCoverage": coverage,
    "duplicateCuePaints": len(cue_times) - len(set(cue_times)),
    "firstLast200SourceMeanChangeMs": source_change,
    "firstLast200NativeReceiptMeanChangeMs": receipt_change,
    "physicalDisplayOrSpeakerQualification": False,
}
args.output.write_text(json.dumps(result, indent=2), encoding="utf-8")
print(json.dumps(result, indent=2))
