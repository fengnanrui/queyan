import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mahjong_studio/recognition/recognizer.dart';

void main() {
  test('drag-selected counter with padding reads 88', () {
    final result = prepareConfiguredFrame((
      File('test/fixtures/wall_88_0.8.png').readAsBytesSync(),
      const RecognitionConfig(
        profile: RecognitionProfile.generic,
        wallRect: NormalizedRegion(
          .49605263157894736,
          .34912280701754383,
          .05592105263157893,
          .09561403508771932,
        ),
      ),
    ));
    expect(result.wall.$1, 88);
  });
  test('generic profile never treats orange other-app UI as self draw', () {
    final image = img.Image(width: 640, height: 480);
    img.fillRect(
      image,
      x1: 390,
      y1: 280,
      x2: 455,
      y2: 350,
      color: img.ColorRgb8(255, 170, 0),
    );
    final png = Uint8List.fromList(img.encodePng(image));
    expect(prepareFrame(png).selfDraw, true);
    final generic = prepareConfiguredFrame((
      png,
      const RecognitionConfig(profile: RecognitionProfile.generic),
    ));
    expect(generic.selfDraw, null);
    expect(generic.wall.$1, null);
  });
  test('normalized hand region preserves eight red dragons', () {
    final ds = List.generate(
      8,
      (i) => TileDetection(31, 'RD', .9, 100 + i * 30, 400, 25, 40),
    );
    final selected = MahjongRecognizer.selectConfiguredHand(
      ds,
      640,
      480,
      const RecognitionConfig(
        profile: RecognitionProfile.generic,
        handRect: NormalizedRegion(.1, .8, .8, .2),
      ),
    );
    expect(selected.length, 8);
    expect(selected.every((d) => d.tile == 31), true);
  });
  test('generic auto edge ranks playable tiles before unrelated labels', () {
    final playable = List.generate(
      13,
      (i) => TileDetection(i, '', .8, 100 + i * 30, 430, 25, 40),
    );
    final decorations = List.generate(
      14,
      (i) => TileDetection(null, 'other', .9, 100 + i * 30, 10, 25, 40),
    );
    final selected = MahjongRecognizer.selectConfiguredHand(
      [...playable, ...decorations],
      640,
      480,
      const RecognitionConfig(profile: RecognitionProfile.generic),
    );
    expect(selected, playable);
  });
  test('explicit edge ignores larger opposite group', () {
    final bottom = List.generate(
          3,
          (i) => TileDetection(i, '', .9, 100 + i * 30, 430, 25, 40),
        ),
        top = List.generate(
          6,
          (i) => TileDetection(i + 9, '', .9, 100 + i * 30, 10, 25, 40),
        );
    final selected = MahjongRecognizer.selectConfiguredHand(
      [...bottom, ...top],
      640,
      480,
      const RecognitionConfig(handEdge: HandEdge.bottom),
    );
    expect(selected.map((d) => d.tile), [0, 1, 2]);
  });
  test('config serialization and region validation', () {
    const config = RecognitionConfig(
      profile: RecognitionProfile.generic,
      handEdge: HandEdge.left,
      confidence: .6,
      wallRect: NormalizedRegion(.4, .3, .1, .2),
    );
    expect(
      RecognitionConfig.fromJson(config.toJson()).toJson(),
      config.toJson(),
    );
    expect(
      () =>
          const RecognitionConfig(handRect: NormalizedRegion(.9, .9, .2, .2))
              .validate(),
      throwsArgumentError,
    );
  });
}
