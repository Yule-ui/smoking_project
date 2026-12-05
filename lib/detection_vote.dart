// 只统计完成推理的结果帧；一个帧中出现多个香烟框仍只命中一次。
class DetectionBatch {
  final int firstFrame;
  final int lastFrame;
  final int hits;
  const DetectionBatch(this.firstFrame, this.lastFrame, this.hits);
  bool get shouldTrigger => hits >= 5;
}

class DetectionVote {
  int frames = 0;
  int hits = 0;
  int? _lastFrame;
  int? _firstFrame;

  void reset() {
    frames = 0;
    hits = 0;
    _lastFrame = null;
    _firstFrame = null;
  }

  DetectionBatch? add(int frame, bool hit) {
    if (frame == _lastFrame) return null;
    if (_lastFrame != null && frame < _lastFrame!) reset();
    _firstFrame ??= frame;
    _lastFrame = frame;
    frames++;
    if (hit) hits++;
    if (frames < 10) return null;
    final batch = DetectionBatch(_firstFrame!, frame, hits);
    frames = 0;
    hits = 0;
    _firstFrame = null;
    return batch;
  }
}
