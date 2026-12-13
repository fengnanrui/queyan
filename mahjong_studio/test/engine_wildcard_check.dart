import 'dart:io';
import 'dart:math';

import 'package:mahjong_studio/engine/rule_engine.dart';

void main() {
  final random = Random(71);
  final watch = Stopwatch()..start();
  for (var n = 0; n < 8; n++) {
    final deck = [for (var i = 0; i < 33; i++) ...List.filled(4, i)]
      ..shuffle(random);
    final base = deck.take(11).toList();
    var best = 99;
    for (var a = 0; a < 34; a++) {
      for (var b = a; b < 34; b++) {
        final h = [...base, a, b];
        if (h.any((x) => h.where((v) => v == x).length > 4)) continue;
        final s = RuleEngine.shanten(
          h,
          rules: const RuleConfig(thirteenOrphans: true, allowQuadPairs: false),
        );
        if (s < best) best = s;
      }
    }
    final got = RuleEngine.shanten(
      [...base, 33, 33],
      rules: const RuleConfig(
        profile: 'wildcard',
        wildcardTile: 33,
        thirteenOrphans: true,
        allowQuadPairs: false,
      ),
    );
    if (got != best) throw StateError('2joker got=$got brute=$best $base');
  }
  stdout.writeln(
    '8 two-joker exhaustive comparisons passed ${watch.elapsedMilliseconds}ms',
  );
}
