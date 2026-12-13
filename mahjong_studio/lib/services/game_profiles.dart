import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../engine/rule_engine.dart';
import '../recognition/config.dart';

class GameProfile {
  final String name, application;
  final RuleConfig rules;
  final RecognitionConfig vision;
  const GameProfile(
    this.name,
    this.rules,
    this.vision, {
    this.application = '',
  });
  Map<String, dynamic> toJson() => {
    'name': name,
    'application': application,
    'rules': rules.toJson(),
    'vision': vision.toJson(),
  };
  factory GameProfile.fromJson(Map<String, dynamic> j) => GameProfile(
    j['name'],
    RuleConfig.fromJson(Map<String, dynamic>.from(j['rules'])),
    RecognitionConfig.fromJson(Map<String, dynamic>.from(j['vision'])),
    application: j['application'] ?? '',
  );
}

class GameProfiles {
  static const joyPip = GameProfile(
    'JoyPip · 四川血战 / 血流',
    RuleConfig(profile: 'sichuan', missingSuit: 0),
    RecognitionConfig(profile: RecognitionProfile.joypip),
  );
  List<GameProfile> items = [
    const GameProfile(
      '通用麻将',
      RuleConfig(),
      RecognitionConfig(profile: RecognitionProfile.generic),
    ),
    const GameProfile(
      '四川麻将',
      RuleConfig(profile: 'sichuan', missingSuit: 0),
      RecognitionConfig(profile: RecognitionProfile.generic),
    ),
    const GameProfile(
      '红中癞子',
      RuleConfig(profile: 'wildcard', wildcardTile: 31),
      RecognitionConfig(profile: RecognitionProfile.generic),
    ),
    const GameProfile(
      '八红中',
      RuleConfig(profile: 'wildcard', wildcardTile: 31, wildcardCopies: 8),
      RecognitionConfig(profile: RecognitionProfile.generic),
    ),
    const GameProfile(
      '微乐原版兼容',
      RuleConfig(profile: 'legacy'),
      RecognitionConfig(),
    ),
    joyPip,
  ];
  int selected = 0;
  File? file;
  Future<void> load() async {
    final dir = await getApplicationSupportDirectory();
    file = File('${dir.path}/game-profiles.json');
    if (await file!.exists()) {
      final j = jsonDecode(await file!.readAsString());
      final loaded = (j['profiles'] as List)
          .map((v) => GameProfile.fromJson(Map<String, dynamic>.from(v)))
          .toList();
      if (loaded.isNotEmpty) {
        items = loaded;
        if (!items.any((p) => p.name == joyPip.name)) items.add(joyPip);
        selected = (j['selected'] as int).clamp(0, items.length - 1);
      }
    }
  }

  GameProfile get current => items[selected];
  Future<void> _writes = Future.value();

  Future<void> save() {
    final target = file;
    if (target == null) throw StateError('玩法配置尚未初始化');
    final snapshot = jsonEncode({
      'selected': selected,
      'profiles': items.map((p) => p.toJson()).toList(),
    });
    final write = _writes.then((_) async {
      await target.parent.create(recursive: true);
      final temp = File('${target.path}.tmp');
      await temp.writeAsString(snapshot, flush: true);
      await temp.rename(target.path);
    });
    _writes = write.catchError((Object _) {});
    return write;
  }
}
