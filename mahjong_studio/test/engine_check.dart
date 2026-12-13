import 'dart:convert';
import 'dart:io';

import 'package:mahjong_studio/engine/mahjong_engine.dart';

void main() {
  final rows = jsonDecode(
    File('test/fixtures/engine_original.json').readAsStringSync(),
  ) as List;
  for (final c in rows) {
    final h = List<int>.from(c['hand']);
    final s = MahjongEngine.shanten(h, openMelds: c['open']);
    if (s != c['shanten']) throw StateError('$c actual=$s');
    if (MahjongEngine.isWin(h, openMelds: c['open']) != c['win']) {
      throw StateError('win mismatch');
    }
  }
  stdout.writeln('${rows.length} original bytecode fixtures passed');
}
