import 'dart:convert';

import 'mahjong_engine.dart';

/// In-memory table state. Reset whenever switching source/round to avoid
/// associating observations from unrelated games.
class TableTracker {
  final List<Map<String, dynamic>> _known = [];
  List<int>? _pendingHand;
  Map<String, dynamic>? _decision;
  String? _signature;
  void reset() {
    _known.clear();
    interruptContinuity();
  }

  void interruptContinuity() {
    _pendingHand = null;
    _decision = null;
    _signature = null;
  }

  List<Map<String, dynamic>> get knownMelds =>
      _known.map((m) => {...m, 'tiles': List<int>.from(m['tiles'])}).toList();

  /// Explicit user corrections replace inferred groups and pending transitions.
  void setKnownMelds(List<Map<String, dynamic>> groups) {
    if (groups.length > 4) throw ArgumentError('最多四组副露');
    for (final g in groups) {
      final t = List<int>.from(g['tiles']);
      MahjongEngine.counts(t);
      final kind = g['kind'];
      final valid = kind == '杠'
          ? t.length == 4 && t.toSet().length == 1
          : kind == '碰'
          ? t.length == 3 && t.toSet().length == 1
          : kind == '吃'
          ? t.length == 3 &&
                (List<int>.from(t)..sort()).asMap().entries.every(
                  (e) => e.value == t.reduce((a, b) => a < b ? a : b) + e.key,
                ) &&
                t.every((i) => i < 27 && i ~/ 9 == t.first ~/ 9)
          : false;
      if (!valid) throw ArgumentError('副露牌型不合法');
    }
    _known
      ..clear()
      ..addAll(groups.map((g) => {...g, 'tiles': List<int>.from(g['tiles'])}));
    interruptContinuity();
  }

  Map<String, dynamic> observe(
    List<int> hand, {
    int? wildcardTile,
    int wildcardCopies = 4,
  }) {
    final counts = MahjongEngine.counts(hand);
    if (List.generate(
      34,
      (i) => counts[i] > (i == wildcardTile ? wildcardCopies : 4),
    ).any((v) => v)) {
      interruptContinuity();
      return {
        'state': 'mismatch',
        'inferredOpenMelds': 0,
        'openMelds': _known.length,
        'knownMelds': knownMelds,
        'uncertainty': true,
        'message': '单种牌超过四张',
      };
    }
    final quad = List.generate(
      34,
      (i) => i,
    ).where((i) => i != wildcardTile && counts[i] == 4).firstOrNull;
    // Resolve the previous frame before tracking any remaining quads.
    final previous = _pendingHand;
    _pendingHand = quad == null ? null : counts;
    if (previous != null) {
      final removed = previous.fold<int>(0, (a, b) => a + b) - hand.length;
      final declared = previous
          .asMap()
          .keys
          .where((i) => previous[i] == 4 && counts[i] == 0 && i != wildcardTile)
          .firstOrNull;
      if (declared != null &&
          [3, 4].contains(removed) &&
          hand.isNotEmpty &&
          hand.length % 3 != 0 &&
          hand.length + 3 * (_known.length + 1) <= 14 &&
          previous.asMap().entries.every(
            (e) => e.key == declared || counts[e.key] >= e.value,
          )) {
        _known.add({
          'kind': '杠',
          'tiles': List.filled(4, declared),
          'summary': '自动识别杠 ${MahjongEngine.tileName(declared)}',
          'automatic': true,
        });
      }
    }
    var inferred = 0;
    var logical = hand.length + 3 * _known.length;
    if (![13, 14].contains(logical)) {
      final candidates = [
        for (var extra = 1; extra <= 4; extra++)
          if ([13, 14].contains(hand.length + 3 * (_known.length + extra)))
            extra,
      ];
      if (candidates.length == 1) {
        inferred = candidates.single;
        logical = hand.length + 3 * (_known.length + inferred);
      }
    }
    return {
      'pendingTile': ?quad,
      'state': quad != null
          ? 'pending_kong'
          : logical == 13
          ? 'draw'
          : logical == 14
          ? 'ready'
          : 'mismatch',
      'inferredOpenMelds': inferred,
      'openMelds': _known.length + inferred,
      'knownMelds': knownMelds,
      'uncertainty': inferred > 0 || ![13, 14].contains(logical),
      'message': inferred > 0 ? '按张数推断 $inferred 组副露，牌种未知，进张仅供参考' : '',
    };
  }

  /// Original journal pairing: distinct ready-hand/options signature is saved;
  /// a later 13-logical-tile observation pairs only a single removal, no adds.
  /// Returns a decision to persist, never writes files itself.
  Map<String, dynamic>? observeDecision(
    List<int> hand,
    Map<String, dynamic> payload, {
    int openMelds = 0,
    int? publicTileCount,
    int? riverTileCount,
  }) {
    final state = payload['state'];
    if (hand.isEmpty || !['ready', 'discard', 'draw'].contains(state)) {
      _decision = null;
      _signature = null;
      return null;
    }
    final logical = hand.length + 3 * openMelds;
    if (['ready', 'discard'].contains(state) && logical == 14) {
      final options = (payload['options'] as List?) ?? [];
      final signature = jsonEncode([
        (List<int>.from(hand)..sort()),
        options
            .map((o) => [o['discard'], o['ukeire'], o['point_off_range']])
            .toList(),
      ]);
      if (signature != _signature) {
        _decision = {
          'hand': List<int>.from(hand),
          'options': jsonDecode(jsonEncode(options)),
          'public_tile_count': publicTileCount,
          'river_tile_count': riverTileCount,
        };
        _signature = signature;
      }
      return null;
    }
    if (logical != 13 || _decision == null) return null;
    final before = MahjongEngine.counts(List<int>.from(_decision!['hand'])),
        after = MahjongEngine.counts(hand);
    final removed = <int>[], added = <int>[];
    for (var i = 0; i < 34; i++) {
      for (var n = 0; n < before[i] - after[i]; n++) {
        removed.add(i);
      }
      for (var n = 0; n < after[i] - before[i]; n++) {
        added.add(i);
      }
    }
    if (removed.length != 1 || added.isNotEmpty) {
      _decision = null;
      _signature = null;
      return null;
    }
    final record = {
      'type': 'decision',
      'hand_before': _decision!['hand'],
      'recommendations': _decision!['options'],
      'actual_discard': removed.single,
      'public_tile_count': _decision!['public_tile_count'],
      'river_tile_count': _decision!['river_tile_count'],
    };
    _decision = null;
    _signature = null;
    return record;
  }
}
