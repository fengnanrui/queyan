import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'config.dart';
import 'table_vision.dart';

/// Full horizontal JoyPip Sichuan table. Each reference is an 18×24 binary
/// signature; brightness is normalized separately on enabled and dim faces.
class JoyPipFaces {
  static final _bitCounts = Uint8List.fromList(
    List.generate(256, (value) {
      var count = 0;
      while (value != 0) {
        value &= value - 1;
        count++;
      }
      return count;
    }),
  );
  final Map<int, List<Uint8List>> samples;
  JoyPipFaces(String json)
    : samples = (jsonDecode(json) as Map<String, dynamic>).map(
        (k, v) => MapEntry(
          int.parse(k),
          (v as List).cast<String>().map(base64Decode).toList(),
        ),
      );

  int? identify(img.Image image, Region r, int top, List<int> background) {
    final signature = Uint8List(54);
    final threshold = background.reduce(math.max) * .33;
    for (var j = 0; j < 24; j++) {
      for (var i = 0; i < 18; i++) {
        final p = image.getPixel(
          r.x + ((i + .5) * r.w / 18).floor(),
          top + r.y + ((j + .5) * r.h / 24).floor(),
        );
        if (background[0] - p.r > threshold ||
            background[1] - p.g > threshold ||
            background[2] - p.b > threshold) {
          final bit = j * 18 + i;
          signature[bit ~/ 8] |= 128 >> (bit % 8);
        }
      }
    }
    var best = 433, next = 433;
    int? tile;
    for (final entry in samples.entries) {
      var distance = 433;
      for (final sample in entry.value) {
        var d = 0;
        for (var i = 0; i < signature.length && d < distance; i++) {
          d += _bitCounts[signature[i] ^ sample[i]];
        }
        distance = math.min(distance, d);
      }
      if (distance < best) {
        next = best;
        best = distance;
        tile = entry.key;
      } else {
        next = math.min(next, distance);
      }
    }
    if (tile != null && tile < 9 && best <= 48) {
      // Every characters tile shares the large lower 萬 glyph. Compare the
      // upper numeral separately so its identity survives subpixel scaling.
      var first = 217, second = 217;
      int? number;
      for (final entry in samples.entries.where((e) => e.key < 9)) {
        var distance = 217;
        for (final sample in entry.value) {
          var d = 0;
          for (var i = 0; i < 27 && d < distance; i++) {
            d += _bitCounts[signature[i] ^ sample[i]];
          }
          distance = math.min(distance, d);
        }
        if (distance < first) {
          second = first;
          first = distance;
          number = entry.key;
        } else {
          second = math.min(second, distance);
        }
      }
      return first <= 24 && second > first + 1 ? number : null;
    }
    // Allow a dim or scaled face a larger distance only when the next
    // closest tile is clearly different.
    if (best > 48 || (best > 38 && next - best < 20) || next <= best + 2) {
      return null;
    }
    if (tile == 21 || tile == 22) {
      // The center stalk on five bamboo is red, including on a dimmed face.
      var red = 0, total = 0;
      for (var y = r.h ~/ 4; y < 3 * r.h ~/ 4; y++) {
        for (var x = (r.w * .35).floor(); x < (r.w * .65).floor(); x++) {
          final p = image.getPixel(r.x + x, top + r.y + y);
          if (p.r - p.g > 16 && p.r - p.b > 12) red++;
          total++;
        }
      }
      if (total == 0) return null;
      return red / total > .09 ? 22 : 21;
    }
    return tile;
  }
}

typedef JoyPipTile = ({int id, bool enabled, Region box});

