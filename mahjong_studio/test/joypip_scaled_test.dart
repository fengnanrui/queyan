import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mahjong_studio/engine/mahjong_engine.dart';
import 'package:mahjong_studio/recognition/config.dart';
import 'package:mahjong_studio/recognition/joypip.dart';

void main() {
  test('gray seam between adjacent faces does not merge two tiles', () {
    final faces = JoyPipFaces(
      File('assets/models/joypip-faces.json').readAsStringSync(),
    );
    final table = img.Image(width: 800, height: 400);
    final ids = [9, 9, 10, 10, 11, 11, 12, 12, 13, 13, 14, 14, 15, 15];
    for (final (i, id) in ids.indexed) {
      final x = 100 + 38 * i;
      img.fillRect(
        table,
        x1: x,
        y1: 330,
        x2: x + 35,
        y2: 377,
        color: img.ColorRgb8(245, 245, 245),
      );
      final bits = faces.samples[id]!.first;
      for (var bit = 0; bit < 432; bit++) {
        if (bits[bit ~/ 8] & (128 >> (bit % 8)) != 0) {
          table.setPixelRgb(
            x + 2 * (bit % 18) + 1,
            331 + 2 * (bit ~/ 18),
            20,
            30,
            90,
          );
        }
      }
    }
    for (final x in [326, 327]) {
      table.setPixelRgb(x, 342, 91, 91, 91);
    }
    final row = readJoyPip((img.encodePng(table), faces, null));
    expect(row.map((tile) => tile.id), ids);
    expect(row.every((tile) => tile.enabled), isTrue);

    // A results dialog can fit an entire miniature row in the hand strip.
    // At the same scale on a purple table it must remain readable.
    final wide = img.Image(width: 1500, height: 400);
    final tiles = img.copyCrop(table, x: 100, y: 330, width: 530, height: 48);
    for (final panel in [false, true]) {
      img.fill(
        wide,
        color: panel ? img.ColorRgb8(18, 27, 42) : img.ColorRgb8(46, 40, 72),
      );
      img.compositeImage(wide, tiles, dstX: 480, dstY: 330);
      final result = readJoyPip((img.encodePng(wide), faces, null));
      expect(result.map((tile) => tile.id), panel ? <int>[] : ids);
    }
  });

  final folder = Directory('../recovered/native/android');
  for (final mode in ['battle', 'flow']) {
    final record = File('${folder.path}/$mode.json');
    test(
      'Android scaled $mode frames preserve every tile and its order',
      () {
        final faces = JoyPipFaces(
          File('assets/models/joypip-faces.json').readAsStringSync(),
        );
        final history = jsonDecode(record.readAsStringSync()) as List;
        final failures = <String>[];
        for (final (i, event) in history.indexed) {
          if (event['kind'] != '出牌') continue;
          final name = 'mac-$mode-${(i + 1).toString().padLeft(3, "0")}.png';
          final bytes = File('${folder.path}/$name').readAsBytesSync();
          final row = readJoyPip((bytes, faces, null));
          final image = img.decodePng(bytes)!;
          final top = (image.height * .72).floor();
          final strip = img.copyCrop(
            image,
            x: 0,
            y: top,
            width: image.width,
            height: image.height - top,
          );
          final cropped = readJoyPip((
            img.encodePng(strip),
            faces,
            const NormalizedRegion(0, 0, 1, 1),
          ));
          expect(
            cropped.map((tile) => (tile.id, tile.enabled)),
            row.map((tile) => (tile.id, tile.enabled)),
            reason: name,
          );
          if (row.map((t) => MahjongEngine.tileName(t.id)).join(' ') !=
              (event['names'] as List).join(' ')) {
            failures.add(name);
          }
        }
        expect(failures, isEmpty);
      },
      skip: record.existsSync()
          ? false
          : 'Requires local Android screen captures',
    );
  }
}
