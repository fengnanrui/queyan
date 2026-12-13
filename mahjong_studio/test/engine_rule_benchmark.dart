import 'dart:io';

import 'package:mahjong_studio/engine/rule_engine.dart';

void main() {
  for (final h in [
    [0, 1, 4, 5, 8, 10, 13, 18, 21, 25, 27, 31, 33, 33],
    [0, 1, 4, 5, 8, 10, 13, 18, 21, 25, 33, 33, 33, 33],
  ]) {
    final w = Stopwatch()..start();
    final result = RuleEngine.evaluate(
      h,
      rules: const RuleConfig(profile: 'wildcard', wildcardTile: 33),
    );
    stdout.writeln('${w.elapsedMilliseconds} ms ${result['options']}');
  }
}