List<JoyPipTile> readJoyPip((Uint8List, JoyPipFaces, NormalizedRegion?) args) {
  final image = img.decodeImage(args.$1);
  if (image == null) throw const FormatException('无法读取图片');
  final rect = args.$3;
  final top = ((rect?.y ?? .72) * image.height).floor();
  final end = rect == null
      ? image.height
      : ((rect.y + rect.height) * image.height).ceil().clamp(
          top + 1,
          image.height,
        );
  final left = ((rect?.x ?? 0) * image.width).floor();
  final right = rect == null
      ? image.width
      : ((rect.x + rect.width) * image.width).ceil().clamp(
          left + 1,
          image.width,
        );
  final w = image.width, h = end - top;
  final mask = Uint8List(w * h);
  final pixel = image.getPixel(left, top);
  for (var y = 0; y < h; y++) {
    for (var x = left; x < right; x++) {
      final p = image.getPixel(x, y + top, pixel);
      final low = math.min(p.r, math.min(p.g, p.b)),
          high = math.max(p.r, math.max(p.g, p.b));
      if (low > 85 && high - low < 26) mask[y * w + x] = 1;
    }
  }
  // On scaled captures a gray seam can connect two neighboring faces.
  // Retry segmentation only if no complete hand survived the original mask.
  final row = _readRow(image, args.$2, mask, top, h, rect != null);
  if (row.isNotEmpty) return row;
  for (var i = 0; i < mask.length; i++) {
    if (mask[i] == 0) continue;
    final p = image.getPixel(i % w, top + i ~/ w, pixel);
    if (math.min(p.r, math.min(p.g, p.b)) <= 95) mask[i] = 0;
  }
  return _readRow(image, args.$2, mask, top, h, rect != null);
}

List<JoyPipTile> _readRow(
  img.Image image,
  JoyPipFaces faces,
  Uint8List mask,
  int top,
  int h,
  bool cropped,
) {
  final w = image.width;
  final boxes =
      components(mask, w, h)
          .where(
            (r) =>
                r.w > w * .02 &&
                r.w < w * .085 &&
                r.h / r.w > 1.12 &&
                r.h / r.w < 1.65 &&
                r.area > r.w * r.h * .35 &&
                (cropped || top + r.y > image.height * .78),
          )
          .toList()
        ..sort((a, b) => a.x.compareTo(b.x));
  // Public discards, melds and seat icons may enter the bottom crop on
  // narrower windows. A concealed row has a common baseline and tile size.
  List<Region> aligned = const [];
  for (final anchor in boxes) {
    final peers = boxes
        .where(
          (other) =>
              (other.w - anchor.w).abs() <= anchor.w * .14 &&
              (other.h - anchor.h).abs() <= anchor.h * .19 &&
              (other.y - anchor.y).abs() <= anchor.h * .40,
        )
        .toList();
    if (peers.length > aligned.length) aligned = peers;
  }
  if (aligned.isEmpty || aligned.length > 14 || aligned.length % 3 == 0) {
    return [];
  }
  for (var i = 1; i < aligned.length; i++) {
    if (aligned[i].x - aligned[i - 1].x > aligned[i - 1].w * 1.8) return [];
  }
  // The results dialog can show another player's complete hand inside
  // the bottom strip. Its miniature tiles sit on a navy panel on both
  // sides, unlike the purple table. Keep small hands on wide tables.
  bool onResultsPanel(int x, Region tile) {
    if (x < 0 || x >= w) return false;
    final p = image.getPixel(x, top + tile.y + tile.h ~/ 2);
    return p.r < 35 && p.g > p.r && p.b > p.g && p.b < 62;
  }

  final first = aligned.first;
  final last = aligned.last;
  if (first.w < w * .03 &&
      onResultsPanel(first.x - first.w ~/ 3, first) &&
      onResultsPanel(last.x + last.w + last.w ~/ 3, last)) {
    return [];
  }
  final row = <JoyPipTile>[];
  for (final r in aligned) {
    final bg = [0, 0, 0];
    for (var j = 1; j < 4; j++) {
      for (var i = 1; i < 5; i++) {
        final p = image.getPixel(
          r.x + ((i + .5) * r.w / 18).floor(),
          top + r.y + ((j + .5) * r.h / 24).floor(),
        );
        bg[0] = math.max(bg[0], p.r.toInt());
        bg[1] = math.max(bg[1], p.g.toInt());
        bg[2] = math.max(bg[2], p.b.toInt());
      }
    }
    final id = faces.identify(image, r, top, bg);
    if (id == null) return [];
    row.add((
      id: id,
      enabled: bg.reduce(math.max) > 185,
      box: Region(r.x, r.y + top, r.w, r.h, r.area),
    ));
  }
  return row;
}
