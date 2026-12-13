import 'dart:convert';
import 'dart:io';

import 'package:mahjong_studio/engine/mahjong_engine.dart';
import 'package:mahjong_studio/engine/rule_engine.dart';
import 'package:mahjong_studio/engine/table_tracker.dart';
import 'package:mahjong_studio/recognition/joypip.dart';
import 'package:mahjong_studio/recognition/config.dart';

/// One line in, one line out. The Windows window owns the lifetime of this
/// process, including its tracker. No captured image is written to disk.
Future<void> main(List<String> args) async {
  stdout.encoding = utf8;
  final faces = JoyPipFaces(File(args.single).readAsStringSync());
  final extra = JoyPipFaces(
    File.fromUri(File(args.single).absolute.uri.resolve('joypip-windows.json'))
        .readAsStringSync(),
  );
  for (final entry in extra.samples.entries) {
    faces.samples.putIfAbsent(entry.key, () => []).addAll(entry.value);
  }
  final tracker = TableTracker();
  String? round, lastKey, lastResponse;
  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    try {
      final request = jsonDecode(line) as Map<String, dynamic>;
      if (request['round'] != round) {
        round = request['round'] as String;
        tracker.reset();
        lastKey = null;
      }
      final row = readJoyPip((
        base64Decode(request['frame'] as String),
        faces,
        request['cropped'] == true ? const NormalizedRegion(0, 0, 1, 1) : null,
      ));
      final hand = row.map((tile) => tile.id).toList();
      final enabled = row
          .where((tile) => tile.enabled)
          .map((tile) => tile.id)
          .toList();
      final suit = request['missing'] as int?;
      final rules = RuleConfig(profile: 'sichuan', missingSuit: suit);
      final after = request['after'] as String?;
      final key = jsonEncode([suit, after, hand, enabled]);
      if (key == lastKey && lastResponse != null) {
        stdout.writeln(lastResponse);
        continue;
      }
      if (hand.isEmpty) tracker.interruptContinuity();
      final observation = hand.isEmpty ? null : tracker.observe(hand);
      final open = observation?['openMelds'] as int? ?? 0;
      final Map<String, dynamic> advice;
      if (after != null) {
        advice = RuleEngine.afterWinAdvice(
          SichuanAfterWin.values.byName(after),
          hand,
          enabled,
          rules: rules,
          openMelds: open,
        );
      } else if (hand.isEmpty || suit == null) {
        advice = {
          'message': hand.isEmpty
              ? '等待完整手牌，请保持游戏窗口可见。'
              : '先在游戏里换三张，再选择与游戏相同的定缺花色。',
          'options': [],
        };
      } else {
        final melds = tracker.knownMelds
            .map((group) => List<int>.from(group['tiles']))
            .toList();
        advice = RuleEngine.evaluate(
          hand,
          rules: rules,
          openMelds: open,
          melds: melds,
          visible: melds.expand((tiles) => tiles).toList(),
          selectable: enabled,
        );
      }
      final choices = advice['options'] as List;
      final best = choices.isEmpty ? null : choices.first as Map;
      lastResponse = jsonEncode({
        'headline': best == null ? advice['message'] : '打 ${best['tile']}',
        'detail': best == null
            ? ''
            : "${best['shanten']} 向听　·　${best['ukeire']} 张有效进张",
        'hand': hand.map(MahjongEngine.tileName).join(' '),
      });
      lastKey = key;
      stdout.writeln(lastResponse);
    } catch (error) {
      lastKey = null;
      tracker.interruptContinuity();
      stdout.writeln(
        jsonEncode({
          'headline': '请核对手牌和定缺',
          'detail': error.toString(),
          'hand': '',
        }),
      );
    }
  }
}
