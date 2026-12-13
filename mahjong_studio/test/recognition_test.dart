import 'dart:ffi';
import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mahjong_studio/recognition/recognizer.dart';
import 'package:mahjong_studio/recognition/table_vision.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'geometry matches recovered desktop bytecode on 60 deterministic scenes',
    () {
      final names = [
        for (final suit in ['万', '筒', '条'])
          for (var n = 1; n <= 9; n++) '$n$suit',
        ...['东', '南', '西', '北', '中', '发', '白'],
      ];
      final cases = jsonDecode(
        File('test/fixtures/vision_geometry.json').readAsStringSync(),
      ) as List;
      for (var i = 0; i < cases.length; i++) {
        final c = cases[i];
        final ds = (c['detections'] as List).map((d) {
          final b = d['bbox'];
          return TileDetection(
            names.indexOf(d['tile']),
            d['tile'],
            (d['confidence'] as num).toDouble(),
            (b[0] as num).toDouble(),
            (b[1] as num).toDouble(),
            (b[2] as num).toDouble(),
            (b[3] as num).toDouble(),
          );
        }).toList();
        final hand = MahjongRecognizer.chooseHand(ds, 1000, 700);
        expect(
          hand.map((d) => names[d.tile!]).toList(),
          c['hand'],
          reason: 'hand $i',
        );
        expect(
          MahjongRecognizer.detectRivers(ds, hand, 1000, 700),
          c['rivers'],
          reason: 'rivers $i',
        );
      }
    },
  );
  test('pixel classifiers match original cv2 on synthetic fixtures', () {
    final cases = jsonDecode(
      File('test/fixtures/vision_pixels.json').readAsStringSync(),
    ) as List;
    for (final c in cases) {
      final image = img.decodePng(File(c['path']).readAsBytesSync())!;
      expect(detectSelfDraw(image), c['selfDraw'], reason: c['path']);
      expect(readWall(image).$1, c['wall'], reason: c['path']);
    }
  });
  test('class mapping preserves original model labels', () {
    expect(MahjongRecognizer.tileId('1B'), 18);
    expect(MahjongRecognizer.tileId('9C'), 8);
    expect(MahjongRecognizer.tileId('1F'), null);
    expect(MahjongRecognizer.tileId('WD'), 33);
  });
  test(
    'orange self-draw button respects original region and area thresholds',
    () {
      final image = img.Image(width: 640, height: 480);
      img.fillRect(
        image,
        x1: 390,
        y1: 280,
        x2: 455,
        y2: 350,
        color: img.ColorRgb8(255, 170, 0),
      );
      expect(detectSelfDraw(image), true);
      final outside = img.Image(width: 640, height: 480);
      img.fillRect(
        outside,
        x1: 20,
        y1: 20,
        x2: 85,
        y2: 90,
        color: img.ColorRgb8(255, 170, 0),
      );
      expect(detectSelfDraw(outside), false);
    },
  );
  test('unknown wall and self draw are not fabricated', () {
    final image = img.Image(width: 640, height: 480);
    expect(readWall(image).$1, null);
    expect(detectSelfDraw(image), false);
  });
  test(
    'model loads and performs real blank PNG inference',
    () async {
      if (Platform.isMacOS) {
        final config = File('.dart_tool/package_config.json');
        final packages =
            jsonDecode(config.readAsStringSync())['packages'] as List;
        final ort = packages.firstWhere((p) => p['name'] == 'onnxruntime');
        final root = config.absolute.uri.resolve('${ort['rootUri']}/');
        DynamicLibrary.open(
          root.resolve('macos/libonnxruntime.1.15.1.dylib').toFilePath(),
        );
      }
      final r = MahjongRecognizer();
      try {
        final frame = await r.recognize(
          Uint8List.fromList(img.encodePng(img.Image(width: 640, height: 480))),
        );
        expect(frame.hand, isEmpty);
        expect(frame.wallRemaining, null);
        expect(frame.selfDraw, false);
      } finally {
        r.dispose();
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
    skip: File('assets/models/weights.onnx').existsSync()
        ? false
        : 'Local ONNX model required',
  );
}
