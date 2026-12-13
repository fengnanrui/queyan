import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_studio/engine/mahjong_engine.dart';
import 'package:mahjong_studio/engine/rule_engine.dart';
import 'package:mahjong_studio/engine/table_tracker.dart';
import 'package:mahjong_studio/recognition/recognizer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'measure public game screenshots with the application recognizer',
    () async {
      final packages = File('.dart_tool/package_config.json');
      final ort = (jsonDecode(packages.readAsStringSync())['packages'] as List)
          .firstWhere((p) => p['name'] == 'onnxruntime');
      if (Platform.isMacOS) {
        DynamicLibrary.open(
          packages.absolute.uri
              .resolve("${ort['rootUri']}/macos/libonnxruntime.1.15.1.dylib")
              .toFilePath(),
        );
      }
      final r = MahjongRecognizer();
      final dir = Directory('../recovered/public-games');
      final rows = [];
      try {
        for (final file
            in dir
                .listSync()
                .whereType<File>()
                .where((f) => f.path.endsWith('.png'))
                .toList()
              ..sort((a, b) => a.path.compareTo(b.path))) {
          final name = file.uri.pathSegments.last;
          final meta = jsonDecode(
            File(file.path.replaceAll('.png', '.json')).readAsStringSync(),
          );
          final expected = List<String>.from(meta['truth']);
          final sc = !name.startsWith('hk');
          for (final boxed in [false, true]) {
            final box = List<double>.from(
              meta['box'] ?? [.15, .855, .70, .142],
            );
            final frame = await r.recognize(
              await file.readAsBytes(),
              config: RecognitionConfig(
                profile: RecognitionProfile.generic,
                handRect: boxed
                    ? NormalizedRegion(box[0], box[1], box[2], box[3])
                    : null,
              ),
            );
            final rules = sc
                ? RuleConfig(
                    profile: 'sichuan',
                    missingSuit: name.startsWith('battle') ? 2 : 0,
                  )
                : const RuleConfig();
            final observed = frame.hand.map(MahjongEngine.tileName).toList();
            final tracked = TableTracker().observe(frame.hand);
            var state = 'waiting';
            String? suggested;
            if (frame.hand.isNotEmpty) {
              try {
                final a = RuleEngine.evaluate(
                  frame.hand,
                  rules: rules,
                  openMelds: tracked['openMelds'],
                  rivers: frame.rivers,
                );
                state = a['state'];
                suggested = (a['options'] as List).firstOrNull?['tile'];
              } on ArgumentError {
                state = 'error';
              }
            }
            final truth = expected
                .map(
                  (s) => s
                      .split('')
                      .map(
                        (c) => '一二三四五六七八九'.contains(c)
                            ? '${1 + '一二三四五六七八九'.indexOf(c)}'
                            : c == '索'
                            ? '条'
                            : c,
                      )
                      .join(),
                )
                .toList();
            expect(observed, truth, reason: "$name boxed=$boxed");
            rows.add({
              'sample': name,
              'boxed': boxed,
              'truth': truth,
              'recognized': observed,
              'exact': jsonEncode(truth) == jsonEncode(observed),
              'state': state,
              'suggested': suggested,
              'detections': frame.detections.length,
            });
          }
        }
      } finally {
        r.dispose();
      }
      File('${dir.path}/results.json')
          .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(rows));
    },
  );
}
