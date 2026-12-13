import 'dart:io';

import 'package:mahjong_studio/engine/table_tracker.dart';

void check(bool value) {
  if (!value) throw StateError('tracker assertion failed');
}

void main() {
  final t = TableTracker();
  final before = [0, 0, 0, 0, 1, 2, 3, 9, 10, 11, 18, 19, 20, 27];
  check(t.observe(before)['state'] == 'pending_kong');
  final after = [1, 2, 3, 9, 10, 11, 18, 19, 20, 27, 27];
  var r = t.observe(after);
  check(r['openMelds'] == 1 && r['inferredOpenMelds'] == 0);
  check(t.knownMelds.length == 1);
  t.observe(after);
  check(t.knownMelds.length == 1);
  t.reset();
  r = t.observe(after);
  check(r['inferredOpenMelds'] == 1 && r['uncertainty'] == true);
  t.reset();
  check(t.knownMelds.isEmpty);
  final h = [0, 1, 2, 3, 4, 9, 10, 11, 18, 19, 20, 27, 27, 31];
  check(
    t.observeDecision(h, {
          'state': 'ready',
          'options': [
            {'discard': 31},
          ],
        }) ==
        null,
  );
  final decision = t.observeDecision(h.sublist(0, 13), {'state': 'draw'});
  check(decision?['actual_discard'] == 31);
  check(t.observeDecision(h.sublist(0, 13), {'state': 'draw'}) == null);
  stdout.writeln(
    'Kong transition, inferred meld, reset and decision pairing checks passed',
  );
}
