import 'dart:math' as math;

/// Reconstructed from supplied CPython 3.13 bytecode. No Python runtime needed.
class MahjongEngine {
  static const orphans = [0, 8, 9, 17, 18, 26, 27, 28, 29, 30, 31, 32, 33];
  static String tileName(int i) => i < 27
      ? '${i % 9 + 1}${['万', '筒', '条'][i ~/ 9]}'
      : ['东', '南', '西', '北', '中', '发', '白'][i - 27];
  static List<int> counts(List<int> tiles) {
    final c = List.filled(34, 0);
    for (final i in tiles) {
      if (i < 0 || i >= 34) throw ArgumentError('花牌应先补花');
      c[i]++;
    }
    return c;
  }

  static void validate(List<int> hand, int open) {
    if (open < 0 ||
        open > 4 ||
        ![13, 14].contains(hand.length + 3 * open) ||
        counts(hand).any((n) => n > 4)) {
      throw ArgumentError('手牌数量或副露数量不合法');
    }
  }

  static int shanten(List<int> hand, {int openMelds = 0}) {
    validate(hand, openMelds);
    final c = counts(hand), memo = <String, int>{};
    int dfs(int m, int t, int p) {
      final key = '${c.join()}|$m,$t,$p';
      if (memo.containsKey(key)) return memo[key]!;
      final i = c.indexWhere((v) => v > 0);
      if (i < 0) {
        final mm = math.min(m, 4 - openMelds);
        return (8 - 2 * mm - math.min(t, 4 - openMelds - mm) - p).toInt();
      }
      int best = 99;
      void take(List<int> ids, int nm, int nt, int np) {
        for (final x in ids) {
          c[x]--;
        }
        best = math.min(best, dfs(nm, nt, np));
        for (final x in ids) {
          c[x]++;
        }
      }

      if (c[i] >= 3) take([i, i, i], m + 1, t, p);
      if (i < 27 && i % 9 <= 6 && c[i + 1] > 0 && c[i + 2] > 0) {
        take([i, i + 1, i + 2], m + 1, t, p);
      }
      if (c[i] >= 2) {
        if (p == 0) take([i, i], m, t, 1);
        take([i, i], m, t + 1, p);
      }
      if (i < 27 && i % 9 <= 7 && c[i + 1] > 0) take([i, i + 1], m, t + 1, p);
      if (i < 27 && i % 9 <= 6 && c[i + 2] > 0) take([i, i + 2], m, t + 1, p);
      take([i], m, t, p);
      memo[key] = best;
      return best;
    }

    var value = dfs(0, 0, 0);
    if (openMelds == 0) {
      value = math.min(
        value,
        6 -
            c.where((x) => x >= 2).length +
            math.max(0, 7 - c.where((x) => x > 0).length),
      );
      value = math.min(
        value,
        13 -
            orphans.where((i) => c[i] > 0).length -
            (orphans.any((i) => c[i] >= 2) ? 1 : 0),
      );
    }
    return value;
  }

  static bool isWin(List<int> hand, {int openMelds = 0}) {
    if (hand.length + 3 * openMelds != 14) return false;
    final c = counts(hand);
    if (c.any((n) => n > 4)) return false;
    if (openMelds == 0 &&
        (c.where((n) => n == 2).length == 7 ||
            (orphans.every((i) => c[i] > 0) &&
                orphans.any((i) => c[i] >= 2) &&
                hand.every(orphans.contains)))) {
      return true;
    }
    bool melds(int n) {
      final i = c.indexWhere((v) => v > 0);
      if (n == 0) return i < 0;
      if (i < 0) return false;
      if (c[i] >= 3) {
        c[i] -= 3;
        final ok = melds(n - 1);
        c[i] += 3;
        if (ok) return true;
      }
      if (i < 27 && i % 9 < 7 && c[i + 1] > 0 && c[i + 2] > 0) {
        c[i]--;
        c[i + 1]--;
        c[i + 2]--;
        final ok = melds(n - 1);
        c[i]++;
        c[i + 1]++;
        c[i + 2]++;
        if (ok) return true;
      }
      return false;
    }

    for (var i = 0; i < 34; i++) {
      if (c[i] < 2) continue;
      c[i] -= 2;
      final ok = melds(4 - openMelds);
      c[i] += 2;
      if (ok) return true;
    }
    return false;
  }

  static Map<int, int> improvingTiles(
    List<int> hand, {
    List<int> visible = const [],
    int openMelds = 0,
  }) {
    final base = shanten(hand, openMelds: openMelds),
        c = counts(hand),
        v = counts(visible),
        out = <int, int>{};
    for (var i = 0; i < 34; i++) {
      final left = 4 - c[i] - v[i];
      if (left > 0 && shanten([...hand, i], openMelds: openMelds) < base) {
        out[i] = left;
      }
    }
    return out;
  }

