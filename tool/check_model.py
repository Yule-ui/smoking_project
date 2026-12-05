"""在 conda smoking 环境检查模型结构，并执行一次 CPU 推理。"""

import json
from pathlib import Path
from time import perf_counter
from zipfile import ZipFile

import numpy as np
from ai_edge_litert.interpreter import Interpreter

root = Path(__file__).resolve().parents[1]
source = root / "models/smoke_w8a32.tflite"
asset = root / "assets/models/smoke_w8a32.tflite"
assert source.read_bytes() == asset.read_bytes(), "打包模型与原始模型不一致"
assert source.read_bytes()[4:8] == b"TFL3", "不是 TFLite 模型"

with ZipFile(source) as archive:
    metadata = json.loads(archive.read("metadata.json"))
assert metadata["task"] == "detect", "需要目标检测模型"
assert metadata["batch"] == 1
assert metadata["args"]["quantize"] == "w8a32"
assert list(metadata["names"].values()) == ["Cigarette", "Person", "Smoke", "Vape"]

model = Interpreter(model_path=str(asset), num_threads=4)
model.allocate_tensors()
inputs = model.get_input_details()
outputs = model.get_output_details()
assert len(inputs) == len(outputs) == 1
assert inputs[0]["shape"].tolist() == [1, 3, 640, 640]
assert outputs[0]["shape"].tolist() == [1, 8, 8400]
assert inputs[0]["dtype"] == outputs[0]["dtype"] == np.float32
# 官方插件通过签名中的 args_0 识别 LiteRT 导出的 NCHW 输入。
signatures = model.get_signature_list()
assert any("args_0" in item["inputs"] for item in signatures.values())

model.set_tensor(inputs[0]["index"], np.zeros(inputs[0]["shape"], np.float32))
started = perf_counter()
model.invoke()
assert np.isfinite(model.get_tensor(outputs[0]["index"])).all()
print(f"模型检查通过，CPU 单次推理 {(perf_counter() - started) * 1000:.1f} ms（电脑端）")
print("输入 [1,3,640,640]，输出 [1,8,8400]，类别：", metadata["names"])
