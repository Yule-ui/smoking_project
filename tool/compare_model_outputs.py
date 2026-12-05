"""用固定图片和完全相同的输入张量，对照 PT 与 TFLite 的 CPU 输出。"""

import argparse
import json
from pathlib import Path

import cv2
import numpy as np
import torch
from ai_edge_litert.interpreter import Interpreter
from ultralytics import YOLO
from ultralytics.utils.nms import non_max_suppression

parser = argparse.ArgumentParser()
parser.add_argument("--image", required=True)
parser.add_argument("--crop", help="可选显示区 ROI：left,top,right,bottom")
parser.add_argument("--out", required=True)
args = parser.parse_args()
image = cv2.imread(args.image)
if args.crop:
    left, top, right, bottom = map(int, args.crop.split(","))
    image = image[top:bottom, left:right]
rgb = cv2.cvtColor(image, cv2.COLOR_BGR2RGB)
h, w = rgb.shape[:2]
gain = min(640 / w, 640 / h)
rw, rh = round(w * gain), round(h * gain)
left, top = round((640 - rw) / 2 - 0.1), round((640 - rh) / 2 - 0.1)
scaled = cv2.resize(rgb, (rw, rh), interpolation=cv2.INTER_LINEAR)

pt = YOLO("models/smoke.pt")
model = pt.model.float().eval()
runtime = Interpreter(model_path="models/smoke_w8a32.tflite", num_threads=4)
runtime.allocate_tensors()
input_info = runtime.get_input_details()[0]
output_info = runtime.get_output_details()[0]
names = pt.names
report = {
    "image": args.image,
    "crop": args.crop,
    "sourceSize": [w, h],
    "limitation": "截图 ROI 含检测叠层、且经过预览裁剪；不是同步原始分析帧，仅用于固定输入数值对照",
    "checkpointValidationMetrics": pt.ckpt.get("train_metrics"),
    "trainArgs": {k: pt.ckpt.get("train_args", {}).get(k) for k in ["model", "imgsz", "epochs", "data"]},
    "cases": [],
}


def boxes(output, normalized=False):
    output = output.copy()
    if normalized:
        output[:, :4] *= 640
    result = non_max_suppression(torch.from_numpy(output), conf_thres=0.25,
                                 iou_thres=0.5, nc=4)[0].numpy()
    return [{"class": names[int(row[5])], "confidence": float(row[4]),
             "xyxy": row[:4].tolist()} for row in result]


for padding in [0, 114]:
    canvas = np.full((640, 640, 3), padding, np.uint8)
    canvas[top:top + rh, left:left + rw] = scaled
    x = np.ascontiguousarray(canvas.transpose(2, 0, 1)[None], dtype=np.float32) / 255
    with torch.inference_mode():
        raw_pt = model(torch.from_numpy(x))
        raw_pt = (raw_pt[0] if isinstance(raw_pt, tuple) else raw_pt).cpu().numpy()
    runtime.set_tensor(input_info["index"], x)
    runtime.invoke()
    raw_lite = runtime.get_tensor(output_info["index"])
    assert raw_pt.shape == raw_lite.shape == (1, 8, 8400)
    report["cases"].append({
        "padding": padding,
        "ptMaxClassScores": raw_pt[0, 4:].max(axis=1).tolist(),
        "tfliteMaxClassScores": raw_lite[0, 4:].max(axis=1).tolist(),
        "classScoreMAE": float(np.abs(raw_pt[:, 4:] - raw_lite[:, 4:]).mean()),
        "classScoreMaxAbsError": float(np.abs(raw_pt[:, 4:] - raw_lite[:, 4:]).max()),
        "ptDetections": boxes(raw_pt),
        "tfliteCoordinateUnits": "模型原始输出为归一化 xywh；此处已换算为 640 像素坐标",
        "tfliteDetections": boxes(raw_lite, normalized=True),
    })
Path(args.out).write_text(json.dumps(report, ensure_ascii=False, indent=2))
print(json.dumps(report, ensure_ascii=False, indent=2))