  static Map<int, int> waits(List<int> hand, {int openMelds = 0}) {
    final c = counts(hand), out = <int, int>{};
    for (var i = 0; i < 34; i++) {
      if (c[i] < 4 && isWin([...hand, i], openMelds: openMelds)) {
        out[i] = 4 - c[i];
      }
    }
    return out;
  }

  static Map<String, dynamic> risk(
    int tile,
    List<int> river, {
    bool hasMeld = false,
  }) {
    var s = 0.0;
    final e = <String>[];
    if (river.contains(tile)) {
      s -= 5;
      e.add('该家已打过此牌：对该家有强安全证据');
    }
    if (tile < 27) {
      final rank = tile % 9 + 1;
      if (river.any(
        (x) => x < 27 && x ~/ 9 == tile ~/ 9 && (x % 9 + 1 - rank).abs() == 3,
      )) {
        s -= .7;
        e.add('同花色筋线索：弱安全证据');
      }
      if (rank == 1 || rank == 9) {
        s -= .25;
        e.add('幺九牌通常连接度较低：弱结构线索');
      }
      if ((rank == 3 || rank == 7) && river.length >= 7) {
        s += .6;
        e.add('三七牌后巡保留价值上升：本地口诀弱风险线索');
      }
    }
    if (hasMeld) {
      s += 1.4;
      e.add('该家有副露：手牌形状更集中');
    }
    s += math.min(river.length, 12) * .12;
    if (river.length >= 7) e.add('巡目偏后：整体风险上升');
    if (e.isEmpty) e.add('缺少足够公开线索，按中性风险处理');
    return {
      'level': s <= -1.5
          ? '低'
          : s < 0
          ? '偏低'
          : s < 1.2
          ? '中'
          : s < 2.4
          ? '偏高'
          : '高',
      'evidence': e,
      'score_internal': double.parse(s.toStringAsFixed(2)),
    };
  }

  static List<Map<String, dynamic>> analyze(
    List<int> hand, {
    List<int> visible = const [],
    int openMelds = 0,
    List<List<int>> rivers = const [[], [], []],
    List<bool> opponentHasMeld = const [false, false, false],
  }) {
    validate(hand, openMelds);
    if (hand.length + 3 * openMelds != 14) return [];
    final own = counts(hand),
        seen = counts(visible),
        rows = <Map<String, dynamic>>[];
    for (final d in hand.toSet().toList()..sort()) {
      final rest = List<int>.from(hand)..remove(d);
      final imp = improvingTiles(rest, visible: visible, openMelds: openMelds);
      final w = waits(rest, openMelds: openMelds);
      final risks = List.generate(
        rivers.length,
        (i) => {
          'seat': i + 1,
          ...risk(
            d,
            rivers[i],
            hasMeld: i < opponentHasMeld.length && opponentHasMeld[i],
          ),
        },
      );
      rows.add({
        'discard': d,
        'tile': tileName(d),
        'shanten': shanten(rest, openMelds: openMelds),
        'ukeire': imp.values.fold(0, (a, b) => a + b),
        'improving_tiles': imp.entries
            .map((e) => {'tile': tileName(e.key), 'remaining': e.value})
            .toList(),
        'waits': w.keys
            .map(
              (i) => {
                'tile': tileName(i),
                'remaining': math.max(0, 4 - own[i] - seen[i]),
              },
            )
            .toList(),
        'opponent_risk': risks,
      });
    }
    rows.sort((a, b) {
      final s = (a['shanten'] as int).compareTo(b['shanten'] as int);
      if (s != 0) return s;
      return (b['ukeire'] as int).compareTo(a['ukeire'] as int);
    });
    return rows;
  }

  static int tilePriority(int tile, List<int> hand, {int stage = 0}) {
    final c = counts(hand);
    if (c[tile] != 1) return 7;
    if (tile >= 27) return tile <= 30 ? 0 : 1;
    if (hand.any(
      (x) =>
          x != tile &&
          x < 27 &&
          x ~/ 9 == tile ~/ 9 &&
          (x % 9 - tile % 9).abs() <= 2,
    )) {
      return 7;
    }
    final sizes = List.generate(
      3,
      (s) => hand.where((x) => x < 27 && x ~/ 9 == s).length,
    );
    final n = sizes[tile ~/ 9];
    if (n <= 2 && n == sizes.reduce(math.min) && sizes.reduce(math.max) > n) {
      return 2;
    }
    final rank = tile % 9 + 1;
    if (rank == 1 || rank == 9) return 3;
    if (rank == 2 || rank == 8) return 4;
    if (rank == 3 || rank == 7) return stage >= 1 ? 6 : 5;
    return 5;
  }

