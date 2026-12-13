import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_studio/recognition/recognizer.dart';
import 'package:mahjong_studio/engine/rule_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final screenshot = File('../recovered/rounds/battle/006.png');
  test('JoyPip separates a bright one bamboo from dim seven dots', () async {
    final r = MahjongRecognizer();
    try {
      final f = await r.recognize(
        screenshot.readAsBytesSync(),
        config: const RecognitionConfig(profile: RecognitionProfile.joypip),
      );
      expect(f.hand, [1, 2, 4, 4, 6, 7, 8, 12, 12, 14, 15, 15, 15, 18]);
      expect(f.selectable, [18]);
      final decision = RuleEngine.evaluate(
        f.hand,
        rules: const RuleConfig(profile: 'sichuan', missingSuit: 2),
        selectable: f.selectable,
      );
      expect((decision['options'] as List).map((r) => r['discard']), [18]);
      final waiting = RuleEngine.evaluate(
        f.hand,
        rules: const RuleConfig(profile: 'sichuan', missingSuit: 2),
        selectable: [],
      );
      expect(waiting['options'], isEmpty);
    } finally {
      r.dispose();
    }
  }, skip: screenshot.existsSync() ? false : 'Local round screenshot required');
}
