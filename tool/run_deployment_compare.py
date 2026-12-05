"""在同一手机顺序运行前后对照 APK，结束后恢复正常摄像头 APP。"""

import json
from pathlib import Path
import subprocess
import time

root = Path(__file__).resolve().parents[1]
out = root / "diagnostics/deployment_fix"
adb = ["adb", "-s", "7H5HMZHMSKC6LB6H"]
package = "com.smoking.smoking_detector"


def run(*args):
    return subprocess.run(adb + list(args), capture_output=True, text=True,
                          check=True, timeout=90).stdout


def start():
    run("shell", "am", "force-stop", package)
    run("shell", "am", "start", "-W", "-a", "android.intent.action.MAIN",
        "-c", "android.intent.category.LAUNCHER", "-n", package + "/.MainActivity")
    return run("shell", "pidof", package).strip()


run("get-state")
results = {}
try:
    for stage in ["before", "after"]:
        print(f"安装并测试 {stage}", flush=True)
        run("install", "-r", str(out / f"compare-{stage}.apk"))
        pid = start()
        logs = ""
        for _ in range(25):
            time.sleep(2)
            logs = run("logcat", "-d", f"--pid={pid}", "-v", "brief", "-s", "flutter", "AndroidRuntime")
            if f"DEPLOY_DONE {stage}" in logs or "DEPLOY_ERROR" in logs:
                break
        (out / f"compare-{stage}-logcat.txt").write_text(logs)
        assert f"DEPLOY_DONE {stage}" in logs, f"{stage} 未完成，见日志"
        cases, boxes = [], []
        for line in logs.splitlines():
            if "DEPLOY_CASE " in line:
                cases.append(json.loads(line.split("DEPLOY_CASE ", 1)[1]))
            if "DEPLOY_BOX " in line:
                boxes.append(json.loads(line.split("DEPLOY_BOX ", 1)[1]))
        assert len(cases) == 3, cases
        results[stage] = {"cases": cases, "boxes": boxes}
        print(json.dumps(cases, ensure_ascii=False), flush=True)
        (out / "phone_image_comparison.json").write_text(json.dumps(results, ensure_ascii=False, indent=2))
finally:
    print("恢复最终摄像头 APP", flush=True)
    run("install", "-r", str(out / "app-fixed.apk"))
    print("最终 APP PID", start(), flush=True)
