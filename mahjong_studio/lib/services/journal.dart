import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class Journal {
  final List<Map<String, dynamic>> entries = [];
  File? _file;
  Future<void> _writes = Future.value();
  int skippedRecords = 0;

  Future<void> load() async {
    final dir = await getApplicationSupportDirectory();
    final file = File('${dir.path}/replay.jsonl');
    final records = <Map<String, dynamic>>[];
    var skipped = 0;
    if (await file.exists()) {
      final bytes = await file.readAsBytes();
      var start = 0;
      for (var i = 0; i <= bytes.length; i++) {
        if (i < bytes.length && bytes[i] != 10) continue;
        try {
          final line = utf8.decode(bytes.sublist(start, i)).trim();
          if (line.isNotEmpty) {
            final entry = jsonDecode(line);
            if (entry is Map<String, dynamic> && _canDisplay(entry)) {
              records.add(entry);
            } else {
              skipped++;
            }
          }
        } on FormatException {
          skipped++;
        }
        start = i + 1;
      }
    }
    entries
      ..clear()
      ..addAll(records);
    skippedRecords = skipped;
    _file = file;
  }

  static bool _canDisplay(Map<String, dynamic> entry) {
    bool tile(dynamic t) => t is int && t >= 0 && t < 34;
    final hand = entry['hand'];
    return entry['time'] is String &&
        DateTime.tryParse(entry['time']) != null &&
        (hand == null || hand is List && hand.every(tile)) &&
        (entry['actualDiscard'] == null || tile(entry['actualDiscard']));
  }

  Future<void> append(Map<String, dynamic> entry) {
    final file = _file;
    if (file == null) throw StateError('复盘尚未初始化');
    final line = jsonEncode({
      ...entry,
      'time': DateTime.now().toIso8601String(),
    });
    final write = _writes.then((_) async {
      await file.parent.create(recursive: true);
      final handle = await file.open(mode: FileMode.append);
      try {
        final length = await handle.length();
        if (length > 0) {
          await handle.setPosition(length - 1);
          final last = await handle.readByte();
          await handle.setPosition(length);
          if (last != 10) await handle.writeByte(10);
        }
        await handle.writeString('$line\n');
        await handle.flush();
      } finally {
        await handle.close();
      }
      entries.add(jsonDecode(line) as Map<String, dynamic>);
    });
    _writes = write.catchError((Object _) {});
    return write;
  }

  String export() => entries.map(jsonEncode).join('\n');
}
