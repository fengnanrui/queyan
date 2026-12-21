import 'dart:math' as math;

import 'mahjong_engine.dart';

class RuleConfig {
  final String profile;
  final int? wildcardTile, missingSuit;
  final int wildcardCopies;
  final bool sevenPairs, thirteenOrphans, allowQuadPairs;
  const RuleConfig({
    this.profile = 'standard',
    this.wildcardCopies = 4,
    this.wildcardTile,
    this.missingSuit,
    this.sevenPairs = true,
    this.thirteenOrphans = false,
    this.allowQuadPairs = true,
  });
  bool get sichuan => profile == 'sichuan';
  int? get wild => profile == 'wildcard' ? wildcardTile : null;
  Map<String, dynamic> toJson() => {
    'profile': profile,
    'wildcardTile': wildcardTile,
    'wildcardCopies': wildcardCopies,
    'missingSuit': missingSuit,
    'sevenPairs': sevenPairs,
    'thirteenOrphans': thirteenOrphans,
    'allowQuadPairs': allowQuadPairs,
  };
  factory RuleConfig.fromJson(Map<String, dynamic> j) => RuleConfig(
    profile: j['profile'] ?? 'standard',
    wildcardTile: j['wildcardTile'],
    wildcardCopies: j['wildcardCopies'] ?? 4,
    missingSuit: j['missingSuit'],
    sevenPairs: j['sevenPairs'] ?? true,
    thirteenOrphans: j['thirteenOrphans'] ?? false,
    allowQuadPairs: j['allowQuadPairs'] ?? true,
  );
}

enum SichuanAfterWin { battle, flow }

/// Shape-distance engine. Missing target slots are matched by held wildcards;
/// remaining slots require draws. Visible tiles only affect available draws,
/// not structural shanten. Does not implement fan/settlement or local wild bans.
class RuleEngine {
  static Map<String, dynamic> afterWinAdvice(
    SichuanAfterWin mode,
    List<int> hand,
    List<int>? selectable, {
    required RuleConfig rules,
    required int openMelds,
  }) {
    Map<String, dynamic> status(String text) => {
      'state': 'post_win',
      'message': text,
      'options': [],
    };
    if (mode == SichuanAfterWin.battle) return status('你已胡牌离场，继续观察其他玩家，终局后记分。');
    if (hand.isEmpty) return status('未看到完整手牌。若已结算，请点「新一局」。');
    if (hand.length + openMelds * 3 != 14 ||
        selectable == null ||
        selectable.isEmpty) {
      return status('手牌已锁定，等待下一次摸牌或游戏的胡牌提示。');
    }
    final drawn = hand.last;
    try {
      validate(hand, rules, openMelds, const []);
      if (isWin(hand, rules: rules, openMelds: openMelds)) {
        return status('当前牌型可再次胡牌，请核对游戏的胡牌提示。');
      }
    } on ArgumentError {
      return status('手牌已锁定，请核对定缺和识别结果。');
    }
    if (selectable.toSet().length == 1 && selectable.contains(drawn)) {
      return status('手牌已锁定，本次只可打出新摸的${MahjongEngine.tileName(drawn)}。');
    }
    return status('手牌已锁定，请按游戏亮起的操作继续。');
  }

  static final Map<String, int> _cache = {};
  // After removing wildcards and the missing suit, the recursive search
  // depends only on counts and remaining groups/pair. A suited sequence
  // always stays in the suit of its first occupied tile.
  static final Map<String, int> _shapeCosts = {};
  static int deckCount(int tile, RuleConfig rules) => rules.wild == tile
      ? rules.wildcardCopies
      : rules.sichuan && tile >= 27
      ? 0
      : 4;
  static void validateTiles(
    List<int> tiles, {
    RuleConfig rules = const RuleConfig(),
  }) {
    final c = MahjongEngine.counts(tiles);
    for (var i = 0; i < 34; i++) {
      if (c[i] > deckCount(i, rules)) {
        throw ArgumentError(
          '${MahjongEngine.tileName(i)}合计超过本规则牌库的${deckCount(i, rules)}张',
        );
      }
    }
  }

