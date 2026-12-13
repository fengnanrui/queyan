import 'dart:convert';
import 'dart:io';

import 'package:mahjong_studio/engine/mahjong_engine.dart';

void main() {
  final cases = jsonDecode(
    File('test/fixtures/engine_analysis_original.json').readAsStringSync(),
  ) as List;
  for (final c in cases) {
    final actual = MahjongEngine.analyze(
      List<int>.from(c['hand']),
      visible: List<int>.from(c['visible']),
      openMelds: c['open'],
      rivers: (c['rivers'] as List).map((x) => List<int>.from(x)).toList(),
    );
    final desktop = MahjongEngine.desktopAnalyze(
      List<int>.from(c['hand']),
      visible: List<int>.from(c['visible']),
      openMelds: c['open'],
      rivers: (c['rivers'] as List).map((x) => List<int>.from(x)).toList(),
    );
    if (jsonEncode(desktop.map((r) => r['discard']).toList()) !=
        jsonEncode(c['desktop_order'])) {
      throw StateError('desktop sort mismatch');
    }
    for (final expected in c['rows']) {
      final a = actual.singleWhere((r) => r['discard'] == expected['discard']);
      for (final k in [
        'shanten',
        'ukeire',
        'waits',
        'improving_tiles',
        'opponent_risk',
      ]) {
        if (jsonEncode(a[k]) != jsonEncode(expected[k])) {
          throw StateError(
            '$k ${expected['discard']} expected=${expected[k]} actual=${a[k]}',
          );
        }
      }
    }
  }
  stdout.writeln('${cases.length} original complete analysis fixtures passed');
}
