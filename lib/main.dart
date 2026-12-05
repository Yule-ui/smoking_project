import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import 'home_page.dart';

void main() => runApp(const SmokingDetectorApp());

class SmokingDetectorApp extends StatelessWidget {
  const SmokingDetectorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: '无烟守护',
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: const Color(0xFF10151E),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFFF655F),
          brightness: Brightness.dark,
        ),
      ),
      home: HomePage(
        onStart: (context) => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const DetectionPage())),
      ),
    );
  }
}

class DetectionPage extends StatefulWidget {
  const DetectionPage({super.key});

  @override
  State<DetectionPage> createState() => _DetectionPageState();
}

class _DetectionPageState extends State<DetectionPage> {
  static const _audio = MethodChannel('smoking_detector/audio');
  final _controller = YOLOViewController();
  bool _reported = false;
  bool _frontCamera = false;
  double _zoom = 1.0;
  StreamSubscription<double>? _zoomSubscription;

  @override
  void initState() {
    super.initState();
    _zoomSubscription = _controller.zoomEvents.listen((zoom) {
      if (mounted) setState(() => _zoom = zoom);
    });
    // 在平台视图初始化前同步控制器，避免它用默认 IoU 覆盖组件参数。
    unawaited(
      _controller.setThresholds(confidenceThreshold: 0.25, iouThreshold: 0.7),
    );
  }

  @override
  void dispose() {
    unawaited(_audio.invokeMethod<void>('stop'));
    _zoomSubscription?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _playNotice() async {
    try {
      await _audio.invokeMethod<void>('play');
    } on PlatformException {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('语音播放失败，请重试')));
    }
  }

  Future<void> _switchCamera() async {
    await _controller.switchCamera();
    if (!mounted) return;
    setState(() {
      _frontCamera = !_frontCamera;
      _zoom = 1.0;
    });
    _reported = false;
  }

  Future<void> _setZoom(double zoom) async {
    setState(() => _zoom = zoom);
    await _controller.setZoomLevel(zoom);
  }

  // 只在安装验证构建中，首个结果后读取一次实际配置；无持续日志。
  void _checkOnce(List<YOLOResult> results) {
    if (_reported) return;
    _reported = true;
    const MethodChannel(
      'smoking_detector/diagnostics',
    ).invokeMapMethod<String, dynamic>('snapshot').then((data) {
      debugPrint(
        'DEPLOY_NATIVE ${jsonEncode({
          for (final key in ['ready', 'frontCamera', 'accelerator', 'analysisResolution', 'lastFrameRotationDegrees', 'modelSize', 'nativeConfidenceThreshold', 'nativeIouThreshold']) key: data?[key],
        })}',
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('实时吸烟检测'),
        actions: [
          IconButton(
            tooltip: '播放禁烟提醒',
            icon: const Icon(Icons.volume_up_rounded),
            onPressed: _playNotice,
          ),
          IconButton(
            tooltip: '切换前后摄像头',
            icon: const Icon(Icons.flip_camera_android),
            onPressed: _switchCamera,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              // 复用插件的摄像头、检测框、类别和置信度叠层。
              child: YOLOView(
                modelPath: 'assets/models/smoke_w8a32.tflite',
                controller: _controller,
                task: YOLOTask.detect,
                confidenceThreshold: 0.25,
                iouThreshold: 0.7,
                useGpu: true,
                onResult: const bool.fromEnvironment('DEPLOY_CHECK')
                    ? _checkOnce
                    : null,
              ),
            ),
            if (!_frontCamera)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    TextButton(
                      onPressed: () => _setZoom(0.6),
                      child: const Text('0.6×'),
                    ),
                    Expanded(
                      child: Slider(
                        min: 0.6,
                        max: 1.0,
                        divisions: 40,
                        value: _zoom.clamp(0.6, 1.0),
                        label: '${_zoom.toStringAsFixed(2)}×',
                        onChanged: _setZoom,
                      ),
                    ),
                    TextButton(
                      onPressed: () => _setZoom(1.0),
                      child: const Text('1×'),
                    ),
                    Text('${_zoom.toStringAsFixed(2)}×'),
                  ],
                ),
              ),
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                '手机本地推理 · 置信度 ≥ 25%\n'
                'Cigarette / Person / Smoke / Vape',
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
