import 'dart:io';

import 'package:smoking_detector/detection_vote.dart';

void check(bool value, String message) {
  if (!value) throw StateError(message);
}

void main() {
  for (var hits = 0; hits <= 10; hits++) {
    final vote = DetectionVote();
    for (var frame = 0; frame < 10; frame++) {
      final batch = vote.add(frame, frame < hits);
      if (frame < 9) {
        check(batch == null, '未满十帧不能触发');
      } else {
        check(batch?.hits == hits, '命中计数错误');
        check(batch!.shouldTrigger == (hits >= 5), '五帧阈值错误');
        check(vote.frames == 0 && vote.hits == 0, '每组结束应清零');
      }
    }
  }
  final vote = DetectionVote();
  for (var i = 0; i < 9; i++) {
    vote.add(i, true);
    check(vote.add(i, true) == null, '重复帧不能计数');
  }
  check(vote.frames == 9 && vote.hits == 9, '重复帧被计入');
  check(vote.add(9, false)?.hits == 9, '空检测帧也应计入十帧分母');
  for (var i = 10; i < 20; i++) {
    final result = vote.add(i, false);
    if (i == 19) check(result?.shouldTrigger == false, '两组统计不应混合');
  }
  vote.add(20, true);
  vote.reset();
  check(vote.frames == 0 && vote.hits == 0, '重置未清空');
  vote.add(100, true);
  vote.add(0, false);
  check(vote.frames == 1 && vote.hits == 0, '相机重新编号应重新计数');
  stdout.writeln('通过：0～10 命中边界、十帧分组、重复帧、空检测帧、重置与帧编号重启。');
}
