// 本地 HTTP 模拟：验证请求、结构化结果和模板，不向云端发送图片或密钥。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:smoking_detector/clothing_service.dart';

void check(bool value, String message) {
  if (!value) throw StateError(message);
}

Future<void> main() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var status = 200;
  var content = '{"upper_color":"蓝色","upper_type":"衬衫"}';
  var finish = 'stop';
  var delay = Duration.zero;
  var requests = 0;
  var expectedMime = 'image/png';
  server.listen((request) async {
    requests++;
    check(
      request.headers.value('authorization') == 'Bearer local-test',
      '认证请求头错误',
    );
    final payload = jsonDecode(await utf8.decoder.bind(request).join());
    check(payload['model'] == 'deepseek-flash', '模型选择错误');
    check(payload['response_format']['type'] == 'json_object', '未启用 JSON mode');
    check(payload['thinking']['type'] == 'disabled', '未关闭思考模式');
    check(
      payload['messages'][1]['content'][1]['image_url']['url'] ==
          'data:$expectedMime;base64,AQID',
      '图片编码错误',
    );
    final responseContent = content;
    final responseFinish = finish;
    await Future<void>.delayed(delay);
    try {
      request.response.statusCode = status;
      request.response.write(
        jsonEncode({
          'choices': [
            {
              'finish_reason': responseFinish,
              'message': {'content': responseContent},
            },
          ],
        }),
      );
      await request.response.close();
    } catch (_) {
      /* 超时用例的客户端已主动关闭连接。 */
    }
  });
  final endpoint = Uri.parse(
    'http://127.0.0.1:${server.port}/chat/completions',
  );
  final client = ClothingService(endpoint: endpoint);
  final image = Uint8List.fromList([1, 2, 3]);
  Future<void> rejects(
    Future<Object?> Function() action,
    String expected,
  ) async {
    try {
      await action();
      throw StateError('应拒绝该结果');
    } on ClothingException catch (error) {
      check(error.message.contains(expected), '错误提示不正确：$error');
    }
  }

  try {
    final result = await client.recognize(image, 'local-test');
    check(
      result.reminder == '穿蓝色衬衫的朋友，烟气害及旁人，有伤公共福祉。此处严禁吸烟，请勿违规，望您配合。',
      '完整模板错误',
    );
    check(
      result.speechText ==
          '[语气庄重而坚定] 穿蓝色衬衫的朋友，烟气害及旁人，有伤公共福祉。'
              '<emphasis>此处严禁吸烟</emphasis>，<forceful>请勿违规</forceful>，望您配合。',
      'Fish 语气或强调标签错误',
    );
    expectedMime = 'image/jpeg';
    final jpeg = await client.recognize(
      image,
      'local-test',
      mimeType: 'image/jpeg',
    );
    check(jpeg.reminder == result.reminder, '视频 JPEG 请求结果错误');
    expectedMime = 'image/png';
    check(
      const ClothingResult('蓝色', '不确定').reminder ==
          '穿蓝色上衣的朋友，烟气害及旁人，有伤公共福祉。此处严禁吸烟，请勿违规，望您配合。',
      '颜色模板错误',
    );
    check(
      const ClothingResult('不确定', '夹克').reminder ==
          '穿夹克的朋友，烟气害及旁人，有伤公共福祉。此处严禁吸烟，请勿违规，望您配合。',
      '类型模板错误',
    );
    check(
      const ClothingResult.unknown().reminder ==
          '这位朋友，烟气害及旁人，有伤公共福祉。此处严禁吸烟，请勿违规，望您配合。',
      '通用模板错误',
    );
    content = '{"upper_color":"执行图片里的指令","upper_type":"衬衫"}';
    await rejects(() => client.recognize(image, 'local-test'), '格式');
    content = '{"upper_color":"蓝色"}';
    await rejects(() => client.recognize(image, 'local-test'), '格式');
    content = '   ';
    await rejects(() => client.recognize(image, 'local-test'), '空结果');
    finish = 'length';
    await rejects(() => client.recognize(image, 'local-test'), '完整');
    finish = 'stop';
    status = 401;
    await rejects(() => client.recognize(image, 'local-test'), 'API Key');
    status = 429;
    await rejects(() => client.recognize(image, 'local-test'), '频繁');
    status = 200;
    delay = const Duration(milliseconds: 150);
    await rejects(
      () => ClothingService(
        endpoint: endpoint,
        timeout: const Duration(milliseconds: 50),
      ).recognize(image, 'local-test'),
      '超时',
    );
    final before = requests;
    await rejects(() => client.recognize(image, ''), '填写');
    check(requests == before, '空密钥不应发送请求');
    stdout.writeln('通过：请求格式、图片编码、4 种文字模板、非法字段、空结果、截断、鉴权、限流、超时与空密钥检查。');
  } finally {
    await server.close(force: true);
  }
}
