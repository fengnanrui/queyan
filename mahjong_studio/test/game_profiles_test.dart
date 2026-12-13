import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_studio/services/game_profiles.dart';
import 'package:mahjong_studio/engine/table_tracker.dart';
import 'package:mahjong_studio/engine/rule_engine.dart';
import 'package:mahjong_studio/recognition/config.dart';
import 'package:mahjong_studio/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('per-app rules and normalized regions survive reopening', () async {
    final dir = await Directory.systemTemp.createTemp('queyan-profiles-');
    addTearDown(() => dir.delete(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
    final profiles = GameProfiles();
    await profiles.load();
    profiles.items.add(
      const GameProfile(
        '测试牌桌',
        RuleConfig(profile: 'wildcard', wildcardTile: 31, wildcardCopies: 8),
        RecognitionConfig(
          profile: RecognitionProfile.generic,
          handEdge: HandEdge.left,
          handRect: NormalizedRegion(.1, .2, .3, .4),
        ),
        application: '测试应用',
      ),
    );
    profiles.selected = profiles.items.length - 1;
    await profiles.save();
    final reopened = GameProfiles();
    await reopened.load();
    expect(reopened.current.toJson(), profiles.current.toJson());
    reopened.selected = 1;
    final pending = reopened.save();
    reopened.selected = 2;
    final second = reopened.save();
    reopened.selected = 1;
    await Future.wait([pending, second, reopened.save()]);
    final third = GameProfiles();
    await third.load();
    expect(third.current.rules.profile, 'sichuan');
    expect(third.items.last.rules.wildcardCopies, 8);
  });
  test('wildcard observations never infer four jokers as a kong', () {
    final tracker = TableTracker();
    final hand = [0, 1, 2, 9, 10, 11, 18, 19, 20, 31, 31, 31, 31, 31];
    final observation = tracker.observe(
      hand,
      wildcardTile: 31,
      wildcardCopies: 8,
    );
    expect(observation['state'], 'ready');
    expect(observation['openMelds'], 0);
    expect(
      tracker.observe(
        hand.take(13).toList(),
        wildcardTile: 31,
        wildcardCopies: 8,
      )['state'],
      'draw',
    );
  });
  test('UI evaluation uses selected Sichuan rule and recorded melds', () {
    final result = evaluateSnapshot({
      'hand': [0, 1, 2, 9, 10, 11, 12, 13, 14, 18, 19, 20, 22, 22],
      'open': 0,
      'melds': <List<int>>[],
      'visible': <int>[],
      'rivers': [<int>[], <int>[], <int>[]],
      'selfDraw': false,
      'rules': const RuleConfig(profile: 'sichuan', missingSuit: 0).toJson(),
    });
    expect(
      (result['options'] as List).every((r) => (r['discard'] as int) < 9),
      isTrue,
    );
    expect(result['options'], isNotEmpty);
  });
}
