import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_studio/engine/mahjong_engine.dart';
import 'package:mahjong_studio/engine/rule_engine.dart';
import 'package:mahjong_studio/engine/table_tracker.dart';
import 'package:mahjong_studio/main.dart';
import 'package:mahjong_studio/recognition/recognizer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final phase in ['exchange', 'discard']) {
    test('安卓 WebView $phase 读到与游戏一致的手牌', () async {
      final reader = MahjongRecognizer();
      addTearDown(reader.dispose);
      final base = '../recovered/android-joypip/$phase';
      final names = (jsonDecode(File('$base.json').readAsStringSync()) as List)
          .cast<String>();
      final frame = await reader.recognize(
        File('$base.png').readAsBytesSync(),
        config: const RecognitionConfig(profile: RecognitionProfile.joypip),
      );
      expect(
        frame.hand,
        names.map(
          (name) => '万筒索'.indexOf(name[1]) * 9 + '一二三四五六七八九'.indexOf(name[0]),
        ),
      );
    });
  }
  for (final (mode, game) in [
    (SichuanAfterWin.battle, 1),
    (SichuanAfterWin.flow, 2),
  ]) {
    test('本人和牌后继续至终局 ${mode.name}', () async {
      final reader = MahjongRecognizer();
      addTearDown(reader.dispose);
      final dir = Directory('../recovered/postwin/${mode.name}/game-$game');
      final files =
          dir
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.json'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      final walls = <int>{};
      for (final file in files) {
        final observed = jsonDecode(file.readAsStringSync()) as Map;
        if (observed['iswon'] != true) continue;
        walls.add(observed['wall'] as int);
        final frame = await reader.recognize(
          File(file.path.replaceAll('.json', '.png')).readAsBytesSync(),
          config: const RecognitionConfig(profile: RecognitionProfile.joypip),
        );
        final result = RuleEngine.afterWinAdvice(
          mode,
          frame.hand,
          frame.selectable,
          rules: const RuleConfig(profile: 'sichuan', missingSuit: 2),
          openMelds: (14 - frame.hand.length) ~/ 3,
        );
        expect(result['state'], 'post_win');
        expect(result['options'], isEmpty);
      }
      expect(walls.length, greaterThan(1));
      final end = jsonDecode(files.last.readAsStringSync()) as Map;
      expect(end['end'], true);
      expect(end['text'], contains('终局排名'));
      if (mode == SichuanAfterWin.flow) {
        expect(end['wall'], 0);
        expect(
          (end['text'] as String).split("${end['self']} 和 ").length - 1,
          2,
        );
      }
    });
  }
  for (final mode in ['battle', 'flow']) {
    test('replay the complete JoyPip $mode game', () async {
      final dir = Directory('../recovered/rounds-verify/$mode');
      final frames = File('${dir.path}/play.jsonl')
          .readAsLinesSync()
          .map((line) => jsonDecode(line) as Map<String, dynamic>)
          .toList();
      expect(frames.first['kind'], '换三张');
      expect(frames.last['kind'], '结算');
      expect(
        File('${dir.path}/final.txt').readAsStringSync(),
        contains('终局排名'),
      );
      final recognizer = MahjongRecognizer();
      final tracker = TableTracker();
      var missing = 0, played = 0;
      final timings = <int>[];
      try {
        for (final e in frames) {
          final elapsed = Stopwatch()..start();
          final frame = await recognizer.recognize(
            File('${dir.path}/${e['id']}.png').readAsBytesSync(),
            config: const RecognitionConfig(profile: RecognitionProfile.joypip),
          );
          if (e['kind'] == '等待读取' && frame.hand.isEmpty) {
            tracker.interruptContinuity();
            continue;
          }
          expect(
            frame.hand.map(MahjongEngine.tileName),
            e['truth'],
            reason: '$mode frame ${e['id']}',
          );
          if (e['kind'] == '定缺') missing = e['missing'];
          if (e['kind'] == '换三张' || e['kind'] == '定缺') continue;
          final observation = tracker.observe(frame.hand);
          final result = evaluateSnapshot({
            'hand': frame.hand,
            'rules': RuleConfig(
              profile: 'sichuan',
              missingSuit: missing,
            ).toJson(),
            'open': observation['openMelds'],
            'melds': <List<int>>[],
            'rivers': frame.rivers,
            'visible': <int>[],
            'selfDraw': false,
            'selectable': frame.selectable,
          });
          if (e['kind'] == '出牌') {
            timings.add(elapsed.elapsedMilliseconds);
            played++;
            final options = result['options'] as List;
            expect(
              options.first['tile'],
              e['action'],
              reason: '$mode frame ${e['id']}',
            );
            expect(frame.selectable, contains(options.first['discard']));
          } else if (e['kind'] == '结算') {
            expect(result['options'], isEmpty);
          }
        }
        timings.sort();
        printOnFailure('各步耗时 $timings');
        stdout.writeln(
          '$mode 截图读取至建议 $played 次，P50 ${timings[7]} ms，P95 ${timings[15]} ms',
        );
        expect(played, 16);
      } finally {
        recognizer.dispose();
      }
    });
  }
}
