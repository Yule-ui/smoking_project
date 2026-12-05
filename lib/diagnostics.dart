import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 仅 --dart-define=SMOKE_DIAG=true 时启用；不改变检测参数或传输图像。
class SmokeDiagnostics {
  static const _channel = MethodChannel('smoking_detector/diagnostics');
  final _clock = Stopwatch();
  final _sessionId = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  int _lastMs = 0;
  int _ticks = 0;
  int _frames = 0;
  int _eventId = 0;
  Map<String, dynamic> _last = {};
  final Map<String, List<double>> _times = {
    'preMs': [],
    'inferenceMs': [],
    'postMs': [],
  };
  final Map<String, int> _classObservations = {};
  final Map<String, Map<String, dynamic>> _confidenceStats = {};

  void start() {
    _clock.start();
    event('config', {
      'model': 'assets/models/ours_1_w8a32.tflite',
      'confidenceThreshold': 0.25,
      'iouThreshold': 0.7,
      'requestedGpu': true,
      'requestedAnalysisResolution': null,
      'warmupSeconds': 5,
    });
    Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void onStreamingData(Map<String, dynamic> data) {
    if (!data.containsKey('frameNumber')) return;
    _last = data;
    _frames++;
    for (final entry in _times.entries) {
      final value = data[entry.key];
      if (value is num) entry.value.add(value.toDouble());
    }
    for (final detection in (data['detections'] as List? ?? const [])) {
      final name = '${detection['className']}';
      _classObservations.update(name, (n) => n + 1, ifAbsent: () => 1);
      final score = (detection['confidence'] as num).toDouble();
      final stats = _confidenceStats.putIfAbsent(
        name,
        () => {
          'count': 0,
          'sum': 0.0,
          'min': score,
          'max': score,
          'maxScoreBox': detection['normalizedBox'],
        },
      );
      stats['count'] = (stats['count'] as int) + 1;
      stats['sum'] = (stats['sum'] as double) + score;
      if (score < (stats['min'] as double)) stats['min'] = score;
      if (score >= (stats['max'] as double)) {
        stats['max'] = score;
        stats['maxScoreBox'] = detection['normalizedBox'];
      }
    }
  }

  Map<String, double> _summary(List<double> values) {
    if (values.isEmpty) return {};
    final sorted = [...values]..sort();
    return {
      'mean': values.reduce((a, b) => a + b) / values.length,
      'min': sorted.first,
      'max': sorted.last,
      'p50': sorted[((sorted.length - 1) * 0.50).round()],
      'p95': sorted[((sorted.length - 1) * 0.95).round()],
    };
  }

  Future<void> _tick() async {
    final now = _clock.elapsedMilliseconds;
    final detections = _last['detections'] as List? ?? const [];
    event('window', {
      'elapsedMs': now,
      'warmup': now < 5000,
      'intervalMs': now - _lastMs,
      'samples': _frames,
      'observedResultFps': _frames * 1000 / (now - _lastMs),
      'reportedFps': _last['fps'],
      'smoothedProcessingMs': _last['processingTimeMs'],
      'frameNumber': _last['frameNumber'],
      'uprightImageWidth': _last['imageWidth'],
      'uprightImageHeight': _last['imageHeight'],
      'timings': {for (final e in _times.entries) e.key: _summary(e.value)},
      'classObservations': Map<String, int>.of(_classObservations),
      'confidenceStats': _confidenceStats,
      'lastDetectionCount': detections.length,
      'lastDetections': detections
          .take(8)
          .map(
            (dynamic d) => {
              'classIndex': d['classIndex'],
              'className': d['className'],
              'confidence': d['confidence'],
              'normalizedBox': d['normalizedBox'],
            },
          )
          .toList(),
    });
    _frames = 0;
    _lastMs = now;
    _classObservations.clear();
    _confidenceStats.clear();
    for (final values in _times.values) {
      values.clear();
    }
    // 限制 native 查询频率，避免诊断本身明显影响实时性能。
    if (_ticks++ % 5 == 0) {
      try {
        final snapshot = await _channel.invokeMapMethod<String, dynamic>(
          'snapshot',
        );
        event('native', snapshot ?? {});
      } catch (error) {
        event('diagnostic_error', {'error': '$error'});
      }
    }
  }

  void event(String type, Map<String, dynamic> data) {
    final payload = jsonEncode({
      'type': type,
      'timeUtc': DateTime.now().toUtc().toIso8601String(),
      'sessionId': _sessionId,
      ...data,
    });
    // 此手机的 Flutter 单条日志约 1 KB 后截断；使用短 ASCII 分片保留完整证据。
    if (utf8.encode(payload).length < 850) {
      debugPrint('SMOKE_DIAG $payload');
      return;
    }
    final encoded = base64Encode(utf8.encode(payload));
    final id = ++_eventId;
    const size = 700;
    final count = (encoded.length / size).ceil();
    for (var i = 0; i < count; i++) {
      final end = ((i + 1) * size).clamp(0, encoded.length);
      debugPrint(
        'SMOKE_DIAG_CHUNK ${_sessionId}_$id:${i + 1}:$count ${encoded.substring(i * size, end)}',
      );
    }
  }
}
