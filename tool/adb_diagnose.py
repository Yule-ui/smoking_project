"""采集当前 APP 的实时日志、CPU、内存和 CameraService 状态。"""

import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import subprocess
import time

parser = argparse.ArgumentParser()
parser.add_argument("--serial", required=True)
parser.add_argument("--out", required=True)
parser.add_argument("--seconds", type=int, default=45)
args = parser.parse_args()
out = Path(args.out)
out.mkdir(parents=True, exist_ok=True)
package = "com.smoking.smoking_detector"
adb = ["adb", "-s", args.serial]


def run(*command):
    return subprocess.run(adb + list(command), capture_output=True, timeout=30)


def save(name, *command):
    result = run(*command)
    (out / name).write_bytes(result.stdout + result.stderr)
    return result.stdout.decode(errors="replace")


pid = run("shell", "pidof", package).stdout.decode().strip()
if not pid or " " in pid:
    raise SystemExit("需要 APP 正在运行，且只有一个主进程")
props = ["ro.product.model", "ro.build.version.release", "ro.build.version.sdk",
         "ro.soc.model", "ro.product.cpu.abi"]
info = {key: run("shell", "getprop", key).stdout.decode().strip() for key in props}
info.update(pid=pid, package=package, seconds=args.seconds,
            started_utc=datetime.now(timezone.utc).isoformat(),
            cpu_count=run("shell", "getconf", "_NPROCESSORS_ONLN").stdout.decode().strip())
(out / "session.json").write_text(json.dumps(info, indent=2, ensure_ascii=False))
save("memory_start.txt", "shell", "dumpsys", "meminfo", package)
save("camera_start.txt", "shell", "dumpsys", "media.camera")
save("battery_start.txt", "shell", "dumpsys", "battery")
save("thermal_start.txt", "shell", "dumpsys", "thermalservice")

print(f"采样 {args.seconds} 秒，PID={pid}，输出 {out}", flush=True)
with (out / "logcat.txt").open("wb") as logs, (out / "cpu_top.txt").open("wb") as cpu:
    streams = [
        subprocess.Popen(adb + ["logcat", f"--pid={pid}", "-v", "epoch", "-T", "1"],
                         stdout=logs, stderr=subprocess.STDOUT),
        subprocess.Popen(adb + ["shell", "top", "-b", "-d", "1", "-p", pid],
                         stdout=cpu, stderr=subprocess.STDOUT),
    ]
    try:
        time.sleep(args.seconds)
    finally:
        for process in streams:
            process.terminate()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()

save("memory_end.txt", "shell", "dumpsys", "meminfo", package)
save("camera_end.txt", "shell", "dumpsys", "media.camera")
save("battery_end.txt", "shell", "dumpsys", "battery")
save("thermal_end.txt", "shell", "dumpsys", "thermalservice")
save("activity_end.txt", "shell", "dumpsys", "activity", "activities")
end_pid = run("shell", "pidof", package).stdout.decode().strip()
(out / "process_end.json").write_text(json.dumps({"start_pid": pid, "end_pid": end_pid}))
print(f"采样完成，结束 PID={end_pid}", flush=True)