  static bool allowed(int t, RuleConfig r) =>
      t >= 0 &&
      t < (r.sichuan ? 27 : 34) &&
      (!r.sichuan || t ~/ 9 != r.missingSuit);
  static void validate(
    List<int> hand,
    RuleConfig r,
    int open,
    List<List<int>> melds,
  ) {
    if (open < 0 || open > 4 || ![13, 14].contains(hand.length + 3 * open)) {
      throw ArgumentError('手牌数量或副露数量不合法');
    }
    if (![4, 8].contains(r.wildcardCopies)) throw ArgumentError('癞子牌库张数必须为4或8');
    validateTiles(hand, rules: r);
    if (!['standard', 'sichuan', 'wildcard', 'legacy'].contains(r.profile)) {
      throw ArgumentError('未知规则');
    }
    if (r.profile == 'wildcard' &&
        (r.wild == null || r.wild! < 0 || r.wild! >= 34)) {
      throw ArgumentError('请选择癞子牌种');
    }
    if (r.sichuan &&
        (r.missingSuit == null || r.missingSuit! < 0 || r.missingSuit! > 2)) {
      throw ArgumentError('四川玩法请先定缺');
    }
    if (r.sichuan && hand.any((t) => t >= 27)) throw ArgumentError('四川玩法不含字牌');
    for (final m in melds) {
      if (r.sichuan &&
          (m.toSet().length != 1 || m.any((t) => !allowed(t, r)))) {
        throw ArgumentError('四川副露不允许吃牌或定缺花色');
      }
    }
  }

  static int shanten(
    List<int> hand, {
    RuleConfig rules = const RuleConfig(),
    int openMelds = 0,
  }) {
    if (rules.profile == 'legacy') {
      return MahjongEngine.shanten(hand, openMelds: openMelds);
    }
    final distance = _shapeDistance(hand, rules, openMelds);
    // A triplet plus a pair can require a fifth copy. Check actual draws
    // only near tenpai with a quad. A wildcard can fill that slot.
    if (distance != 0 || rules.wild != null) return distance;
    final counts = MahjongEngine.counts(hand);
    if (!counts.contains(4)) return distance;
    if (hand.length + 3 * openMelds == 14) {
      for (final discard in hand.toSet()) {
        final rest = List<int>.of(hand)..remove(discard);
        if (shanten(rest, rules: rules, openMelds: openMelds) == 0) return 0;
      }
      return 1;
    }
    for (var t = 0; t < 34; t++) {
      if (allowed(t, rules) &&
          counts[t] < 4 &&
          _shapeDistance([...hand, t], rules, openMelds) == -1) {
        return 0;
      }
    }
    return 1;
  }

  static int _shapeDistance(List<int> hand, RuleConfig rules, int openMelds) {
    validate(hand, rules, openMelds, []);
    final c = MahjongEngine.counts(hand);
    var wild = 0;
    if (rules.wild != null) {
      wild = c[rules.wild!];
      c[rules.wild!] = 0;
    }
    for (var i = 0; i < 34; i++) {
      if (!allowed(i, rules)) c[i] = 0;
    }
    final globalKey = '${c.join()}/$wild/$openMelds/${jsonKey(rules)}';
    if (_cache.containsKey(globalKey)) return _cache[globalKey]!;
    final memo = _shapeCosts;
    int search(int groups, int pair) {
      if (groups == 0 && pair == 0) return 0;
      final key = '${c.join()}/$groups/$pair';
      final cached = memo[key];
      if (cached != null) return cached;
      final i = c.indexWhere((n) => n > 0);
      if (i < 0) return groups * 3 + pair * 2;
      var best = 99;
      int use(List<int> target, int ng, int np) {
        final used = <int>[];
        var cost = 0;
        for (final t in target) {
          if (c[t] > 0) {
            c[t]--;
            used.add(t);
          } else {
            cost++;
          }
        }
        final result = cost + search(ng, np);
        for (final t in used) {
          c[t]++;
        }
        return result;
      }

      // Discard a tile: permits target hands that do not use every held tile.
      c[i]--;
      best = search(groups, pair);
      c[i]++;
      if (pair > 0) best = math.min(best, use([i, i], groups, 0));
      if (groups > 0) {
        best = math.min(best, use([i, i, i], groups - 1, pair));
        if (i < 27) {
          for (
            var start = math.max((i ~/ 9) * 9, i - 2);
            start <= i && start % 9 <= 6;
            start++
          ) {
            if (allowed(start, rules) && allowed(start + 2, rules)) {
              best = math.min(
                best,
                use([start, start + 1, start + 2], groups - 1, pair),
              );
            }
          }
        }
      }
      if (memo.length >= 16000) memo.clear();
      memo[key] = best;
      return best;
    }

    var missing = search(4 - openMelds, 1);
    if (openMelds == 0 && rules.sevenPairs) {
      final slots = <int>[];
      for (var i = 0; i < 34; i++) {
        if (!allowed(i, rules)) continue;
        slots.add(math.min(c[i], 2));
        if (rules.allowQuadPairs) slots.add(math.max(0, c[i] - 2));
      }
      slots.sort((a, b) => b.compareTo(a));
      final matched = slots.take(7).fold<int>(0, (a, b) => a + b);
      missing = math.min(missing, 14 - matched);
    }
    if (openMelds == 0 && rules.thirteenOrphans && !rules.sichuan) {
      final unique = MahjongEngine.orphans.where((i) => c[i] > 0).length;
      final pair = MahjongEngine.orphans.any((i) => c[i] > 1) ? 1 : 0;
      missing = math.min(missing, 14 - unique - pair);
    }
    final result = math.max(-1, missing - wild - 1);
    if (_cache.length > 20000) _cache.clear();
    _cache[globalKey] = result;
    return result;
  }

