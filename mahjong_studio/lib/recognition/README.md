# 本地识别模块

`MahjongRecognizer.initialize()` 加载本地模型一次；`recognize(Uint8List png)` 返回 FrameResult；使用结束调用 dispose。仅调用者保持单帧串行，停止捕获时不要在 runAsync 未结束前 dispose。

- 42 类原模型，输入 images float32 RGB NCHW `[1,3,640,640]`，输出 `[1,46,8400]`。居中 114 letterbox、0.25 阈值、跨类别 NMS 0.45、整型截断和边界裁剪按反汇编移植。
- 手牌四边 20% 区域、5.5% 聚类、水平 1.8 倍中位牌宽分段；三家牌河按原固定区域聚类。花牌不加入结构手牌。
- 橙色自摸按钮区域与连通域阈值、绿色墙计数区域、开闭运算、七段形状评分按原反汇编移植。
- decode/resize/RGB 张量/HSV/OCR 运行在 compute isolate；ORT 使用 runAsync，session 不重复加载。

## 证据与局限

`test/recognition_test.dart` 六项测试通过：60 组随机但确定的候选检测场景与原 Python 3.13 字节码手牌/牌河完全一致；20 张合成图片与原 OpenCV 版的墙数字/自摸结果一致（包含正负样本）；原模型实际 Flutter FFI 加载并对空白 PNG 完成推理。

`tool/vision_benchmark_test.dart` 当前 Mac JIT 的纯像素预处理+墙+自摸耗时：640×480 43ms，1920×1080 97ms。非完整模型推理耗时，非 Android 真机性能。

这些测试不是实际微乐牌桌识别验收。原算法曾将合成字符“20”读作“28”，本模块保留原启发式行为；分数不是识别准确率。Flutter image 插值/HSV量化与 OpenCV 数值实现并非逐像素完全等价，实际截图仍需核对。无真实牌桌截图时不能声称100%准确。

原模型独立授权未知；本地移植使用，禁止据此公开分发模型。

## 多应用布局

`recognize(png, config: RecognitionConfig(...))`。RecognitionConfig 默认 weile 保持原布局；其他应用请选择 generic，可指定 HandEdge 或 NormalizedRegion 手动画定手牌，confidence 控制候选阈值。wallRect 是含边框的完整计数牌区域，只适配同类七段数字，不是通用文字OCR。

generic 不执行原微乐橙色按钮启发式、固定区域牌河或固定区域墙搜索；无法推断的字段返回 null/空并显示警告。检测不限制同种牌最多4张，因此保留8红中类游戏的8张候选，游戏规则合法性由规则引擎另行校验。

`recognition_config_test.dart` 四项通过：generic 禁止橙色UI误判、八红中候选保留、指定边缘、配置序列化和区域校验。与原六项测试合计十项通过。
