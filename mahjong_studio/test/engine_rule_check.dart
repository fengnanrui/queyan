import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:mahjong_studio/engine/rule_engine.dart';

void check(bool x, String msg) {
  if (!x) throw StateError(msg);
}

void main() {
  final watch = Stopwatch()..start();
  final fixtures = jsonDecode(
    File('test/fixtures/engine_original.json').readAsStringSync(),
  ) as List;
  for (final f in fixtures) {
    final hand = List<int>.from(f['hand']);
    final open = f['open'] as int;
    final actual = RuleEngine.shanten(
      hand,
      rules: const RuleConfig(thirteenOrphans: true, allowQuadPairs: false),
      openMelds: open,
    );
    final expected = (f['shanten'] as int) - 2 * open;
    check(
      actual == expected,
      'standard $hand open=$open actual=$actual expected=$expected',
    );
  }
  const wild = RuleConfig(
    profile: 'wildcard',
    wildcardTile: 33,
    thirteenOrphans: true,
    allowQuadPairs: false,
  );
  final random = Random(42);
  for (var n = 0; n < 20; n++) {
    final deck = [for (var i = 0; i < 33; i++) ...List.filled(4, i)]
      ..shuffle(random);
    final hand = [...deck.take(12), 33];
    var best = 99;
    for (var t = 0; t < 34; t++) {
      if (hand.where((i) => i == t).length == 4) continue;
      final assign = [...hand.take(12), t];
      best = min(
        best,
        RuleEngine.shanten(
          assign,
          rules: const RuleConfig(thirteenOrphans: true, allowQuadPairs: false),
        ),
      );
    }
    final got = RuleEngine.shanten(hand, rules: wild);
    check(got == best, 'wild brute force $got != $best hand=$hand');
  }
  final win = [0, 1, 2, 9, 10, 11, 18, 19, 20, 27, 27, 27, 31, 33];
  check(RuleEngine.isWin(win, rules: wild), 'wild pair');
  check(!RuleEngine.isWin(win, rules: const RuleConfig()), 'nonwild');
  const sc = RuleConfig(profile: 'sichuan', missingSuit: 0);
  final h = [0, 1, 2, 9, 10, 11, 12, 13, 14, 18, 19, 20, 22, 22];
  check(!RuleEngine.isWin(h, rules: sc), 'dingque prevents win');
  final rows = RuleEngine.analyze(h, rules: sc);
  check(rows.every((r) => (r['discard'] as int) < 9), 'dingque discard');
  stdout.writeln(
    '100 standard corrected fixtures, 20 exhaustive single-joker comparisons, wildcard win and Sichuan checks passed in ${watch.elapsedMilliseconds}ms',
  );
}
