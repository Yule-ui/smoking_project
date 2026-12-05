// 本机模拟接口，验证双条件、信号过期和同一事件去重；不调用 DeepSeek。
import 'dart:io';

import 'package:smoking_detector/smoke_signal.dart';
import 'package:smoking_detector/detection_vote.dart';

void check(bool value, String message) {
  if (!value) throw StateError(message);
}

Future<void> main() async {
  final now = DateTime(2026, 12, 5, 12);
  final gate = SmokeGate();
  check(gate.eligibleEvent(now) == null, '未连接不能触发');
  gate.update(const SmokeSignal('1', false), now);
  check(gate.eligibleEvent(now) == null, '无烟味不能触发');
  gate.update(const SmokeSignal('1', true), now);
  check(gate.eligibleEvent(now) == '1', '有效烟味应允许视频确认');
  check(
    gate.eligibleEvent(now.add(const Duration(seconds: 5))) == '1',
    '5 秒内应有效',
  );
  check(
    gate.eligibleEvent(now.add(const Duration(milliseconds: 5001))) == null,
    '过期信号必须阻断',
  );
  final vote = DetectionVote();
  for (var i = 0; i < 10; i++) {
    final result = vote.add(i, i < 4);
    if (result != null) check(!result.shouldTrigger, '只有烟味但视频不足 5 帧不能触发');
  }
  for (var i = 10; i < 20; i++) {
    final result = vote.add(i, i < 15);
    if (result != null) {
      check(result.shouldTrigger && gate.eligibleEvent(now) == '1', '双条件应满足');
      check(gate.consume('1', now), '应能消费双条件事件');
    }
  }
  gate.update(
    const SmokeSignal('1', true),
    now.add(const Duration(seconds: 31)),
  );
  check(
    gate.eligibleEvent(now.add(const Duration(seconds: 31))) == null,
    '冷却结束后同一事件仍不能重复',
  );
  final reopened = SmokeGate(handledEventId: gate.handledEventId);
  reopened.update(const SmokeSignal('1', true), now);
  check(reopened.eligibleEvent(now) == null, '重新开启后不应重复旧事件');
  reopened.update(const SmokeSignal('2', true), now);
  check(reopened.eligibleEvent(now) == '2', '新事件应能触发');
  reopened.invalidate();
  check(!reopened.active('2', now), '断连后必须立即阻断');
  check(
    SmokeSignal.fromJson({'event_id': 123, 'smoke_detected': true}).eventId ==
        '123',
    '整数 ID 解析错误',
  );
  for (final bad in [
    null,
    {'event_id': 1, 'smoke_detected': 'true'},
    {'smoke_detected': true},
  ]) {
    var rejected = false;
    try {
      SmokeSignal.fromJson(bad);
    } on SmokeException {
      rejected = true;
    }
    check(rejected, '异常数据必须拒绝');
  }

  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var status = 200;
  var body = '{"event_id":123,"smoke_detected":true}';
  var delay = Duration.zero;
  server.listen((request) async {
    check(request.method == 'GET' && request.uri.path == '/smoke', '接口路径或方法错误');
    final text = body;
    await Future<void>.delayed(delay);
    try {
      request.response.statusCode = status;
      request.response.write(text);
      await request.response.close();
    } catch (_) {
      /* 超时后客户端已关闭。 */
    }
  });
  final endpoint = Uri.parse('http://127.0.0.1:${server.port}/smoke');
  final service = SmokeService(endpoint: endpoint);
  Future<void> reject(
    Future<Object?> Function() action,
    String expected,
  ) async {
    try {
      await action();
      throw StateError('应该拒绝该响应');
    } on SmokeException catch (error) {
      check(error.message.contains(expected), '错误提示不正确');
    }
  }

  try {
    final reading = await service.fetch();
    check(reading.eventId == '123' && reading.detected, '接口解析错误');
    body = '{"event_id":123,"smoke_detected":false}';
    check(!(await service.fetch()).detected, '恢复正常状态解析错误');
    body = '{"event_id":123,"smoke_detected":"true"}';
    await reject(service.fetch, '数据异常');
    body = 'bad json';
    await reject(service.fetch, 'JSON');
    status = 503;
    await reject(service.fetch, '503');
    status = 200;
    delay = const Duration(milliseconds: 150);
    await reject(
      () => SmokeService(
        endpoint: endpoint,
        timeout: const Duration(milliseconds: 50),
      ).fetch(),
      '超时',
    );
    stdout.writeln('通过：双条件阈值、无烟味、信号过期、事件去重/恢复、接口解析、错误与超时。');
  } finally {
    await server.close(force: true);
  }
}
