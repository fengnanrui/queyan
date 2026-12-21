# 雀研 · Queyan

雀研是一款本地麻将学习工具，提供手牌识别、出牌建议和牌效分析。当前版本为 **0.2.9**。

| 平台 | 功能 |
| --- | --- |
| macOS、Android | 手牌录入、截图与实时读屏、悬浮建议、复盘，支持普通、四川、癞子等规则配置 |
| Windows x64 | 选择游戏窗口，在置顶窗口显示 JoyPip 四川麻将出牌建议 |

## 开始练习

在 JoyPip 四川麻将单机桌选择血战到底或血流成河。进入雀研后，选择对应牌桌和定缺花色。自己第一次胡牌后，在雀研确认胡牌状态。血战切换为旁观，血流继续提示锁手后的操作。

在 Mac 或安卓用截图练习时，先选 JoyPip 配置，导入第一张牌桌截图，再设置本局定缺。后续用「续读本局截图」保留定缺，换桌前点「新一局」。

[三端悬浮出牌教程](docs/三端悬浮出牌教程.md) · [规则说明](mahjong_studio/lib/engine/RULES.md)

## 构建与测试

安装 Flutter，并按目标平台配置 Android SDK 或 Xcode 和 CocoaPods。在仓库根目录执行以下命令。

```sh
cd mahjong_studio
flutter pub get
dart analyze lib test tool windows_coach/engine.dart
flutter test
```

`flutter test` 已包含六组独立引擎校验。性能基准单独运行 `dart test/engine_rule_benchmark.dart`。在含中文的路径下，如果 `flutter analyze` 报 `FormatException: Unterminated string`，可用上面的 `dart analyze` 检查 Dart 源码。

- Android 调试包使用 `flutter build apk --debug`。发布签名由构建者在本地配置。
- macOS 使用 `flutter build macos --release`。
- Windows x64 在安装 Flutter 和 .NET Framework 4.x 的 Windows 上运行 PowerShell 脚本 `.\windows_coach\build.ps1`。保留 `windows_coach\out` 中的所有文件，运行 `Queyan.exe`。

## 识别资源

手动牌效分析和 JoyPip 四川麻将专用识别可直接使用仓库中的资源。通用及微乐读屏需要自行提供有权使用的兼容 ONNX 模型，放到 `mahjong_studio/assets/models/weights.onnx` 后重新构建。模型需匹配目录中的类别顺序和[输入输出规格](mahjong_studio/lib/recognition/README.md)。

原始模型、实桌截图和签名材料仅保存在本地。缺少私有资源时，标准测试会跳过相应的两项检查。额外的实桌回放工具依赖本地采集的牌局记录。