  static String jsonKey(RuleConfig r) =>
      '${r.profile}/${r.wild}/${r.wildcardCopies}/${r.missingSuit}/${r.sevenPairs}/${r.thirteenOrphans}/${r.allowQuadPairs}';
  static bool isWin(
    List<int> hand, {
    RuleConfig rules = const RuleConfig(),
    int openMelds = 0,
  }) =>
      hand.length + 3 * openMelds == 14 &&
      (rules.profile == 'legacy'
          ? MahjongEngine.shanten(hand, openMelds: openMelds) == -1
          : _shapeDistance(hand, rules, openMelds) == -1);
  static Map<int, int> improvingTiles(
    List<int> hand, {
    RuleConfig rules = const RuleConfig(),
    int openMelds = 0,
    List<int> visible = const [],
  }) {
    validateTiles([...hand, ...visible], rules: rules);
    final base = shanten(hand, rules: rules, openMelds: openMelds);
    if (base == 0 && hand.length + 3 * openMelds == 13) {
      return waits(hand, rules: rules, openMelds: openMelds, visible: visible);
    }
    final own = MahjongEngine.counts(hand),
        seen = MahjongEngine.counts(visible),
        out = <int, int>{};
    for (var t = 0; t < (rules.sichuan ? 27 : 34); t++) {
      final left = deckCount(t, rules) - own[t] - seen[t];
      if (left > 0 &&
          shanten([...hand, t], rules: rules, openMelds: openMelds) < base) {
        out[t] = left;
      }
    }
    return out;
  }

  static Map<int, int> waits(
    List<int> hand, {
    RuleConfig rules = const RuleConfig(),
    int openMelds = 0,
    List<int> visible = const [],
  }) {
    validate(hand, rules, openMelds, []);
    validateTiles([...hand, ...visible], rules: rules);
    if (hand.length + 3 * openMelds != 13) return {};
    final own = MahjongEngine.counts(hand),
        seen = MahjongEngine.counts(visible),
        out = <int, int>{};
    for (var i = 0; i < (rules.sichuan ? 27 : 34); i++) {
      final left = deckCount(i, rules) - own[i] - seen[i];
      if (left > 0 && isWin([...hand, i], rules: rules, openMelds: openMelds)) {
        out[i] = left;
      }
    }
    return out;
  }

