"""解析完整诊断分片，汇总实际结果 FPS、推理耗时及资源占用。"""

import argparse
import base64
from datetime import datetime
import json
from pathlib import Path
import re
import statistics

parser = argparse.ArgumentParser()
parser.add_argument("directory")
args = parser.parse_args()
root = Path(args.directory)
rows = (root / "logcat.txt").read_text(errors="replace").splitlines()
events, fragments = [], {}
invalid = 0
for line in rows:
    if "SMOKE_DIAG_CHUNK " in line:
        match = re.search(r"SMOKE_DIAG_CHUNK ([a-zA-Z0-9_]+):(\d+):(\d+) (\S+)", line)
        if not match:
            invalid += 1
            continue
        ident = match[1]
        part, count = int(match[2]), int(match[3])
        fragments.setdefault(ident, {"count": count, "parts": {}})["parts"][part] = match[4]
    elif "SMOKE_DIAG " in line:
        try:
            events.append(json.loads(line.split("SMOKE_DIAG ", 1)[1]))
        except ValueError:
            invalid += 1
incomplete = 0
for fragment in fragments.values():
    count, parts = fragment["count"], fragment["parts"]
    if len(parts) != count:
        incomplete += 1
        continue
    try:
        events.append(json.loads(base64.b64decode("".join(parts[i] for i in range(1, count + 1)))))
    except ValueError:
        invalid += 1
events.sort(key=lambda event: event["timeUtc"])
(root / "events.jsonl").write_text("".join(json.dumps(e, ensure_ascii=False) + "\n" for e in events))
windows = [e for e in events if e.get("type") == "window" and not e.get("warmup")]
sessions = {}
for event in windows:
    # 旧诊断 APK 没有 sessionId；根据单调时钟起点识别不同 Dart 会话。
    origin = round(datetime.fromisoformat(event["timeUtc"].replace("Z", "+00:00")).timestamp() - event["elapsedMs"] / 1000)
    key = event.get("sessionId", str(origin))
    session = sessions.setdefault(key, {"windows": 0, "frames": 0, "intervalMs": 0, "zeroWindows": 0})
    session["windows"] += 1
    session["frames"] += event["samples"]
    session["intervalMs"] += event["intervalMs"]
    session["zeroWindows"] += int(event["samples"] == 0)

cpu = []
for line in (root / "cpu_top.txt").read_text(errors="replace").splitlines():
    cells = line.split()
    if len(cells) > 10 and cells[-1] == "com.smoking.smoking_detector":
        cpu.append(float(cells[8]))
# 丢弃 top 初始样本，后续样本使用约一秒的测量间隔。
cpu = cpu[1:]


def summary(values):
    if not values:
        return None
    values = sorted(values)
    return {"count": len(values), "mean": statistics.mean(values), "min": values[0],
            "max": values[-1], "p50": statistics.median(values),
            "p95": values[round((len(values) - 1) * .95)]}


def memory(name):
    text = (root / name).read_text()
    return {key: int(re.search(key + r":\s+(\d+)", text)[1])
            for key in ["TOTAL PSS", "TOTAL RSS", "TOTAL SWAP PSS"]}


classes = {}
for window in windows:
    for name, data in window.get("confidenceStats", {}).items():
        aggregate = classes.setdefault(name, {"observations": 0, "confidenceSum": 0,
                                             "min": data["min"], "max": data["max"]})
        aggregate["observations"] += data["count"]
        aggregate["confidenceSum"] += data["sum"]
        aggregate["min"] = min(aggregate["min"], data["min"])
        if data["max"] >= aggregate["max"]:
            aggregate["max"] = data["max"]
            aggregate["maxScoreBox"] = data["maxScoreBox"]
for value in classes.values():
    value["mean"] = value["confidenceSum"] / value["observations"]

frames = sum(w["samples"] for w in windows)
seconds = sum(w["intervalMs"] for w in windows) / 1000
timings = {}
for key in ["preMs", "inferenceMs", "postMs"]:
    valid = [w for w in windows if w["samples"] and w["timings"][key]]
    if valid:
        timings[key] = {
            "frameWeightedMean": sum(w["timings"][key]["mean"] * w["samples"] for w in valid) / sum(w["samples"] for w in valid),
            "min": min(w["timings"][key]["min"] for w in valid),
            "max": max(w["timings"][key]["max"] for w in valid),
            "oneSecondWindowMeans": summary([w["timings"][key]["mean"] for w in valid]),
        }
info = json.loads((root / "session.json").read_text())
result = {
    "source": str(root), "session": info,
    "logIntegrity": {"events": len(events), "invalid": invalid, "incompleteFragments": incomplete},
    "dartSessions": sessions,
    "performanceValidAsSingleSession": len(sessions) <= 1,
    "windows": len(windows), "frames": frames, "observedSeconds": seconds,
    "resultFps": frames / seconds if seconds else None,
    "oneSecondFps": summary([w["observedResultFps"] for w in windows]),
    "zeroResultWindows": sum(w["samples"] == 0 for w in windows),
    "cpuPercentOneCore100": summary(cpu),
    "cpuPercentAllCores": statistics.mean(cpu) / int(info["cpu_count"]) if cpu else None,
    "memoryStartKB": memory("memory_start.txt"), "memoryEndKB": memory("memory_end.txt"),
    "timingsMs": timings, "classes": classes,
    "nativeSnapshots": [e for e in events if e["type"] == "native"],
    "errors": [e for e in events if e["type"] in ("model_error", "diagnostic_error")],
}
(root / "summary.json").write_text(json.dumps(result, ensure_ascii=False, indent=2))
compact = {k: v for k, v in result.items() if k != "nativeSnapshots"}
compact["lastNativeSnapshot"] = result["nativeSnapshots"][-1:] or None
print(json.dumps(compact, ensure_ascii=False, indent=2))