  static int riskOrder(Map<String, dynamic> row) =>
      (row['opponent_risk'] as List).fold<int>(
        0,
        (a, r) =>
            a + ({'低': 0, '偏低': 1, '中': 2, '偏高': 3, '高': 4}[r['level']] ?? 2),
      );
  static List<Map<String, dynamic>> desktopAnalyze(
    List<int> hand, {
    List<int> visible = const [],
    int openMelds = 0,
    List<List<int>> rivers = const [[], [], []],
  }) {
    final rows = analyze(
      hand,
      visible: visible,
      openMelds: openMelds,
      rivers: rivers,
    );
    if (rows.isEmpty) return rows;
    final best = rows.map((r) => r['shanten'] as int).reduce(math.min);
    final ukeire = rows
        .where((r) => r['shanten'] == best)
        .map((r) => r['ukeire'] as int)
        .reduce(math.max);
    final turns = rivers.map((r) => r.length).fold<int>(0, math.max);
    final stage = turns < 4
        ? 0
        : turns < 8
        ? 1
        : 2;
    for (final r in rows) {
      r['point_off_range'] = pointOffBand(r);
      r['close_wait'] = ukeire - (r['ukeire'] as int) <= 2;
      r['tile_priority'] = tilePriority(r['discard'], hand, stage: stage);
    }
    List<int> key(Map<String, dynamic> r) {
      final close = r['close_wait'] as bool;
      return [
        r['shanten'],
        close ? 0 : 1,
        close ? riskOrder(r) : 0,
        close ? r['tile_priority'] : 7,
        -(r['ukeire'] as int),
        riskOrder(r),
        r['discard'],
      ];
    }

    rows.sort((a, b) {
      final ka = key(a), kb = key(b);
      for (var i = 0; i < ka.length; i++) {
        final d = ka[i].compareTo(kb[i]);
        if (d != 0) return d;
      }
      return 0;
    });
    return rows;
  }

  static Map<String, dynamic> evaluate(
    List<int> hand, {
    List<int> visible = const [],
    int openMelds = 0,
    List<List<int>> rivers = const [[], [], []],
    bool selfDrawDetected = false,
  }) {
    if (selfDrawDetected) {
      return {
        'state': 'self_draw',
        'message': '请先确认自摸和牌',
        'options': <Map<String, dynamic>>[],
      };
    }
    final c = counts(hand);
    final quads = [
      for (var i = 0; i < 34; i++)
        if (c[i] == 4) i,
    ];
    if (quads.isNotEmpty) {
      return {
        'state': 'kong',
        'message': '请先处理杠或过',
        'tiles': quads,
        'options': <Map<String, dynamic>>[],
      };
    }
    final logical = hand.length + 3 * openMelds;
    if (![13, 14].contains(logical)) {
      return {
        'state': 'mismatch',
        'message':
            '手牌数量不符：摸牌前 ${13 - 3 * openMelds} 张，摸牌后 ${14 - 3 * openMelds} 张',
        'options': <Map<String, dynamic>>[],
      };
    }
    if (logical == 13) {
      final imp = improvingTiles(hand, visible: visible, openMelds: openMelds);
      return {
        'state': 'draw',
        'message': '等待摸牌',
        'shanten': shanten(hand, openMelds: openMelds),
        'ukeire': imp.values.fold<int>(0, (a, b) => a + b),
        'options': <Map<String, dynamic>>[],
      };
    }
    return {
      'state': 'discard',
      'message': '选择弃牌',
      'options': desktopAnalyze(
        hand,
        visible: visible,
        openMelds: openMelds,
        rivers: rivers,
      ).take(3).toList(),
    };
  }

  static List<int> pointOffBand(Map<String, dynamic> row) {
    final risks = row['opponent_risk'] as List;
    if (risks.isEmpty) return [0, 100];
    var safe = 1.0, unsafe = 1.0;
    const ranges = {
      '低': [.01, .03],
      '偏低': [.02, .06],
      '中': [.04, .1],
      '偏高': [.09, .18],
      '高': [.16, .3],
    };
    for (final risk in risks) {
      final r = ranges[risk['level']] ?? [.04, .1];
      safe *= 1 - r[0];
      unsafe *= 1 - r[1];
    }
    return [((1 - safe) * 100).round(), ((1 - unsafe) * 100).round()];
  }
}
