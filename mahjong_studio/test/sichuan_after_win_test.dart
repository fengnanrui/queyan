import 'package:flutter_test/flutter_test.dart';
import 'package:mahjong_studio/engine/rule_engine.dart';

void main() {
  const rules = RuleConfig(profile: 'sichuan', missingSuit: 2);
  const locked = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 9, 9, 10];
  Map<String, dynamic> advice(
    SichuanAfterWin mode,
    List<int> hand,
    List<int>? selectable,
  ) => RuleEngine.afterWinAdvice(
    mode,
    hand,
    selectable,
    rules: rules,
    openMelds: 0,
  );

  test('定缺和亮牌冲突时暂停，恢复后只建议能打的缺门牌', () {
    final hand = [...locked, 18];
    final blocked = RuleEngine.evaluate(hand, rules: rules, selectable: [0, 1]);
    expect(blocked['state'], 'waiting');
    expect(blocked['message'], contains('定缺'));
    expect(blocked['options'], isEmpty);
    final ready = RuleEngine.evaluate(hand, rules: rules, selectable: [0, 18]);
    expect((ready['options'] as List).single['discard'], 18);
  });

  test('血战本人离场后不再出牌', () {
    final result = advice(SichuanAfterWin.battle, [...locked, 10], [10]);
    expect(result['message'], contains('继续观察'));
    expect(result['options'], isEmpty);
  });
  test('血流锁手后等待、只打新摸牌、再次和牌', () {
    const mode = SichuanAfterWin.flow;
    expect(advice(mode, locked, null)['message'], contains('等待'));
    expect(advice(mode, [...locked, 15], [15])['message'], contains('只可打出新摸'));
    expect(advice(mode, [...locked, 10], [10])['message'], contains('再次胡牌'));
    expect(advice(mode, [...locked, 15], [1, 15])['options'], isEmpty);
    expect(advice(mode, List.filled(14, 1), [1])['message'], contains('核对'));
  });
}
