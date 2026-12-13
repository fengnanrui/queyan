# 原版牌效恢复证据

核心算法来自提供的 CPython 3.13 `mahjong_probability.pyc` 与 `desktop_assistant` 反汇编，不依赖 Python 运行时。

API：`MahjongEngine.evaluate(hand, visible:, openMelds:, rivers:, selfDrawDetected:)` 返回 `state/message/options`。状态为 self_draw/kong/mismatch/draw/discard，等待摸牌含 shanten/ukeire，杠含 tiles。副露为结构组数，公开牌必须由调用方去重汇总到 visible。

- `dart test/engine_check.dart`：100 个固定种子原字节码 shanten/is_win 样本，全通过，覆盖 0–4 副露与 13/14 结构张数。
- `dart test/engine_analysis_check.dart`：20 组完整原字节码 discard_analysis 样本，逐弃牌向听、进张、听牌列表、三家风险、解释一致；原桌面 code object 排序函数输出顺序一致。
- `test/engine_test.dart` 提供 flutter_test 核心测试。原 fixture 保留于 test/fixtures。

兼容性已知问题：原 shanten 在副露时没有扣减 2×副露组数，原 improving_tiles 的剩余数量以弃牌后的手牌扣除（未把本次弃牌加入 visible）。当前为了原版一致性保留，并不代表算法数学正确或风险已校准。应在产品说明中避免将结果称为精确概率，后续修正需明确变更。

本模块不承担画面检测、杠消失后的跨帧自动登记、牌河识别或未知副露自动推断。状态层须提供已核实输入。point_off_range 为原版启发式区间，非实战校准概率。
