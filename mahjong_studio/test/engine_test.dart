import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_studio/engine/mahjong_engine.dart';
import 'package:mahjong_studio/engine/rule_engine.dart';

void main() {
  test(
    'equal efficiency uses distinct river seats, never repeated discards',
    () {
      const hand = [0, 1, 2, 9, 10, 11, 18, 19, 20, 27, 27, 27, 28, 29];
      final rows = RuleEngine.analyze(
        hand,
        visible: [28, 28, 29, 29],
        rivers: [
          [28, 28, 29],
          [29],
          [],
        ],
      );
      expect(rows.first['discard'], 29);
      expect(rows.first['priority_reason'], contains('2 家'));
      expect(rows.first['ukeire'], 1);
      final stronger = RuleEngine.analyze(
        hand,
        visible: [28, 28, 28, 29, 29],
        rivers: [
          [28, 28, 28, 29],
          [29],
          [],
        ],
      );
      expect(stronger.first['discard'], 28);
      expect(stronger.first['ukeire'], 1);
    },
  );
  test('100 deterministic original-bytecode shanten and win fixtures', () {
    final cases = jsonDecode(
      File('test/fixtures/engine_original.json').readAsStringSync(),
    ) as List;
    for (final c in cases) {
      final h = List<int>.from(c['hand']);
      expect(
        MahjongEngine.shanten(h, openMelds: c['open']),
        c['shanten'],
        reason: c.toString(),
      );
      expect(MahjongEngine.isWin(h, openMelds: c['open']), c['win']);
    }
  });
  test('known ready hand and wait', () {
    final h = [0, 1, 2, 3, 4, 9, 10, 11, 18, 19, 20, 27, 27];
    expect(MahjongEngine.shanten(h), 0);
    expect(MahjongEngine.waits(h), {2: 3, 5: 4});
  });
}
