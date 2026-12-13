import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

class Region {
  final int x, y, w, h, area;
  const Region(this.x, this.y, this.w, this.h, this.area);
}

List<double> hsv(img.Pixel p) {
  final r = p.r / 255, g = p.g / 255, b = p.b / 255;
  final hi = math.max(r, math.max(g, b)),
      lo = math.min(r, math.min(g, b)),
      d = hi - lo;
  double h = 0;
  if (d > 0) {
    h = hi == r
        ? 60 * ((g - b) / d % 6)
        : hi == g
        ? 60 * ((b - r) / d + 2)
        : 60 * ((r - g) / d + 4);
  }
  if (h < 0) h += 360;
  return [h / 2, hi == 0 ? 0 : d / hi * 255, hi * 255];
}

Uint8List mask(img.Image im, List<int> lower, List<int> upper) {
  final out = Uint8List(im.width * im.height);
  for (final p in im) {
    final v = hsv(p);
    if (List.generate(
      3,
      (i) => v[i] >= lower[i] && v[i] <= upper[i],
    ).every((x) => x)) {
      out[p.y * im.width + p.x] = 1;
    }
  }
  return out;
}

List<Region> components(Uint8List mask, int w, int h) {
  final seen = Uint8List(mask.length), out = <Region>[];
  for (var i = 0; i < mask.length; i++) {
    if (mask[i] == 0 || seen[i] != 0) continue;
    final queue = <int>[i];
    seen[i] = 1;
    var x0 = i % w, x1 = x0, y0 = i ~/ w, y1 = y0;
    for (var at = 0; at < queue.length; at++) {
      final q = queue[at], x = q % w, y = q ~/ w;
      x0 = math.min(x0, x);
      x1 = math.max(x1, x);
      y0 = math.min(y0, y);
      y1 = math.max(y1, y);
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          final xx = x + dx, yy = y + dy;
          if (xx < 0 || xx >= w || yy < 0 || yy >= h) continue;
          final j = yy * w + xx;
          if (mask[j] != 0 && seen[j] == 0) {
            seen[j] = 1;
            queue.add(j);
          }
        }
      }
    }
    out.add(Region(x0, y0, x1 - x0 + 1, y1 - y0 + 1, queue.length));
  }
  return out;
}

Uint8List morph(Uint8List src, int w, int h, int size, bool dilate) {
  final out = Uint8List(src.length), anchor = size ~/ 2;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var value = dilate ? 0 : 1;
      for (var ky = 0; ky < size; ky++) {
        for (var kx = 0; kx < size; kx++) {
          final xx = x + kx - anchor, yy = y + ky - anchor;
          final v = xx < 0 || xx >= w || yy < 0 || yy >= h
              ? (dilate ? 0 : 1)
              : src[yy * w + xx];
          value = dilate ? math.max(value, v) : math.min(value, v);
        }
      }
      out[y * w + x] = value;
    }
  }
  return out;
}

bool detectSelfDraw(img.Image source) {
  final roi = img.copyCrop(
    source,
    x: (source.width * .58).floor(),
    y: (source.height * .52).floor(),
    width: (source.width * .82).floor() - (source.width * .58).floor(),
    height: (source.height * .84).floor() - (source.height * .52).floor(),
  );
  final regions = components(
    mask(roi, [4, 90, 130], [32, 255, 255]),
    roi.width,
    roi.height,
  );
  final side = math.min(source.width, source.height) * .085,
      area = source.width * source.height * .0035;
  return regions.any(
    (r) =>
        r.w >= side &&
        r.h >= side &&
        r.w / r.h >= .72 &&
        r.w / r.h <= 1.35 &&
        r.area / (r.w * r.h) >= .28 &&
        r.area >= area,
  );
}

(int?, double) readWall(img.Image source) {
  final x0 = (source.width * .34).floor(), y0 = (source.height * .24).floor();
  final roi = img.copyCrop(
    source,
    x: x0,
    y: y0,
    width: (source.width * .72).floor() - x0,
    height: (source.height * .62).floor() - y0,
  );
  var green = mask(roi, [32, 105, 105], [95, 255, 255]);
  green = morph(
    morph(green, roi.width, roi.height, 5, true),
    roi.width,
    roi.height,
    5,
    false,
  );
  final boxes = components(green, roi.width, roi.height)
      .where(
        (r) =>
            r.w / r.h >= .35 &&
            r.w / r.h <= .95 &&
            r.w >= source.width * .018 &&
            r.w <= source.width * .075 &&
            r.h >= source.height * .035 &&
            r.h <= source.height * .16,
      )
      .toList();
  double score(Region r) =>
      ((r.x + r.w / 2) / roi.width - .46).abs() +
      ((r.y + r.h / 2) / roi.height - .46).abs() * .7 +
      (r.w / r.h - .62).abs() * .25;
  if (boxes.isEmpty) return (null, 0);
  boxes.sort((a, b) => score(a).compareTo(score(b)));
  final box = boxes.first;
  final tile = img.copyCrop(
    roi,
    x: box.x,
    y: box.y,
    width: box.w,
    height: box.h,
  );
  return readWallTile(tile);
}

