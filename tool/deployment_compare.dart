// 临时实机同图对照入口；最终 APP 不使用此入口或对照图片。
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ultralytics_yolo/ultralytics_yolo.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const MaterialApp(
      home: Scaffold(body: Center(child: Text('部署同图对照测试'))),
    ),
  );
  const stage = String.fromEnvironment('DEPLOY_STAGE', defaultValue: 'before');
  final iou = stage == 'before' ? 0.5 : 0.7;
  final model = YOLO(
    modelPath: 'assets/models/smoke_w8a32.tflite',
    task: YOLOTask.detect,
    useGpu: true,
  );
  try {
    await model.loadModel();
    for (final name in ['person', 'crowd', 'background']) {
      final data = await rootBundle.load(
        'diagnostics/deployment_fix/fixtures/$name.png',
      );
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      // 预热一次，再用相同字节推理，避免把首次初始化耗时当作稳态耗时。
      await model.predict(bytes, confidenceThreshold: 0.25, iouThreshold: iou);
      final result = await model.predict(
        bytes,
        confidenceThreshold: 0.25,
        iouThreshold: iou,
      );
      final boxes = result['boxes'] as List? ?? const [];
      debugPrint(
        'DEPLOY_CASE ${jsonEncode({'stage': stage, 'image': name, 'conf': 0.25, 'iou': iou, 'count': boxes.length, 'accelerator': result['accelerator'], 'inferenceMs': result['inferenceMs']})}',
      );
      for (var i = 0; i < boxes.length; i++) {
        final box = boxes[i] as Map;
        debugPrint(
          'DEPLOY_BOX ${jsonEncode({
            'stage': stage,
            'image': name,
            'index': i,
            'class': box['class'],
            'confidence': box['confidence'],
            'xyxyNormalized': [
              for (final k in ['x1_norm', 'y1_norm', 'x2_norm', 'y2_norm']) box[k],
            ],
          })}',
        );
      }
    }
    await model.dispose();
    debugPrint('DEPLOY_DONE $stage');
  } catch (error) {
    debugPrint('DEPLOY_ERROR $stage $error');
  }
}
