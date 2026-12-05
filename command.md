1:电脑本地推理
cd desktop/smoking_project
conda activate somking
yolo predict \
  model=models/smoke_w8a32.tflite \
  task=detect \
  source=0 \
  device=cpu \
  conf=0.4 \
  show=True \
  save=False