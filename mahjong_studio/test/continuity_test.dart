import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_studio/engine/table_tracker.dart';
import 'package:mahjong_studio/services/journal.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('a concealed quad does not erase an earlier open meld', () {
    final tracker = TableTracker();
    final result = tracker.observe([0, 0, 0, 0, 2, 3, 4, 10, 11, 12, 14]);
    expect(result['openMelds'], 1);
    expect(result['uncertainty'], true);
    tracker.observe([2, 3, 4, 10, 11, 12, 14, 15]);
    expect(tracker.knownMelds.single['tiles'], [0, 0, 0, 0]);
  });

  test('a second quad does not hide the first declared kong', () {
    final tracker = TableTracker();
    tracker.observe([0, 0, 0, 0, 1, 1, 1, 1, 2, 3, 4, 5, 6, 7]);
    tracker.observe([1, 1, 1, 1, 2, 3, 4, 5, 6, 7, 8]);
    expect(tracker.knownMelds.single['tiles'], [0, 0, 0, 0]);
  });

  test(
    'truncated journal survives reopening and overlapping appends',
    () async {
      final dir = await Directory.systemTemp.createTemp('queyan-replay-');
      addTearDown(() => dir.delete(recursive: true));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => dir.path,
          );
      final file = File('${dir.path}/replay.jsonl');
      final original = [
        ...utf8.encode('{"time":"2026-12-01","id":0}\n{}\n'),
        0xe9,
      ];
      await file.writeAsBytes(original);
      final journal = Journal();
      await journal.load();
      expect(journal.skippedRecords, 2);
      await Future.wait([
        for (var i = 1; i <= 12; i++) journal.append({'id': i}),
      ]);
      await journal.load();
      expect(journal.entries.map((e) => e['id']), List.generate(13, (i) => i));
      expect((await file.readAsBytes()).take(original.length), original);
      expect(journal.skippedRecords, 2);
    },
  );

  test(
    'frame gaps and incompatible observations cannot confirm a discard or kong',
    () {
      final tracker = TableTracker();
      final hand = [0, 0, 0, 0, 1, 2, 3, 9, 10, 11, 18, 19, 20, 27];
      final after = [...hand.skip(4), 27];
      tracker.observe(hand);
      tracker.interruptContinuity();
      tracker.observe(after);
      expect(tracker.knownMelds, isEmpty);
      tracker.observe(hand);
      tracker.observe([...after.skip(1), 25]);
      expect(tracker.knownMelds, isEmpty);
      tracker.observe(hand);
      tracker.observe(after);
      tracker.interruptContinuity();
      expect(tracker.knownMelds, hasLength(1));
      tracker.reset();
      tracker.observeDecision(hand, {'state': 'ready'});
      tracker.interruptContinuity();
      expect(
        tracker.observeDecision(hand.sublist(1), {'state': 'draw'}),
        isNull,
      );
      tracker.observeDecision(hand, {'state': 'ready'});
      tracker.observeDecision([...hand.skip(2), 25], {'state': 'draw'});
      expect(
        tracker.observeDecision(hand.sublist(1), {'state': 'draw'}),
        isNull,
      );
    },
  );
}
