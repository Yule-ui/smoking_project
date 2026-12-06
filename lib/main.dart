import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ultralytics_yolo/ultralytics_yolo.dart';

import 'home_page.dart';
import 'clothing_page.dart';
import 'clothing_service.dart';
import 'detection_vote.dart';
import 'smoke_signal.dart';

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

class _DetectionPageState extends State<DetectionPage>
    with WidgetsBindingObserver {
  static const _audio = MethodChannel('smoking_detector/audio');
  static const _display = MethodChannel('smoking_detector/display');
  static const _vlm = MethodChannel('smoking_detector/vlm');
  final _controller = YOLOViewController();
  final _vote = DetectionVote();
  final _autoService = ClothingService();
  final _smokeService = SmokeService();
  final _smokeGate = SmokeGate();
  Timer? _smokeTimer;
  int? _smokePollEpoch;
  String _smokeError = '';
  bool _autoEnabled = false;
  bool _autoBusy = false;
  int _autoEpoch = 0;
  String _autoStatus = '';
  String _autoLastText = '';
  DateTime? _cooldownUntil;
  Timer? _cooldownTimer;
  bool _reported = false;
  bool _frontCamera = false;
  double _zoom = 1.0;
  double _confidence = 0.25;
  bool _capturing = false;
  StreamSubscription<double>? _zoomSubscription;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
    WidgetsBinding.instance.removeObserver(this);
    _stopAuto(refresh: false);
    unawaited(_audio.invokeMethod<void>('stop'));
    unawaited(_display.invokeMethod<void>('fullscreen', false));
    _zoomSubscription?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _playNotice() async {
    _stopAuto();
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
    _stopAuto();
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
    _stopAuto();
    await showDeepSeekSettings(context);
    if (mounted) await _display.invokeMethod<void>('fullscreen', true);
  }

  Future<void> _switchCamera() async {
    _stopAuto();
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
    _stopAuto();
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

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _stopAuto();
  }

  void _autoLog(String message) {
    if (const bool.fromEnvironment('DEPLOY_CHECK')) {
      debugPrint('AUTO_WARNING $message');
    }
  }

  bool _currentAuto(int epoch) =>
      mounted &&
      _autoEnabled &&
      _autoEpoch == epoch &&
      (ModalRoute.of(context)?.isCurrent ?? false);

  void _stopAuto({bool refresh = true}) {
    if (!_autoEnabled && !_autoBusy) return;
    _autoEpoch++;
    _autoEnabled = false;
    _autoBusy = false;
    _autoService.cancel();
    _smokeService.cancel();
    _smokeTimer?.cancel();
    _smokeTimer = null;
    _smokeGate.invalidate();
    _smokeError = '';
    _cooldownTimer?.cancel();
    _cooldownTimer = null;
    _cooldownUntil = null;
    _vote.reset();
    unawaited(_vlm.invokeMethod<void>('stopSpeech'));
    _autoLog('OFF');
    if (refresh && mounted) setState(() => _autoStatus = '自动警告已关闭');
  }

  Future<void> _toggleAuto() async {
    if (_autoEnabled) {
      _stopAuto();
      return;
    }
    try {
      final key = await _vlm.invokeMethod<String>('getApiKey') ?? '';
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
      if (key.isEmpty) {
        setState(() => _autoStatus = '请先在 API 设置中保存 DeepSeek Key');
        await _apiSettings();
        return;
      }
      final fishKey = await _vlm.invokeMethod<String>('getFishApiKey') ?? '';
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
      if (fishKey.isEmpty) {
        setState(() => _autoStatus = '请先在 API 设置中保存 Fish Audio Key');
        await _apiSettings();
        return;
      }
      final handled = await _vlm.invokeMethod<String>('getHandledSmokeEvent');
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
      _smokeGate.handledEventId = handled;
      _smokeGate.invalidate();
      await _audio.invokeMethod<void>('stop');
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
      _autoEpoch++;
      _vote.reset();
      setState(() {
        _autoEnabled = true;
        _autoLastText = '';
        _smokeError = '连接中';
        _autoStatus = '等待烟味与视频双条件';
      });
      final epoch = _autoEpoch;
      _smokeTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => unawaited(_pollSmoke(epoch)),
      );
      unawaited(_pollSmoke(epoch));
      _autoLog(
        'ON batch=10 minimumHits=5 cooldownSeconds=30 smokeRequired=true',
      );
    } on PlatformException {
      if (mounted) setState(() => _autoStatus = '读取手机设置失败，请重新保存密钥');
    }
  }

  String get _smokeStatus =>
      _smokeError.isNotEmpty ? _smokeError : _smokeGate.status(DateTime.now());

  Future<void> _pollSmoke(int epoch) async {
    if (!_currentAuto(epoch) || _smokePollEpoch == epoch) return;
    _smokePollEpoch = epoch;
    final previous = _smokeStatus;
    try {
      final signal = await _smokeService.fetch();
      if (!_currentAuto(epoch)) return;
      final now = DateTime.now();
      final before = _smokeGate.eligibleEvent(now);
      _smokeGate.update(signal, now);
      if (before != _smokeGate.eligibleEvent(now)) _vote.reset();
      setState(() => _smokeError = '');
    } on SmokeException catch (error) {
      if (!_currentAuto(epoch)) return;
      _smokeGate.invalidate();
      _vote.reset();
      setState(() => _smokeError = error.message);
    } catch (_) {
      if (!_currentAuto(epoch)) return;
      _smokeGate.invalidate();
      _vote.reset();
      setState(() => _smokeError = '烟味接口不可用');
    } finally {
      if (_smokePollEpoch == epoch) _smokePollEpoch = null;
      if (_currentAuto(epoch) && previous != _smokeStatus) {
        _autoLog('NOSE status=$_smokeStatus');
      }
    }
  }

  void _onStream(Map<String, dynamic> data) {
    // 插件启用 onStreamingData 后不会再调用 onResult，首帧诊断也从这里执行。
    if (!_reported && const bool.fromEnvironment('DEPLOY_CHECK')) {
      _checkOnce(const []);
    }
    if (!_autoEnabled ||
        _autoBusy ||
        _cooldownUntil != null ||
        !(ModalRoute.of(context)?.isCurrent ?? false)) {
      return;
    }
    final smokeEvent = _smokeGate.eligibleEvent(DateTime.now());
    if (smokeEvent == null) {
      _vote.reset();
      final status =
          _smokeGate.reading?.detected == true &&
              _smokeGate.reading?.eventId == _smokeGate.handledEventId
          ? '等待新烟味事件'
          : '等待有效烟味信号';
      if (_autoStatus != status) setState(() => _autoStatus = status);
      return;
    }
    final frame = data['frameNumber'];
    final detections = data['detections'];
    if (frame is! num || detections is! List) return;
    final hit = detections.any(
      (item) =>
          item is Map &&
          item['className'] == 'cigarette' &&
          item['confidence'] is num &&
          (item['confidence'] as num) >= _confidence,
    );
    final batch = _vote.add(frame.toInt(), hit);
    if (batch == null) {
      setState(
        () => _autoStatus = '自动检测 ${_vote.frames}/10 帧 · 命中 ${_vote.hits}',
      );
      return;
    }
    _autoLog(
      'BATCH first=${batch.firstFrame} last=${batch.lastFrame} total=10 hits=${batch.hits} trigger=${batch.shouldTrigger}',
    );
    if (!batch.shouldTrigger) {
      setState(() => _autoStatus = '上一组 ${batch.hits}/10 命中 · 继续检测');
      return;
    }
    if (!_smokeGate.consume(smokeEvent, DateTime.now())) return;
    setState(() {
      _autoBusy = true;
      _autoLastText = '';
      _autoStatus = '双条件满足 · 命中 ${batch.hits}/10 帧 · 正在取帧';
    });
    unawaited(_runAuto(_autoEpoch, smokeEvent));
  }

  Future<void> _runAuto(int epoch, String smokeEvent) async {
    try {
      // 先持久化已消费事件，避免重开自动模式或重启 APP 后重复上传同一事件。
      await _vlm.invokeMethod<void>('setHandledSmokeEvent', smokeEvent);
      if (!_currentAuto(epoch)) return;
      if (!_smokeGate.active(smokeEvent, DateTime.now())) {
        throw const SmokeException('烟味信号失效，本次不上传');
      }
      final image = await _controller
          .captureFrame(withOverlays: false)
          .timeout(const Duration(seconds: 5));
      if (!_currentAuto(epoch)) return;
      if (image == null || image.isEmpty) throw const ClothingException('取帧失败');
      final key = await _vlm.invokeMethod<String>('getApiKey') ?? '';
      if (!_currentAuto(epoch)) return;
      if (!_smokeGate.active(smokeEvent, DateTime.now())) {
        throw const SmokeException('烟味信号失效，本次不上传');
      }
      setState(() => _autoStatus = '正在上传并识别着装…');
      _autoLog('UPLOAD event=$smokeEvent bytes=${image.length}');
      final result = await _autoService.recognize(
        image,
        key,
        mimeType: 'image/jpeg',
      );
      if (!_currentAuto(epoch)) return;
      _autoLog('RESULT color=${result.color} type=${result.type}');
      setState(() {
        _autoStatus = '正在语音警告…';
        _autoLastText = result.reminder;
      });
      await _vlm
          .invokeMethod<void>('speakAndWait', result.speechText)
          .timeout(const Duration(seconds: 90));
      if (!_currentAuto(epoch)) return;
      _autoLog('SPEECH_DONE');
      _beginCooldown(epoch);
    } on SmokeException catch (error) {
      if (_currentAuto(epoch)) {
        setState(() => _autoLastText = error.message);
        _autoLog('NOSE_EXPIRED');
        _beginCooldown(epoch);
      }
    } on ClothingException catch (error) {
      if (_currentAuto(epoch)) {
        setState(() => _autoLastText = error.message);
        _autoLog('REQUEST_FAILED');
        _beginCooldown(epoch);
      }
    } on PlatformException catch (error) {
      if (_currentAuto(epoch)) {
        setState(() => _autoLastText = error.message ?? '手机端操作失败');
        _autoLog('NATIVE_FAILED');
        _beginCooldown(epoch);
      }
    } catch (_) {
      if (_currentAuto(epoch)) {
        unawaited(_vlm.invokeMethod<void>('stopSpeech'));
        setState(() => _autoLastText = '自动警告未完成，请检查网络或语音设置');
        _autoLog('FAILED');
        _beginCooldown(epoch);
      }
    }
  }

  void _beginCooldown(int epoch) {
    _vote.reset();
    _cooldownUntil = DateTime.now().add(const Duration(seconds: 30));
    setState(() {
      _autoBusy = false;
      _autoStatus = '冷却 30 秒';
    });
    _autoLog('COOLDOWN_START seconds=30');
    _cooldownTimer?.cancel();
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!_currentAuto(epoch)) {
        timer.cancel();
        return;
      }
      final seconds =
          (_cooldownUntil!.difference(DateTime.now()).inMilliseconds / 1000)
              .ceil();
      if (seconds <= 0) {
        timer.cancel();
        _cooldownUntil = null;
        _vote.reset();
        setState(() => _autoStatus = '冷却结束 · 等待烟味与视频双条件');
        _autoLog('COOLDOWN_END');
      } else {
        setState(() => _autoStatus = '冷却 $seconds 秒');
      }
    });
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
            streamingConfig: const YOLOStreamingConfig(
              includeClassifications: false,
              includeProcessingTimeMs: false,
              includeFps: false,
            ),
            onStreamingData: _onStream,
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
                    const SizedBox(width: 6),
                    _compactButton(
                      tooltip: '自动警告',
                      onPressed: _toggleAuto,
                      child: Text(
                        _autoEnabled ? '自动开' : '自动关',
                        style: TextStyle(
                          fontSize: 13,
                          color: _autoEnabled ? Colors.orangeAccent : null,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_autoStatus.isNotEmpty)
            Positioned(
              left: 8,
              right: 8,
              bottom: 8,
              child: IgnorePointer(
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xAA000000),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      child: Text(
                        _autoLastText.isEmpty
                            ? (_autoEnabled
                                  ? '电子鼻：$_smokeStatus · $_autoStatus'
                                  : _autoStatus)
                            : '${_autoEnabled ? '电子鼻：$_smokeStatus · ' : ''}$_autoStatus\n$_autoLastText',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
