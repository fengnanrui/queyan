
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mahjong_studio/recognition/recognizer.dart';

void main() {
  test('CPU pipeline timings', () {
    for (final size in [
      [640, 480],
      [1920, 1080],
    ]) {
      final bytes = Uint8List.fromList(
        img.encodePng(img.Image(width: size[0], height: size[1])),
      );
      final clock = Stopwatch()..start();
      prepareFrame(bytes);
      debugPrint(
        '${size[0]}x${size[1]} preprocess+wall+selfDraw: ${clock.elapsedMilliseconds}ms (test JIT)',
      );
    }
  });
}
