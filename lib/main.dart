import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import 'home_page.dart';
import 'clothing_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(const SmokingDetectorApp());
}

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
        onStart: (context) async {
          // 先切换方向，再创建相机，使预览与检测框使用相同的横屏坐标。
          await SystemChrome.setPreferredOrientations([
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ]);
          if (!context.mounted) return;
          await Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const DetectionPage()),
          );
          await SystemChrome.setPreferredOrientations([
            DeviceOrientation.portraitUp,
          ]);
        },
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
  static const _display = MethodChannel('smoking_detector/display');
  final _controller = YOLOViewController();
  bool _reported = false;
  bool _frontCamera = false;
  double _zoom = 1.0;
  double _confidence = 0.25;
  bool _capturing = false;
  StreamSubscription<double>? _zoomSubscription;

  @override
  void initState() {
    super.initState();
    unawaited(_display.invokeMethod<void>('fullscreen', true));
    _zoomSubscription = _controller.zoomEvents.listen((zoom) {
      if (mounted) setState(() => _zoom = zoom);
    });
    // 在平台视图初始化前同步控制器，避免它用默认 IoU 覆盖组件参数。
    unawaited(
      _controller.setThresholds(
        confidenceThreshold: _confidence,
        iouThreshold: 0.7,
      ),
    );
  }

  @override
  void dispose() {
    unawaited(_audio.invokeMethod<void>('stop'));
    unawaited(_display.invokeMethod<void>('fullscreen', false));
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

  Future<void> _captureClothing() async {
    if (_capturing) return;
    setState(() => _capturing = true);
    try {
      await _audio.invokeMethod<void>('stop');
      final photo = await _controller
          .capturePhoto(withOverlays: false)
          .timeout(const Duration(seconds: 12));
      if (!mounted) return;
      if (photo == null || photo.isEmpty) {
        throw StateError('未取得相机图片');
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => ClothingPage(photo: photo)),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('取图失败，请等待相机就绪后重试')));
      }
    } finally {
      if (mounted) {
        setState(() => _capturing = false);
        await _display.invokeMethod<void>('fullscreen', true);
      }
    }
  }

  Future<void> _apiSettings() async {
    await showDeepSeekSettings(context);
    if (mounted) await _display.invokeMethod<void>('fullscreen', true);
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
          for (final key in ['ready', 'frontCamera', 'accelerator', 'analysisResolution', 'lastFrameRotationDegrees', 'displayRotation', 'viewSize', 'modelSize', 'outputDims', 'classNames', 'nativeConfidenceThreshold', 'nativeIouThreshold']) key: data?[key],
        })}',
      );
    });
  }

  Future<double?> _inputNumber({
    required String title,
    required String label,
    required String suffix,
    required String initial,
    required double minimum,
    required double maximum,
  }) async {
    final input = TextEditingController(text: initial);
    final value = await showDialog<double>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 240,
          child: TextField(
            controller: input,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: label, suffixText: suffix),
            onSubmitted: (text) {
              final zoom = double.tryParse(text);
              if (zoom != null && zoom.isFinite) {
                Navigator.pop(context, zoom.clamp(minimum, maximum));
              }
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              final zoom = double.tryParse(input.text);
              if (zoom != null && zoom.isFinite) {
                Navigator.pop(context, zoom.clamp(minimum, maximum));
              }
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
    // 等弹窗退出动画完成后释放输入框控制器。
    await Future<void>.delayed(const Duration(milliseconds: 250));
    input.dispose();
    if (!mounted) return null;
    await _display.invokeMethod<void>('fullscreen', true);
    return value;
  }

  Future<void> _editZoom() async {
    final minimum = _frontCamera ? 1.0 : 0.6;
    final maximum = _frontCamera ? 4.0 : 20.0;
    final value = await _inputNumber(
      title: '设置倍率',
      label: '倍率（$minimum×～${maximum.toInt()}×）',
      suffix: '×',
      initial: _zoom.toStringAsFixed(2),
      minimum: minimum,
      maximum: maximum,
    );
    if (value != null && mounted) await _setZoom(value);
  }

  Future<void> _editConfidence() async {
    final value = await _inputNumber(
      title: '设置置信度',
      label: '置信度（1～99%）',
      suffix: '%',
      initial: (_confidence * 100).toStringAsFixed(0),
      minimum: 1,
      maximum: 99,
    );
    if (value == null || !mounted) return;
    await _controller.setThresholds(
      confidenceThreshold: value / 100,
      iouThreshold: 0.7,
    );
    if (!mounted) return;
    setState(() => _confidence = value / 100);
    if (const bool.fromEnvironment('DEPLOY_CHECK')) {
      _reported = false;
      _checkOnce(const []);
    }
  }

  Widget _compactButton({
    required String tooltip,
    required Widget child,
    required VoidCallback onPressed,
  }) => Material(
    color: const Color(0x88000000),
    borderRadius: BorderRadius.circular(18),
    child: InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onPressed,
      child: Tooltip(
        message: tooltip,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: child,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          YOLOView(
            modelPath: 'assets/models/ours_1_w8a32.tflite',
            controller: _controller,
            task: YOLOTask.detect,
            confidenceThreshold: _confidence,
            iouThreshold: 0.7,
            useGpu: true,
            onResult: const bool.fromEnvironment('DEPLOY_CHECK')
                ? _checkOnce
                : null,
          ),
          // 仅按钮避让刘海；预览铺满屏幕，不再为工具栏预留空间。
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Align(
                alignment: Alignment.topLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _compactButton(
                      tooltip: '返回首页',
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Icon(Icons.arrow_back, size: 20),
                    ),
                    const SizedBox(width: 6),
                    _compactButton(
                      tooltip: '设置倍率',
                      onPressed: _editZoom,
                      child: Text(
                        '${_zoom.toStringAsFixed(2)}×',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    const SizedBox(width: 6),
                    _compactButton(
                      tooltip: '设置置信度',
                      onPressed: _editConfidence,
                      child: Text(
                        '置信度 ${(_confidence * 100).toStringAsFixed(0)}%',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    const SizedBox(width: 6),
                    _compactButton(
                      tooltip: '播放禁烟提醒',
                      onPressed: _playNotice,
                      child: const Icon(Icons.volume_up_rounded, size: 20),
                    ),
                    const SizedBox(width: 6),
                    _compactButton(
                      tooltip: '切换前后摄像头',
                      onPressed: _switchCamera,
                      child: const Icon(Icons.flip_camera_android, size: 20),
                    ),
                    const SizedBox(width: 6),
                    _compactButton(
                      tooltip: '着装取图',
                      onPressed: _captureClothing,
                      child: _capturing
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.add_a_photo_outlined, size: 20),
                    ),
                    const SizedBox(width: 6),
                    _compactButton(
                      tooltip: 'API 设置',
                      onPressed: _apiSettings,
                      child: const Icon(Icons.settings_outlined, size: 20),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
