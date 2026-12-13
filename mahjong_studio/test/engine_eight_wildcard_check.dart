import 'dart:io';

import 'package:mahjong_studio/engine/rule_engine.dart';

void check(bool x, String m) {
  if (!x) throw StateError(m);
}

void rejects(void Function() f, String m) {
  try {
    f();
  } on ArgumentError {
    return;
  }
  throw StateError('Expected reject: $m');
}

void main() {
  const r = RuleConfig(
    profile: 'wildcard',
    wildcardTile: 31,
    wildcardCopies: 8,
  );
  const four = RuleConfig(profile: 'wildcard', wildcardTile: 31);
  final h = [0, 3, 6, 9, 12, 15, 18, ...List.filled(6, 31)];
  check(RuleEngine.shanten(h, rules: r) == 0, 'six wild ready');
  check(RuleEngine.waits(h, rules: r)[31] == 2, 'two red centers left');
  check(
    RuleEngine.waits(h, rules: r, visible: [31])[31] == 1,
    'visible red center deducted',
  );
  check(
    RuleEngine.improvingTiles(h, rules: r, visible: [31])[31] == 1,
    'ukeire red center deducted',
  );
  check(
    RuleEngine.isWin([0, 3, 6, 9, 12, 15, ...List.filled(8, 31)], rules: r),
    'eight wild win',
  );
  rejects(() => RuleEngine.shanten(h, rules: four), 'four copies capacity');
  rejects(
    () => RuleEngine.shanten([0, 3, 6, 9, ...List.filled(9, 31)], rules: r),
    'nine wild',
  );
  rejects(
    () => RuleEngine.validateTiles(List.filled(5, 0), rules: r),
    'ordinary still four',
  );
  rejects(
    () => RuleEngine.validateTiles([...h, 31, 31, 31], rules: r),
    'visible combined overflow',
  );
  check(RuleConfig.fromJson(r.toJson()).wildcardCopies == 8, 'roundtrip');
  check(
    RuleConfig.fromJson({'profile': 'wildcard', 'wildcardTile': 31})
            .wildcardCopies ==
        4,
    'old config default',
  );
  final rows = RuleEngine.analyze([...h, 20], rules: r);
  check(
    rows.every(
      (x) => (x['improving_tiles'] as List)
          .where((t) => t['tile'] == '中')
          .every((t) => t['remaining'] == 2),
    ),
    'discard keeps wildcard availability correct',
  );
  stdout.writeln(
    '8-copy wildcard validation, win, waits, ukeire, overflow and config tests passed',
  );
}
