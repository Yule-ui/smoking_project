import 'dart:async';
import 'dart:convert';
import 'dart:io';

class SmokeSignal {
  final String eventId;
  final bool detected;
  const SmokeSignal(this.eventId, this.detected);

  factory SmokeSignal.fromJson(Object? value) {
    if (value is! Map || value['smoke_detected'] is! bool) {
      throw const SmokeException('烟味接口数据异常');
    }
    final id = value['event_id'];
    if (id is! int && (id is! String || id.trim().isEmpty)) {
      throw const SmokeException('烟味接口缺少有效 event_id');
    }
    return SmokeSignal(id.toString(), value['smoke_detected'] as bool);
  }
}

// 使用本机接收时间判断新鲜度，无需与树莓派校准时钟。
class SmokeGate {
  SmokeSignal? reading;
  DateTime? receivedAt;
  String? handledEventId;
  SmokeGate({this.handledEventId});

  void update(SmokeSignal signal, DateTime now) {
    reading = signal;
    receivedAt = now;
  }

  void invalidate() {
    reading = null;
    receivedAt = null;
  }

  bool fresh(DateTime now) {
    final age = receivedAt == null ? null : now.difference(receivedAt!);
    return age != null && !age.isNegative && age <= const Duration(seconds: 5);
  }

  bool active(String eventId, DateTime now) =>
      fresh(now) && reading?.detected == true && reading?.eventId == eventId;

  String? eligibleEvent(DateTime now) {
    final signal = reading;
    if (signal == null ||
        !active(signal.eventId, now) ||
        signal.eventId == handledEventId) {
      return null;
    }
    return signal.eventId;
  }

  bool consume(String eventId, DateTime now) {
    if (eligibleEvent(now) != eventId) return false;
    handledEventId = eventId;
    return true;
  }

  String status(DateTime now) {
    if (reading == null) return '未连接';
    if (!fresh(now)) return '信号已过期';
    if (!reading!.detected) return '无烟味';
    if (reading!.eventId == handledEventId) return '本次烟味事件已处理';
    return '检测到烟味';
  }
}

class SmokeException implements Exception {
  final String message;
  const SmokeException(this.message);
  @override
  String toString() => message;
}

class SmokeService {
  static final address = Uri.parse('http://192.168.43.190:5000/smoke');
  final Uri endpoint;
  final Duration timeout;
  HttpClient? _client;
  SmokeService({Uri? endpoint, this.timeout = const Duration(seconds: 2)})
    : endpoint = endpoint ?? address;

  void cancel() => _client?.close(force: true);

  Future<SmokeSignal> fetch() async {
    final client = HttpClient()..connectionTimeout = timeout;
    // 局域网接口直连，避免被手机 Wi-Fi 代理转发。
    client.findProxy = (_) => 'DIRECT';
    _client = client;
    try {
      return await _request(client).timeout(timeout);
    } on TimeoutException {
      throw const SmokeException('烟味接口超时');
    } on SocketException {
      throw const SmokeException('电子鼻连接失败');
    } on HttpException {
      throw const SmokeException('电子鼻连接中断');
    } on FormatException {
      throw const SmokeException('烟味接口 JSON 无效');
    } finally {
      client.close(force: true);
      if (identical(_client, client)) _client = null;
    }
  }

  Future<SmokeSignal> _request(HttpClient client) async {
    final request = await client.getUrl(endpoint);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close();
    if (response.statusCode != 200) {
      throw SmokeException('烟味接口异常（${response.statusCode}）');
    }
    return SmokeSignal.fromJson(
      jsonDecode(await utf8.decoder.bind(response).join()),
    );
  }
}
