import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'clothing_service.dart';

const _vlm = MethodChannel('smoking_detector/vlm');

Future<void> showDeepSeekSettings(BuildContext context) async {
  String key = '';
  String fishKey = '';
  try {
    key = await _vlm.invokeMethod<String>('getApiKey') ?? '';
    fishKey = await _vlm.invokeMethod<String>('getFishApiKey') ?? '';
  } on PlatformException {
    // 读取失败时允许用户重新填写。
  }
  if (!context.mounted) return;
  final input = TextEditingController(text: key);
  final fishInput = TextEditingController(text: fishKey);
  bool previewing = false;
  String? status;
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        scrollable: true,
        title: const Text('识别与语音设置'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: input,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'DeepSeek API Key',
                ),
              ),
              TextField(
                controller: fishInput,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'Fish Audio API Key',
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                '着装识别：deepseek-flash\n语音：Fish s3-pro · 指定音色\n'
                '密钥加密保存在本机；留空保存可清除。\n'
                '播报时将提醒文字发送至 Fish Audio。',
              ),
              if (status != null) Text(status!),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: previewing
                ? () async {
                    await _vlm.invokeMethod<void>('stopSpeech');
                  }
                : () async {
                    update(() {
                      previewing = true;
                      status = '正在合成并播放…';
                    });
                    try {
                      // 直接试听当前输入，不必先保存；不打印密钥或接口原文。
                      await _vlm.invokeMethod<void>(
                        'previewFish',
                        fishInput.text.trim(),
                      );
                      if (context.mounted) update(() => status = '试听播放完成');
                    } on PlatformException catch (error) {
                      if (context.mounted) {
                        update(() => status = error.message ?? 'Fish 试听失败');
                      }
                    } finally {
                      if (context.mounted) update(() => previewing = false);
                    }
                  },
            child: Text(previewing ? '停止试听' : '试听 Fish 语音'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () async {
              try {
                await _vlm.invokeMethod<void>('setApiKey', input.text.trim());
                await _vlm.invokeMethod<void>(
                  'setFishApiKey',
                  fishInput.text.trim(),
                );
                if (context.mounted) Navigator.pop(context);
              } on PlatformException {
                if (context.mounted) update(() => status = '密钥保存失败，请重试');
              }
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
  await _vlm.invokeMethod<void>('stopSpeech');
  await Future<void>.delayed(const Duration(milliseconds: 250));
  input.dispose();
  fishInput.dispose();
}

class ClothingPage extends StatefulWidget {
  final Uint8List photo;
  const ClothingPage({super.key, required this.photo});
  @override
  State<ClothingPage> createState() => _ClothingPageState();
}

class _ClothingPageState extends State<ClothingPage> {
  final _service = ClothingService();
  ui.Image? _image;
  Offset? _start;
  Rect? _selection;
  ClothingResult? _result;
  String? _error;
  String? _speechStatus;
  bool _busy = false;
  bool _speaking = false;

  @override
  void initState() {
    super.initState();
    unawaited(_decode());
  }

  Future<void> _decode() async {
    try {
      final codec = await ui.instantiateImageCodec(
        widget.photo,
        targetWidth: 1600,
        allowUpscaling: false,
      );
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() => _image = frame.image);
    } catch (_) {
      if (mounted) setState(() => _error = '图片读取失败，请返回重新取图。');
    }
  }

  @override
  void dispose() {
    _service.cancel();
    unawaited(_vlm.invokeMethod<void>('stopSpeech'));
    _image?.dispose();
    super.dispose();
  }

  void _select(Offset position, Size size, {bool start = false}) {
    final point = Offset(
      (position.dx / size.width).clamp(0, 1),
      (position.dy / size.height).clamp(0, 1),
    );
    if (start) {
      _start = point;
      unawaited(_vlm.invokeMethod<void>('stopSpeech'));
    }
    if (_start == null) return;
    setState(() {
      _selection = Rect.fromPoints(_start!, point);
      _result = null;
      _error = null;
      _speechStatus = null;
    });
  }

  Future<Uint8List> _crop() async {
    final image = _image!;
    final rect = _selection!;
    final source = Rect.fromLTWH(
      rect.left * image.width,
      rect.top * image.height,
      rect.width * image.width,
      rect.height * image.height,
    );
    final scale = math.min(1.0, 1024 / math.max(source.width, source.height));
    final width = math.max(1, (source.width * scale).round());
    final height = math.max(1, (source.height * scale).round());
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawImageRect(
      image,
      source,
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      Paint(),
    );
    final picture = recorder.endRecording();
    final cropped = await picture.toImage(width, height);
    picture.dispose();
    try {
      final data = await cropped.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw const ClothingException('图片裁剪失败，请重新框选。');
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      cropped.dispose();
    }
  }

  Future<void> _recognize() async {
    if (_busy || _selection == null) return;
    setState(() {
      _busy = true;
      _error = null;
      _result = null;
      _speechStatus = null;
    });
    try {
      await _vlm.invokeMethod<void>('stopSpeech');
      final key = await _vlm.invokeMethod<String>('getApiKey') ?? '';
      if (!mounted) return;
      if (key.isEmpty) {
        if (mounted) {
          setState(() => _error = '请先点击右上角设置，填写 DeepSeek API Key。');
          await showDeepSeekSettings(context);
        }
        return;
      }
      final png = await _crop();
      if (!mounted) return;
      final result = await _service.recognize(png, key);
      if (mounted) setState(() => _result = result);
    } on ClothingException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          _result = const ClothingResult.unknown();
        });
      }
    } on PlatformException {
      if (mounted) setState(() => _error = '读取手机设置失败，请重新保存 API Key。');
    } catch (_) {
      if (mounted) setState(() => _error = '识别未完成，请重新取图后重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _speak() async {
    if (_result == null || _speaking) return;
    setState(() {
      _speaking = true;
      _speechStatus = null;
    });
    try {
      await _vlm.invokeMethod<void>('speak', _result!.speechText);
      if (mounted) setState(() => _speechStatus = '播报完成');
    } on PlatformException catch (error) {
      if (mounted) setState(() => _speechStatus = error.message ?? '语音播放失败');
    } finally {
      if (mounted) setState(() => _speaking = false);
    }
  }

  Widget _photo() {
    final image = _image;
    if (image == null) return const Center(child: CircularProgressIndicator());
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = applyBoxFit(
          BoxFit.contain,
          Size(image.width.toDouble(), image.height.toDouble()),
          constraints.biggest,
        ).destination;
        return Center(
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: GestureDetector(
              onPanStart: _busy
                  ? null
                  : (event) => _select(event.localPosition, size, start: true),
              onPanUpdate: _busy
                  ? null
                  : (event) => _select(event.localPosition, size),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RawImage(image: image, fit: BoxFit.fill),
                  CustomPaint(painter: _SelectionPainter(_selection)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _panel() => SingleChildScrollView(
    padding: const EdgeInsets.all(12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('拖动框选一个目标人物，尽量包含完整上衣。', style: TextStyle(fontSize: 15)),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed:
              !_busy &&
                  _image != null &&
                  _selection != null &&
                  _selection!.width > 0.03 &&
                  _selection!.height > 0.03
              ? _recognize
              : null,
          icon: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.cloud_upload_outlined),
          label: Text(_busy ? '正在识别…' : '上传识别'),
        ),
        const Text(
          '仅上传框选区域到 DeepSeek',
          style: TextStyle(fontSize: 12, color: Colors.white60),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              _error!,
              style: const TextStyle(color: Colors.orangeAccent),
            ),
          ),
        if (_result != null) ...[
          const SizedBox(height: 12),
          Text('颜色：${_result!.color}\n衣物：${_result!.type}'),
          const SizedBox(height: 10),
          SelectableText(
            _result!.reminder,
            style: const TextStyle(fontSize: 16),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _busy || _speaking ? null : _speak,
            icon: const Icon(Icons.volume_up),
            label: const Text('播报提醒'),
          ),
        ],
        if (_speechStatus != null) Text(_speechStatus!),
        TextButton(
          onPressed: () async {
            await _vlm.invokeMethod<void>('stopSpeech');
            if (mounted) setState(() => _speechStatus = '已停止播报');
          },
          child: const Text('停止播报'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      toolbarHeight: 40,
      title: const Text('框选人物 · 着装识别'),
      actions: [
        IconButton(
          tooltip: 'API 设置',
          onPressed: _busy ? null : () => showDeepSeekSettings(context),
          icon: const Icon(Icons.settings),
        ),
      ],
    ),
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth >= 650) {
            return Row(
              children: [
                Expanded(child: _photo()),
                SizedBox(width: 280, child: _panel()),
              ],
            );
          }
          return Column(
            children: [
              Expanded(child: _photo()),
              Expanded(child: _panel()),
            ],
          );
        },
      ),
    ),
  );
}

class _SelectionPainter extends CustomPainter {
  final Rect? selection;
  _SelectionPainter(this.selection);
  @override
  void paint(Canvas canvas, Size size) {
    if (selection == null) return;
    final rect = Rect.fromLTWH(
      selection!.left * size.width,
      selection!.top * size.height,
      selection!.width * size.width,
      selection!.height * size.height,
    );
    final outside = Path()
      ..addRect(Offset.zero & size)
      ..addRect(rect)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(outside, Paint()..color = const Color(0x66000000));
    canvas.drawRect(
      rect,
      Paint()
        ..color = Colors.cyanAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_SelectionPainter oldDelegate) =>
      selection != oldDelegate.selection;
}