  static List<Map<String, dynamic>> analyze(
    List<int> hand, {
    RuleConfig rules = const RuleConfig(),
    int openMelds = 0,
    List<List<int>> melds = const [],
    List<int> visible = const [],
    List<List<int>> rivers = const [[], [], []],
    List<int>? selectable,
  }) {
    if (rules.profile == 'legacy') {
      return MahjongEngine.desktopAnalyze(
        hand,
        openMelds: openMelds,
        visible: visible,
        rivers: rivers,
      );
    }
    validate(hand, rules, openMelds, melds);
    if (hand.length + 3 * openMelds != 14) return [];
    final must = rules.sichuan && hand.any((t) => t ~/ 9 == rules.missingSuit);
    final rows = <Map<String, dynamic>>[];
    for (final d in hand.toSet().toList()..sort()) {
      if (must && d ~/ 9 != rules.missingSuit) continue;
      if (selectable != null && !selectable.contains(d)) continue;
      final rest = List<int>.from(hand)..remove(d);
      final imp = improvingTiles(
        rest,
        rules: rules,
        openMelds: openMelds,
        visible: [...visible, d],
      );
      final s = shanten(rest, rules: rules, openMelds: openMelds);
      final risk = List.generate(
        rivers.length,
        (i) => {'seat': i + 1, ...MahjongEngine.risk(d, rivers[i])},
      );
      final row = <String, dynamic>{
        'discard': d,
        'tile': MahjongEngine.tileName(d),
        'shanten': s,
        'ukeire': imp.values.fold<int>(0, (a, b) => a + b),
        'improving_tiles': imp.entries
            .map(
              (e) => {
                'tile': MahjongEngine.tileName(e.key),
                'remaining': e.value,
              },
            )
            .toList(),
        'waits': s == 0
            ? imp.entries
                  .map(
                    (e) => {
                      'tile': MahjongEngine.tileName(e.key),
                      'remaining': e.value,
                    },
                  )
                  .toList()
            : [],
        'opponent_risk': risk,
        'river_seats': rivers.where((river) => river.contains(d)).length,
        'priority_reason': must ? '手里还有定缺牌，先打缺门。' : '按向听数和有效进张选择。',
      };
      row['point_off_range'] = MahjongEngine.pointOffBand(row);
      rows.add(row);
    }
    rows.sort((a, b) {
      var d = (a['shanten'] as int).compareTo(b['shanten'] as int);
      if (d != 0) return d;
      d = (b['ukeire'] as int).compareTo(a['ukeire'] as int);
      if (d != 0) return d;
      // Count distinct opponents, so repeated discards by one seat don't
      // outweigh evidence from several seats. Never sacrifice efficiency.
      d = (b['river_seats'] as int).compareTo(a['river_seats'] as int);
      return d != 0 ? d : (a['discard'] as int).compareTo(b['discard'] as int);
    });
    if (rows.length > 1) {
      final best = rows.first, next = rows[1];
      final gain = (best['ukeire'] as int) - (next['ukeire'] as int);
      if (best['shanten'] != next['shanten']) {
        best['priority_reason'] = "比打 ${next['tile']} 更接近和牌。";
      } else if (gain > 0) {
        best['priority_reason'] = "同向听，比打 ${next['tile']} 多 $gain 张有效进张。";
      } else if (best['river_seats'] != next['river_seats']) {
        best['priority_reason'] =
            "牌效相同，已有 ${best['river_seats']} 家打过 ${best['tile']}，仅作参考。";
      } else {
        best['priority_reason'] = "打 ${next['tile']} 的向听数和有效进张数也相同。";
      }
    }
    return rows;
  }

  static Map<String, dynamic> evaluate(
    List<int> hand, {
    RuleConfig rules = const RuleConfig(),
    int openMelds = 0,
    List<List<int>> melds = const [],
    List<int> visible = const [],
    List<List<int>> rivers = const [[], [], []],
    List<int>? selectable,
    bool selfDrawDetected = false,
  }) {
    if (rules.profile == 'legacy') {
      return MahjongEngine.evaluate(
        hand,
        openMelds: openMelds,
        visible: visible,
        rivers: rivers,
        selfDrawDetected: selfDrawDetected,
      );
    }
    validate(hand, rules, openMelds, melds);
    validateTiles([...hand, ...visible], rules: rules);
    if (selectable != null &&
        selectable.isEmpty &&
        hand.length + 3 * openMelds == 14) {
      return {'state': 'waiting', 'message': '等待牌桌操作或结算', 'options': []};
    }
    if (selfDrawDetected || isWin(hand, rules: rules, openMelds: openMelds)) {
      return {
        'state': 'self_draw',
        'message': selfDrawDetected
            ? '画面检测到和牌按钮，请先核对本桌规则与操作'
            : '牌型满足和牌结构，请核对本桌起和限制',
        'options': [],
      };
    }
    if (hand.length + 3 * openMelds == 13) {
      final imp = improvingTiles(
        hand,
        rules: rules,
        openMelds: openMelds,
        visible: visible,
      );
      return {
        'state': 'draw',
        'message': '等待摸牌',
        'shanten': shanten(hand, rules: rules, openMelds: openMelds),
        'ukeire': imp.values.fold<int>(0, (a, b) => a + b),
        'options': [],
      };
    }
    final choices = analyze(
      hand,
      rules: rules,
      openMelds: openMelds,
      melds: melds,
      visible: visible,
      rivers: rivers,
      selectable: selectable,
    );
    if (choices.isEmpty) {
      return {
        'state': 'waiting',
        'message': rules.sichuan ? '没有可打的牌，请核对定缺花色和亮起的手牌。' : '等待可出牌的手牌亮起。',
        'options': [],
      };
    }
    return {
      'state': 'discard',
      'message': '规则：${rules.profile} · 仅计算牌型，不计算番数结算',
      'options': choices.take(3).toList(),
    };
  }
}