/// Snap a user-selected rectangle to the full counter before applying the
/// original OCR; drag selection usually includes a few pixels of background.
(int?, double) readConfiguredWall(img.Image region) {
  var green = mask(region, [32, 105, 105], [95, 255, 255]);
  green = morph(
    morph(green, region.width, region.height, 5, true),
    region.width,
    region.height,
    5,
    false,
  );
  final boxes =
      components(green, region.width, region.height)
          .where(
            (r) =>
                r.w >= 8 && r.h >= 12 && r.w / r.h >= .35 && r.w / r.h <= .95,
          )
          .toList()
        ..sort((a, b) => b.area.compareTo(a.area));
  if (boxes.isEmpty) return (null, 0);
  final r = boxes.first;
  return readWallTile(
    img.copyCrop(region, x: r.x, y: r.y, width: r.w, height: r.h),
  );
}

/// Explicit counter crop including the green border; same digit OCR as original.
(int?, double) readWallTile(img.Image tile) {
  final w = tile.width, h = tile.height;
  var white = mask(tile, [0, 0, 175], [180, 145, 255]);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      if (y < math.max(1, (h * .1).floor()) ||
          y >= (h * .82).floor() ||
          x < math.max(1, (w * .08).floor()) ||
          x >= (w * .92).floor()) {
        white[y * w + x] = 0;
      }
    }
  }
  white = morph(morph(white, w, h, 2, false), w, h, 2, true);
  final runs = <(int, int)>[];
  int? start;
  for (var x = 0; x <= w; x++) {
    var count = 0;
    if (x < w) {
      for (var y = 0; y < h; y++) {
        count += white[y * w + x];
      }
    }
    final active = count > math.max(1, (h * .035).floor());
    if (active) {
      start ??= x;
    } else if (start != null) {
      if (x - start >= math.max(2, (w * .07).floor())) runs.add((start, x));
      start = null;
    }
  }
  if (runs.length < 2 || runs.length > 3) return (null, 0);
  var number = 0;
  double worst = 0;
  const patterns = [
    [1, 1, 1, 0, 1, 1, 1],
    [0, 0, 1, 0, 0, 1, 0],
    [1, 0, 1, 1, 1, 0, 1],
    [1, 0, 1, 1, 0, 1, 1],
    [0, 1, 1, 1, 0, 1, 0],
    [1, 1, 0, 1, 0, 1, 1],
    [1, 1, 0, 1, 1, 1, 1],
    [1, 0, 1, 0, 0, 1, 0],
    [1, 1, 1, 1, 1, 1, 1],
    [1, 1, 1, 1, 0, 1, 1],
  ];
  const regions = [
    [7, 2, 21, 9],
    [2, 7, 9, 21],
    [19, 7, 26, 21],
    [7, 18, 21, 26],
    [2, 23, 9, 37],
    [19, 23, 26, 37],
    [7, 35, 21, 42],
  ];
  for (final run in runs) {
    final rows = <int>[];
    for (var y = 0; y < h; y++) {
      if (List.generate(
        run.$2 - run.$1,
        (i) => white[y * w + run.$1 + i],
      ).any((v) => v != 0)) {
        rows.add(y);
      }
    }
    if (rows.length < math.max(5, (h * .22).floor())) return (null, 0);
    final glyph = img.Image(
      width: run.$2 - run.$1,
      height: rows.last - rows.first + 1,
      numChannels: 1,
    );
    for (final p in glyph) {
      p.r = white[(p.y + rows.first) * w + p.x + run.$1] * 255;
    }
    final scaled = img.copyResize(
      glyph,
      width: 28,
      height: 44,
      interpolation: img.Interpolation.average,
    );
    final votes = regions.map((r) {
      var count = 0;
      for (var y = r[1]; y < r[3]; y++) {
        for (var x = r[0]; x < r[2]; x++) {
          if (scaled.getPixel(x, y).r > 0) count++;
        }
      }
      return count / ((r[2] - r[0]) * (r[3] - r[1]));
    }).toList();
    var best = 9.0, digit = 0;
    for (var n = 0; n < 10; n++) {
      double error = 0;
      for (var i = 0; i < 7; i++) {
        error += patterns[n][i] == 1 ? 1 - votes[i] : votes[i] * .8;
      }
      if (error < best) {
        best = error;
        digit = n;
      }
    }
    number = number * 10 + digit;
    worst = math.max(worst, best);
  }
  final confidence = (1 - worst / 5.5).clamp(0.0, 1.0);
  return (number <= 144 && confidence >= .48 ? number : null, confidence);
}
