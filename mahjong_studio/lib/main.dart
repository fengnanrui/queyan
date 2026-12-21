import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_selector/file_selector.dart';

import 'engine/mahjong_engine.dart';
import 'engine/table_tracker.dart';
import 'engine/rule_engine.dart';
import 'services/game_profiles.dart';
import 'ui/profile_editor.dart';
import 'recognition/recognizer.dart';
import 'services/journal.dart';
import 'ui/design.dart';

void main() => runApp(const Studio());
Map<String, dynamic> evaluateSnapshot(Map<String, dynamic> s) =>
    RuleEngine.evaluate(
      List<int>.from(s['hand']),
      rules: RuleConfig.fromJson(Map<String, dynamic>.from(s['rules'])),
      melds: (s['melds'] as List).map((m) => List<int>.from(m)).toList(),
      openMelds: s['open'],
      visible: List<int>.from(s['visible']),
      rivers: (s['rivers'] as List).map((r) => List<int>.from(r)).toList(),
      selfDrawDetected: s['selfDraw'],
      selectable: (s['selectable'] as List?)?.cast<int>(),
    );

class Studio extends StatelessWidget {
  const Studio({super.key});
  @override
  Widget build(BuildContext c) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: '雀研',
    theme: ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      fontFamily: Platform.isMacOS ? 'PingFang SC' : null,
      scaffoldBackgroundColor: ink,
      colorScheme: ColorScheme.fromSeed(
        seedColor: mint,
        brightness: Brightness.dark,
        primary: mint,
        secondary: gold,
        surface: ink,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
    ),
    home: const TablePage(),
  );
}

class TablePage extends StatefulWidget {
  const TablePage({super.key});
  @override
  State<TablePage> createState() => _TablePageState();
}

class _TablePageState extends State<TablePage> {
  static const channel = MethodChannel('queyan/capture');
  final journal = Journal(), recognizer = MahjongRecognizer();
  final tracker = TableTracker();
  final profiles = GameProfiles();
  int? roundMissingSuit;
  SichuanAfterWin? afterWin;
  bool get joyPipRound =>
      profiles.current.rules.sichuan &&
      profiles.current.vision.profile == RecognitionProfile.joypip;
  RuleConfig get rules =>
      profiles.current.rules.sichuan && roundMissingSuit != null
      ? RuleConfig.fromJson({
          ...profiles.current.rules.toJson(),
          'missingSuit': roundMissingSuit,
        })
      : profiles.current.rules;
  int inferredOpen = 0;
  int captureGeneration = 0;
  String? lastLiveSnapshot;
  final sinceRecognition = Stopwatch();
  bool starting = false;
  String roundId = DateTime.now().microsecondsSinceEpoch.toString();
  Future<void> imageQueue = Future<void>.value();
  int page = 0, revision = 0;
  List<int>? selectable;
  List<int> hand = [];
  List<List<int>> rivers = [[], [], []], melds = [];
  List<int> publicTiles = [];
  Map<String, dynamic> analysis = {
    'state': 'empty',
    'message': '等待你的第一副手牌',
    'options': [],
  };
  String status = '准备就绪', source = '手动录入';
  bool busy = false,
      live = false,
      overlay = false,
      selfDraw = false,
      ready = false;
  int? selectedWindow, wall;
  double? wallConfidence;
  int candidates = 0;
  Uint8List? preview;
  bool previewIsStrip = false;
  // A cropped hand is not a calibration image for a full game window.
  Uint8List? get fullPreview => previewIsStrip ? null : preview;
  Timer? timer;
  List<Map<String, dynamic>> windows = [];
  List<String> warnings = [];

  @override
  void initState() {
    super.initState();
    init();
  }

  Future<void> init() async {
    try {
      await journal.load();
      if (mounted) {
        setState(() => ready = true);
        if (journal.skippedRecords > 0) {
          notice('已跳过 ${journal.skippedRecords} 条受损复盘，原文件已保留');
        }
      }
    } catch (e) {
      notice('复盘读取失败：$e');
    }
    try {
      await profiles.load();
      if (mounted) setState(() {});
    } catch (e) {
      notice('玩法配置读取失败：$e');
    }
  }

  void notice(String text) {
    if (mounted) {
      setState(() => status = text);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    captureGeneration++;
    revision++;
    unawaited(_stopNative());
    imageQueue.whenComplete(recognizer.dispose);
    super.dispose();
  }

  List<int> get visible => [
    ...publicTiles,
    ...melds.expand((m) => m),
    ...rivers.expand((r) => r),
  ];
  Future<void> analyze() async {
    final token = ++revision;
    final snapshot = {
      'hand': List<int>.from(hand),
      'rules': rules.toJson(),
      'melds': melds,
      'open': inferredOpen > melds.length ? inferredOpen : melds.length,
      'visible': visible,
      'rivers': rivers,
      'selfDraw': selfDraw,
      'selectable': selectable,
    };
    // Include every strategy input, even when only the enabled tiles changed.
    final key = live
        ? jsonEncode([snapshot, afterWin?.name, joyPipRound, roundMissingSuit])
        : null;
    if (key != null && key == lastLiveSnapshot) return;
    lastLiveSnapshot = null;
    final clearAdvice = live && (analysis['options'] as List).isNotEmpty;
    setState(() {
      busy = true;
      if (clearAdvice) {
        analysis = {'state': 'waiting', 'message': '正在核对新牌面', 'options': []};
      }
    });
    if (clearAdvice && overlay) {
      unawaited(syncOverlayMessage('正在核对新牌面', title: '读取中'));
    }
    try {
      if (afterWin == null) {
        RuleEngine.validateTiles([...hand, ...visible], rules: rules);
      }
      final next = afterWin != null
          ? RuleEngine.afterWinAdvice(
              afterWin!,
              hand,
              selectable,
              rules: rules,
              openMelds: snapshot['open'] as int,
            )
          : joyPipRound && roundMissingSuit == null
          ? <String, dynamic>{
              'state': 'setup',
              'options': [],
              'message': '有换三张时先换同花色三张，再在雀研选择与游戏相同的定缺花色。',
            }
          : await compute(evaluateSnapshot, snapshot);
      if (!mounted || token != revision) return;
      setState(() => analysis = next);
      var delivered = true;
      if (overlay) {
        try {
          await channel.invokeMethod('showOverlay', {
            'title': '雀研 · ${live ? '读取中' : '手动分析'}',
            'text': adviceText(next),
          });
        } on PlatformException {
          delivered = false;
          if (mounted && token == revision) {
            setState(() => status = '悬浮提示更新失败，请检查悬浮窗权限');
          }
        }
        if (!mounted || token != revision) return;
      }
      try {
        await pairDecision(next);
      } on FileSystemException catch (e) {
        notice('复盘保存失败：$e');
      }
      if (delivered && mounted && token == revision) lastLiveSnapshot = key;
    } catch (e) {
      if (mounted && token == revision) {
        tracker.interruptContinuity();
        final message = e is ArgumentError
            ? e.message.toString()
            : e is FormatException
            ? e.message
            : e.toString();
        setState(
          () =>
              analysis = {'state': 'error', 'message': message, 'options': []},
        );
        await syncOverlayMessage(message);
      }
    } finally {
      if (mounted && token == revision) setState(() => busy = false);
    }
  }

  String adviceText(Map<String, dynamic> a) {
    final options = a['options'] as List;
    if (options.isEmpty) return a['message'];
    final best = options.first;
    return "首选打 ${best['tile']}\n${best['shanten']} 向听 · ${best['ukeire']} 张有效进张";
  }

  Future<void> pairDecision(Map<String, dynamic> current) async {
    if (!ready ||
        afterWin != null ||
        (!live && !(rules.sichuan && source == '截图识别'))) {
      return;
    }
    final record = tracker.observeDecision(
      hand,
      current,
      openMelds: inferredOpen,
      publicTileCount: visible.length,
      riverTileCount: rivers.expand((r) => r).length,
    );
    if (record != null) {
      await journal.append({
        'round_id': roundId,
        if (rules.sichuan)
          'missing_suit': joyPipRound ? roundMissingSuit : rules.missingSuit,
        if (afterWin != null) 'after_win': afterWin!.name,
        'game_profile': profiles.current.toJson(),
        'kind': 'decision',
        'hand': record['hand_before'],
        'actualDiscard': record['actual_discard'],
        'advice': record['recommendations'],
        'source': source,
      });
    }
  }

  Future<void> newRound() async {
    if (!live) {
      await stop();
      if (mounted) setState(clearTable);
      return;
    }
    // Keep the native stream and overlay. Discard any in-flight old frame.
    captureGeneration++;
    setState(() {
      clearTable();
      source = '实时读屏';
      status = '等待新一局牌面';
      busy = false;
    });
    await syncOverlayMessage('等待新一局牌面', title: '新一局');
  }

  void clearTable() {
    lastLiveSnapshot = null;
    revision++;
    source = '手动录入';
    tracker.reset();
    roundMissingSuit = null;
    afterWin = null;
    selectable = null;
    inferredOpen = 0;
    melds = [];
    rivers = [[], [], []];
    publicTiles = [];
    hand = [];
    wall = null;
    wallConfidence = null;
    preview = null;
    selfDraw = false;
    warnings = [];
    candidates = 0;
    roundId = DateTime.now().microsecondsSinceEpoch.toString();
    analysis = {'state': 'empty', 'message': '等待新一局', 'options': []};
  }

  Future<bool> syncOverlayMessage(String text, {String title = '请检查画面'}) async {
    if (overlay) {
      try {
        await channel.invokeMethod('showOverlay', {
          'title': '雀研 · $title',
          'text': text,
        });
      } catch (_) {
        return false;
      }
    }
    return true;
  }

  Future<void> captureStart() async {
    if (starting || live) return;
    final generation = ++captureGeneration;
    setState(() {
      starting = true;
      busy = true;
    });
    try {
      if (Platform.isMacOS) {
        final allowed =
            await channel.invokeMethod<bool>('permissionStatus') ?? false;
        if (!allowed) {
          final picked = await channel.invokeMethod<bool>('pickWindow');
          if (picked != true || !mounted || generation != captureGeneration) {
            return;
          }
          selectedWindow = null;
        } else {
          final list =
              await channel.invokeListMethod<dynamic>('listWindows') ?? [];
          windows = list
              .map((x) => Map<String, dynamic>.from(x as Map))
              .toList();
          if (!mounted || generation != captureGeneration) return;
          final id = await showDialog<int>(
            context: context,
            builder: (c) => AlertDialog(
              title: const Text('选择要读取的牌桌'),
              content: SizedBox(
                width: 520,
                height: 360,
                child: ListView(
                  children: windows
                      .map(
                        (w) => ListTile(
                          leading: const Icon(Icons.window),
                          title: Text(w['title']?.toString() ?? '未命名窗口'),
                          subtitle: Text(w['app']?.toString() ?? ''),
                          onTap: () => Navigator.pop(c, w['id']),
                        ),
                      )
                      .toList(),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(c),
                  child: const Text('取消'),
                ),
              ],
            ),
          );
          if (id == null || generation != captureGeneration) return;
          selectedWindow = id;
          final appName =
              windows.firstWhere((w) => w['id'] == id)['app']?.toString() ?? '';
          final match = profiles.items.indexWhere(
            (p) => p.application.isNotEmpty && p.application == appName,
          );
          if (match >= 0) {
            profiles.selected = match;
            await profiles.save();
          }
        }
      }
      if (!mounted || generation != captureGeneration) return;
      setState(clearTable);
      await channel.invokeMethod('startCapture', {
        'windowId': selectedWindow ?? 0,
      });
      if (!mounted || generation != captureGeneration) {
        await channel.invokeMethod('stopCapture');
        return;
      }
      setState(() {
        busy = false;
        live = true;
        source = '实时读屏';
        status = '读取已开始';
      });
      timer?.cancel();
      final interval = joyPipRound
          ? Duration(milliseconds: Platform.isAndroid ? 100 : 200)
          : const Duration(seconds: 1);
      timer = Timer.periodic(interval, (_) => captureTick());
      await captureTick();
    } catch (e) {
      if (generation == captureGeneration) notice('无法开始读取：$e');
    } finally {
      if (mounted && generation == captureGeneration) {
        setState(() {
          starting = false;
          busy = false;
        });
      }
    }
  }

  Future<void> stop() async {
    timer?.cancel();
    captureGeneration++;
    revision++;
    if (mounted) {
      setState(() {
        if (live) source = '已停止读取';
        live = false;
        busy = false;
        starting = false;
        overlay = false;
        status = '读取已停止';
      });
    }
    await _stopNative();
  }

  Future<void> _stopNative() async {
    try {
      await channel.invokeMethod('stopCapture');
    } catch (e) {
      if (mounted) notice('停止读取失败：$e');
    }
    try {
      await channel.invokeMethod('hideOverlay');
    } catch (e) {
      if (mounted) {
        setState(() => overlay = true);
        notice('悬浮窗关闭失败，请重试：$e');
      }
    }
  }

  // A single dot can change a tile. Reuse only an exact match after
  // successful delivery, with a periodic refresh for unchanged streams.
  bool canReuseFrame(Uint8List data) =>
      lastLiveSnapshot != null &&
      sinceRecognition.isRunning &&
      sinceRecognition.elapsed < const Duration(seconds: 2) &&
      listEquals(data, preview);

  Future<void> captureTick() async {
    if (busy || !live) return;
    final generation = captureGeneration;
    setState(() => busy = true);
    final elapsed = Stopwatch()..start();
    try {
      // The default JoyPip detector only consumes the bottom 28%. Keep full
      // captures for the foreground, custom regions and all other profiles.
      final strip =
          Platform.isAndroid &&
          joyPipRound &&
          profiles.current.vision.handRect == null &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused;
      final data = await channel.invokeMethod<Uint8List>(
        'captureFrame',
        strip ? {'handStrip': true} : null,
      );
      if (generation != captureGeneration || !live) return;
      if (data == null) throw StateError('当前没有新画面');
      if (strip == previewIsStrip && canReuseFrame(data)) return;
      sinceRecognition
        ..reset()
        ..start();
      final previousKey = lastLiveSnapshot;
      await processImage(data, generation: generation, strip: strip);
      if (mounted &&
          live &&
          generation == captureGeneration &&
          previousKey != lastLiveSnapshot &&
          (analysis['options'] as List?)?.isNotEmpty == true) {
        setState(
          () => status =
              '已读取 ${hand.length} 张手牌 · 本帧建议用时 ${elapsed.elapsedMilliseconds} 毫秒',
        );
      }
    } catch (e) {
      if (generation != captureGeneration || !mounted) return;
      if (e is PlatformException && e.code == 'NO_FRAME') return;
      lastLiveSnapshot = null;
      tracker.interruptContinuity();
      revision++;
      if (mounted) {
        setState(() {
          preview = null;
          candidates = 0;
          warnings = [];
          selfDraw = false;
          rivers = [[], [], []];
          hand = [];
          selectable = null;
          wall = null;
          wallConfidence = null;
          analysis = {
            'state': 'error',
            'message': '画面不可用，已清空旧建议',
            'options': [],
          };
          status = '$e';
        });
      }
      if (overlay) {
        try {
          await channel.invokeMethod('showOverlay', {
            'title': '雀研 · 画面不可用',
            'text': '已清空旧建议，请检查游戏窗口。',
          });
        } catch (_) {}
      }
      if (e is PlatformException &&
          [
            'STOPPED',
            'WINDOW_NOT_FOUND',
            'WINDOW_UNAVAILABLE',
            'PERMISSION_REQUIRED',
          ].contains(e.code)) {
        await stop();
      }
    } finally {
      if (mounted && generation == captureGeneration) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> processImage(
    Uint8List data, {
    int? generation,
    bool strip = false,
  }) {
    final task = imageQueue
        .catchError((Object _) {})
        .then(
          (_) => processImageSerial(data, generation: generation, strip: strip),
        );
    imageQueue = task;
    return task;
  }

  Future<void> processImageSerial(
    Uint8List data, {
    int? generation,
    bool strip = false,
  }) async {
    if (!mounted || (generation != null && generation != captureGeneration)) {
      return;
    }
    final frame = await recognizer.recognize(
      data,
      config: strip
          ? const RecognitionConfig(
              profile: RecognitionProfile.joypip,
              handRect: NormalizedRegion(0, 0, 1, 1),
            )
          : profiles.current.vision,
    );
    if (!mounted || (generation != null && generation != captureGeneration)) {
      return;
    }
    if (frame.hand.isEmpty) {
      lastLiveSnapshot = null;
      tracker.interruptContinuity();
      revision++;
      final message = afterWin == null
          ? '等待完整手牌。进入牌桌后，将手牌保持在画面内。'
          : RuleEngine.afterWinAdvice(
                  afterWin!,
                  [],
                  null,
                  rules: rules,
                  openMelds: 0,
                )['message']
                as String;
      setState(() {
        previewIsStrip = strip;
        preview = data;
        hand = [];
        selectable = null;
        rivers = [[], [], []];
        candidates = frame.detections.length;
        selfDraw = false;
        wall = frame.wallRemaining;
        wallConfidence = wall == null ? null : frame.wallConfidence;
        warnings = frame.warnings;
        analysis = {
          'state': afterWin == null ? 'waiting' : 'post_win',
          'message': message,
          'options': [],
        };
        status = message;
      });
      final token = revision;
      final delivered = await syncOverlayMessage(
        message,
        title: switch (afterWin) {
          SichuanAfterWin.battle => '已胡 · 旁观',
          SichuanAfterWin.flow => '已胡 · 锁手',
          null => '等待读牌',
        },
      );
      // Empty frames are common after settlement. Reuse only the exact
      // image and only once the overlay has actually been updated.
      if (mounted && live && delivered && token == revision) {
        lastLiveSnapshot = 'empty';
      }
      return;
    }
    final tracked = tracker.observe(
      frame.hand,
      wildcardTile: rules.wild,
      wildcardCopies: rules.wildcardCopies,
    );
    setState(() {
      previewIsStrip = strip;
      preview = data;
      hand = frame.hand;
      selectable = frame.selectable;
      inferredOpen = tracked['openMelds'] as int;
      melds = (tracked['knownMelds'] as List)
          .map((m) => List<int>.from(m['tiles']))
          .toList();
      rivers = frame.rivers;
      wall = frame.wallRemaining;
      wallConfidence = wall == null ? null : frame.wallConfidence;
      selfDraw = frame.selfDraw ?? false;
      candidates = frame.detections.length;
      warnings = [
        ...frame.warnings,
        if (tracked['uncertainty'] == true)
          tracked['message']?.toString() ?? '副露未知，进张仅供参考',
      ];
      status = '已读取 ${hand.length} 张手牌';
    });
    await analyze();
    if (live &&
        !rules.sichuan &&
        frame.selfDraw == true &&
        generation == captureGeneration) {
      await stop();
      if (mounted) setState(() => status = '检测到自摸提示，读取已暂停；请核对本局结果。');
    }
  }

  Future<void> importImage() async {
    final file = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(
          label: '牌桌截图',
          extensions: ['png', 'jpg', 'jpeg', 'webp'],
        ),
      ],
    );
    if (file == null || !mounted) return;
    await stop();
    if (!mounted) return;
    final generation = ++captureGeneration;
    setState(() {
      if (!(rules.sichuan && source == '截图识别')) clearTable();
      busy = true;
      source = '截图识别';
    });
    try {
      await processImage(await file.readAsBytes(), generation: generation);
    } catch (e) {
      if (generation == captureGeneration) {
        tracker.interruptContinuity();
        if (mounted) {
          setState(() {
            hand = [];
            selectable = null;
            preview = null;
            rivers = [[], [], []];
            candidates = 0;
            wall = null;
            wallConfidence = null;
            selfDraw = false;
            warnings = [];
            analysis = {
              'state': 'error',
              'message': '截图识别失败，请重新导入',
              'options': [],
            };
          });
        }
        await syncOverlayMessage('截图识别失败，已清空旧建议');
        notice('截图识别失败：$e');
      }
    } finally {
      if (mounted && generation == captureGeneration) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> toggleOverlay() async {
    try {
      if (overlay) {
        await channel.invokeMethod('hideOverlay');
        setState(() => overlay = false);
      } else {
        await channel.invokeMethod('showOverlay', {
          'title': '雀研 · 学习助手',
          'text': adviceText(analysis),
        });
        setState(() => overlay = true);
      }
    } on PlatformException catch (e) {
      if (e.code == 'OVERLAY_PERMISSION') {
        await channel.invokeMethod('requestOverlayPermission');
        notice('请开启悬浮窗权限后，再点一次悬浮建议。');
      } else {
        notice(e.message ?? '无法显示悬浮建议');
      }
    }
  }

  Future<void> editTiles(
    String title,
    List<int> original,
    void Function(List<int>) apply, {
    int limit = 60,
  }) async {
    if (live) await stop();
    if (!mounted) return;
    final draft = List<int>.from(original);
    final result = await showModalBottomSheet<List<int>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: ink,
      showDragHandle: true,
      builder: (c) => StatefulBuilder(
        builder: (c, update) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(c).height * .85,
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SectionTitle(
                    title,
                    trailing: Text(
                      '${draft.length}/$limit',
                      style: const TextStyle(color: mint),
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    height: 105,
                    child: SingleChildScrollView(
                      child: Wrap(
                        spacing: 7,
                        runSpacing: 10,
                        children: draft
                            .asMap()
                            .entries
                            .map(
                              (e) => TileFace(
                                e.value,
                                size: 36,
                                onTap: () =>
                                    update(() => draft.removeAt(e.key)),
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  ),
                  const Text(
                    '点击上方牌移除；点击下方牌加入',
                    style: TextStyle(color: muted, fontSize: 12),
                  ),
                  const Divider(height: 28),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        children: List.generate(
                          4,
                          (suit) => Padding(
                            padding: const EdgeInsets.only(bottom: 18),
                            child: Wrap(
                              spacing: 7,
                              runSpacing: 12,
                              children: List.generate(suit == 3 ? 7 : 9, (n) {
                                final t = suit * 9 + n;
                                return TileFace(
                                  t,
                                  size: 36,
                                  onTap: () {
                                    if (draft.length < limit &&
                                        draft.where((x) => x == t).length <
                                            RuleEngine.deckCount(t, rules)) {
                                      update(() => draft.add(t));
                                    }
                                  },
                                );
                              }),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      TextButton(
                        onPressed: () => update(draft.clear),
                        child: const Text('清空'),
                      ),
                      const Spacer(),
                      FilledButton(
                        onPressed: () => Navigator.pop(c, draft),
                        child: const Text('确认手牌'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (result != null) {
      setState(() {
        selectable = null;
        apply(result);
        source = '手动录入';
        selfDraw = false;
        warnings = [];
        tracker.setKnownMelds(
          melds
              .map(
                (m) => {
                  'kind': m.length == 4
                      ? '杠'
                      : m.toSet().length == 1
                      ? '碰'
                      : '吃',
                  'tiles': m,
                },
              )
              .toList(),
        );
        inferredOpen = melds.length;
      });
      await analyze();
    }
  }

  Future<void> addMeld() async {
    if (melds.length >= 4) {
      notice('最多四组副露');
      return;
    }
    await editTiles('登记吃 / 碰 / 杠', [], (tiles) {
      final sorted = List<int>.from(tiles)..sort();
      final same = sorted.toSet().length == 1;
      final sequence =
          sorted.length == 3 &&
          sorted[0] < 27 &&
          sorted[0] ~/ 9 == sorted[2] ~/ 9 &&
          sorted[1] == sorted[0] + 1 &&
          sorted[2] == sorted[0] + 2;
      if ((sorted.length == 3 && (same || sequence)) ||
          (sorted.length == 4 && same)) {
        melds.add(sorted);
      } else {
        notice('副露必须是顺子、刻子或四张同牌');
      }
    }, limit: 4);
  }

  Future<void> recordResult() async {
    String outcome = '自摸';
    var score = '0';
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, update) => AlertDialog(
          title: const Text('记录本局结果'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButton<String>(
                value: outcome,
                isExpanded: true,
                items: ['自摸', '点炮', '流局', '其他']
                    .map((x) => DropdownMenuItem(value: x, child: Text(x)))
                    .toList(),
                onChanged: (v) => update(() => outcome = v!),
              ),
              TextFormField(
                initialValue: score,
                onChanged: (value) => score = value,
                keyboardType: const TextInputType.numberWithOptions(
                  signed: true,
                ),
                decoration: const InputDecoration(labelText: '净得分（可为负数）'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                final value = int.tryParse(score.trim());
                if (value != null) {
                  Navigator.pop(c, {'outcome': outcome, 'score': value});
                }
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (result != null) {
      try {
        await journal.append({
          'round_id': roundId,
          if (rules.sichuan)
            'missing_suit': joyPipRound ? roundMissingSuit : rules.missingSuit,
          if (afterWin != null) 'after_win': afterWin!.name,
          'game_profile': profiles.current.toJson(),
          'kind': 'result',
          ...result,
          'hand': hand,
          'analysis': analysis,
        });
        if (mounted) setState(() {});
        notice('本局结果已保存');
        await stop();
        if (mounted) setState(clearTable);
      } catch (e) {
        notice('保存失败：$e');
      }
    }
  }

  Future<void> saveHand() async {
    try {
      await journal.append({
        'round_id': roundId,
        if (rules.sichuan)
          'missing_suit': joyPipRound ? roundMissingSuit : rules.missingSuit,
        if (afterWin != null) 'after_win': afterWin!.name,
        'game_profile': profiles.current.toJson(),
        'kind': 'snapshot',
        'hand': List.from(hand),
        'melds': melds,
        'rivers': rivers,
        'analysis': analysis,
        'source': source,
      });
      if (mounted) setState(() {});
      notice('手牌与建议已保存');
    } catch (e) {
      notice('保存失败：$e');
    }
  }

  Future<void> exportJournal() async {
    try {
      if (Platform.isAndroid) {
        final saved = await channel.invokeMethod<bool>('saveDocument', {
          'name': '雀研复盘.jsonl',
          'content': journal.export(),
        });
        if (saved == true) notice('已导出复盘');
        return;
      }
      final location = await getSaveLocation(suggestedName: '雀研复盘.jsonl');
      if (location != null) {
        await XFile.fromData(
          Uint8List.fromList(utf8.encode(journal.export())),
          mimeType: 'application/json',
        ).saveTo(location.path);
        notice('已导出复盘');
      }
    } catch (e) {
      notice('导出失败：$e');
    }
  }

  Widget pill(String text, {Color color = mint}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .1),
      border: Border.all(color: color.withValues(alpha: .2)),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(text, style: TextStyle(fontSize: 11, color: color)),
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Container(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(.5, -.9),
          radius: 1.9,
          colors: [Color(0xff24685d), Color(0xff123735), Color(0xff0d2029)],
        ),
      ),
      child: SafeArea(
        child: LayoutBuilder(
          builder: (c, b) {
            final wide = b.maxWidth >= 980;
            return Row(
              children: [
                if (wide)
                  SizedBox(
                    width: 190,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 28, 16, 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(Icons.spa_outlined, color: gold, size: 30),
                              SizedBox(width: 10),
                              Text(
                                '雀研',
                                style: TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                          const Padding(
                            padding: EdgeInsets.only(top: 8, bottom: 40),
                            child: Text(
                              'MAHJONG ATELIER',
                              style: TextStyle(
                                color: muted,
                                fontSize: 9,
                                letterSpacing: 2,
                              ),
                            ),
                          ),
                          ...List.generate(
                            3,
                            (i) => Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: ListTile(
                                selected: page == i,
                                selectedTileColor: Colors.white.withValues(
                                  alpha: .08,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                leading: Icon(
                                  [
                                    Icons.grid_view_rounded,
                                    Icons.history_rounded,
                                    Icons.tune_rounded,
                                  ][i],
                                ),
                                title: Text(['学习牌桌', '我的复盘', '使用设置'][i]),
                                onTap: () => setState(() => page = i),
                              ),
                            ),
                          ),
                          const Spacer(),
                          const Text(
                            '读懂每一手\n让选择更有依据',
                            style: TextStyle(
                              color: muted,
                              height: 1.8,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 16),
                          pill('本地运行 · 隐私优先'),
                        ],
                      ),
                    ),
                  ),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.all(wide ? 32 : 20),
                    children: [
                      header(wide),
                      const SizedBox(height: 26),
                      if (page == 0)
                        ...tablePage(wide)
                      else if (page == 1)
                        ...replayPage()
                      else
                        ...settingsPage(),
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
    bottomNavigationBar: MediaQuery.sizeOf(context).width < 980
        ? NavigationBar(
            backgroundColor: const Color(0xff132f30),
            selectedIndex: page,
            onDestinationSelected: (i) => setState(() => page = i),
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.grid_view_rounded),
                label: '牌桌',
              ),
              NavigationDestination(
                icon: Icon(Icons.history_rounded),
                label: '复盘',
              ),
              NavigationDestination(
                icon: Icon(Icons.tune_rounded),
                label: '设置',
              ),
            ],
          )
        : null,
  );
  Widget header(bool wide) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Expanded(
            child: Text(
              page == 0
                  ? '把每一手，打得更明白。'
                  : page == 1
                  ? '好决策，值得回看。'
                  : '专注牌局，其余交给雀研。',
              style: TextStyle(
                fontSize: wide ? 30 : 25,
                fontWeight: FontWeight.w600,
                letterSpacing: -.5,
              ),
            ),
          ),
          if (wide) pill(live ? '● 正在读取' : '● 离线学习'),
        ],
      ),
      const SizedBox(height: 10),
      Text(
        page == 0
            ? '牌效分析 · 公开信息推演 · 本地复盘'
            : page == 1
            ? '每一次思考，都是下一次进步的起点。'
            : '只读取你选择的画面，不操作游戏。',
        style: const TextStyle(color: muted, fontSize: 13),
      ),
    ],
  );
  Future<void> chooseProfile(int index) async {
    final lastImage = fullPreview;
    await stop();
    if (!mounted) return;
    setState(() {
      profiles.selected = index;
      clearTable();
    });
    await saveProfileAndRecheck(lastImage);
  }

  Future<void> saveProfileAndRecheck(Uint8List? lastImage) async {
    final generation = captureGeneration;
    try {
      await profiles.save();
    } catch (e) {
      notice('玩法配置保存失败：$e');
    }
    if (generation == captureGeneration) await recheckImage(lastImage);
  }

  Future<void> recheckImage(Uint8List? image) async {
    if (image == null || !mounted) return;
    final generation = captureGeneration;
    setState(() {
      busy = true;
      source = '截图识别';
    });
    try {
      await processImage(image, generation: generation);
    } catch (e) {
      if (generation == captureGeneration) notice('重新识别失败：$e');
    } finally {
      if (mounted && generation == captureGeneration) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> editProfile() async {
    await stop();
    if (!mounted) return;
    final result = await showDialog<GameProfile>(
      context: context,
      builder: (_) =>
          ProfileEditor(profile: profiles.current, image: fullPreview),
    );
    if (result == null || !mounted) return;
    final lastImage = fullPreview;
    final index = profiles.items.indexWhere((p) => p.name == result.name);
    setState(() {
      if (index < 0) {
        profiles.items.add(result);
        profiles.selected = profiles.items.length - 1;
      } else {
        profiles.items[index] = result;
        profiles.selected = index;
      }
      clearTable();
    });
    await saveProfileAndRecheck(lastImage);
  }

  List<Widget> tablePage(bool wide) => [
    Glass(
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Icon(Icons.sports_esports_outlined, color: gold),
          SizedBox(
            width: 200,
            child: DropdownButton<int>(
              isExpanded: true,
              value: profiles.selected,
              items: [
                for (var i = 0; i < profiles.items.length; i++)
                  DropdownMenuItem(
                    value: i,
                    child: Text(
                      profiles.items[i].name,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (i) {
                if (i != null) chooseProfile(i);
              },
            ),
          ),
          TextButton.icon(
            onPressed: editProfile,
            icon: const Icon(Icons.tune),
            label: const Text('游戏与识别配置'),
          ),
        ],
      ),
    ),
    if (rules.sichuan)
      Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Text('本局定缺'),
          for (var suit = 0; suit < 3; suit++)
            ChoiceChip(
              label: Text(['万', '筒', '条'][suit]),
              selected:
                  (joyPipRound ? roundMissingSuit : rules.missingSuit) == suit,
              onSelected: (_) {
                if (roundMissingSuit == suit) return;
                tracker.interruptContinuity();
                setState(() => roundMissingSuit = suit);
                if (hand.isNotEmpty) analyze();
              },
            ),
          PopupMenuButton<String>(
            tooltip: '设置本人胡牌后的状态',
            onSelected: (v) {
              tracker.interruptContinuity();
              lastLiveSnapshot = null;
              setState(
                () => afterWin = v == 'playing'
                    ? null
                    : SichuanAfterWin.values.byName(v),
              );
              if (hand.isNotEmpty || afterWin != null) {
                analyze();
              } else {
                setState(
                  () => analysis = {
                    'state': 'waiting',
                    'message': '等待完整手牌',
                    'options': [],
                  },
                );
                syncOverlayMessage('等待完整手牌', title: '等待读牌');
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'battle', child: Text('血战到底 · 我已胡牌离场')),
              PopupMenuItem(value: 'flow', child: Text('血流成河 · 我已胡牌锁手')),
              PopupMenuItem(value: 'playing', child: Text('尚未胡牌')),
            ],
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Text(switch (afterWin) {
                SichuanAfterWin.battle => '已胡 · 旁观',
                SichuanAfterWin.flow => '已胡 · 锁手',
                null => '我已胡牌 ▾',
              }),
            ),
          ),
          TextButton(
            onPressed: ready ? recordResult : null,
            child: const Text('终局记分'),
          ),
        ],
      ),
    const SizedBox(height: 14),
    Glass(
      padding: const EdgeInsets.all(16),
      child: Wrap(
        spacing: 12,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          FilledButton.icon(
            onPressed: busy && !live
                ? null
                : live
                ? stop
                : captureStart,
            icon: Icon(
              live ? Icons.stop_circle_outlined : Icons.play_arrow_rounded,
            ),
            label: Text(live ? '停止读取' : '连接牌桌'),
          ),
          OutlinedButton.icon(
            onPressed: busy ? null : importImage,
            icon: const Icon(Icons.image_outlined, size: 18),
            label: Text(rules.sichuan && source == '截图识别' ? '续读本局截图' : '导入截图'),
          ),
          TextButton.icon(
            onPressed: toggleOverlay,
            icon: Icon(
              overlay
                  ? Icons.picture_in_picture
                  : Icons.picture_in_picture_outlined,
              size: 18,
            ),
            label: const Text('悬浮建议'),
          ),
          pill(source),
          TextButton(
            onPressed: starting ? null : newRound,
            child: const Text('新一局'),
          ),
          if (busy)
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
        ],
      ),
    ),
    const SizedBox(height: 20),
    if (wide)
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 7, child: board()),
          const SizedBox(width: 20),
          Expanded(flex: 4, child: recommendations()),
        ],
      )
    else ...[
      board(),
      const SizedBox(height: 20),
      recommendations(),
    ],
    const SizedBox(height: 20),
    publicPanel(),
    const SizedBox(height: 16),
    Text(status, style: const TextStyle(color: muted, fontSize: 12)),
    if (warnings.isNotEmpty)
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          warnings.join('\n'),
          style: const TextStyle(color: gold, fontSize: 12, height: 1.6),
        ),
      ),
  ];
  Widget board() => Glass(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(
          '我的牌桌',
          eyebrow: 'READ THE TABLE',
          trailing: pill(live ? '实时' : '练习'),
        ),
        const SizedBox(height: 24),
        Container(
          height: 150,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(70),
            gradient: const RadialGradient(
              colors: [Color(0xff2e6c55), Color(0xff194637)],
            ),
            border: Border.all(color: gold.withValues(alpha: .3), width: 2),
            boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 24)],
          ),
          child: Stack(
            children: [
              Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      wall?.toString() ?? '—',
                      style: const TextStyle(
                        fontSize: 38,
                        color: gold,
                        fontWeight: FontWeight.w300,
                      ),
                    ),
                    Text(
                      wall == null ? '牌墙尚未识别' : '牌墙余数',
                      style: const TextStyle(
                        color: muted,
                        fontSize: 11,
                        letterSpacing: 3,
                      ),
                    ),
                  ],
                ),
              ),
              const Positioned(
                left: 20,
                top: 65,
                child: Text('西', style: TextStyle(color: muted)),
              ),
              const Positioned(
                right: 20,
                top: 65,
                child: Text('东', style: TextStyle(color: muted)),
              ),
              const Positioned(
                top: 12,
                left: 0,
                right: 0,
                child: Text(
                  '北',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted),
                ),
              ),
            ],
          ),
        ),
        if (wallConfidence != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              '数字形状匹配 ${(wallConfidence! * 100).toStringAsFixed(0)}% · 非识别准确率',
              style: const TextStyle(color: muted, fontSize: 11),
            ),
          ),
        const SizedBox(height: 24),
        Row(
          children: [
            Text(
              '手牌 ${hand.length} 张',
              style: const TextStyle(color: muted, fontSize: 12),
            ),
            const Spacer(),
            TextButton(
              onPressed: () =>
                  editTiles('编辑手牌', hand, (v) => hand = v, limit: 14),
              child: const Text('编辑'),
            ),
            IconButton(
              tooltip: '整理手牌',
              onPressed: () => setState(() => hand.sort()),
              icon: const Icon(Icons.sort, size: 20),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (hand.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 26),
            child: Column(
              children: [
                const Icon(Icons.style_outlined, size: 32, color: muted),
                const SizedBox(height: 12),
                const Text('连接牌桌，或手动摆一副牌', style: TextStyle(color: muted)),
                TextButton(
                  onPressed: () async {
                    await stop();
                    if (!mounted) return;
                    setState(() {
                      clearTable();
                      hand = rules.sichuan
                          ? [0, 1, 2, 9, 10, 11, 12, 13, 14, 18, 19, 20, 22, 22]
                          : [0, 1, 2, 3, 4, 9, 10, 11, 18, 19, 20, 27, 27, 31];
                      source = '示例练习';
                    });
                    analyze();
                  },
                  child: const Text('试试示例牌局'),
                ),
              ],
            ),
          )
        else
          Wrap(
            spacing: 6,
            runSpacing: 12,
            children: hand
                .map(
                  (t) => TileFace(
                    t,
                    size: MediaQuery.sizeOf(context).width < 450 ? 36 : 42,
                  ),
                )
                .toList(),
          ),
        const SizedBox(height: 24),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            FilledButton.icon(
              onPressed: busy || hand.isEmpty ? null : analyze,
              icon: const Icon(Icons.auto_awesome, size: 18),
              label: const Text('分析手牌'),
            ),
            TextButton.icon(
              onPressed: ready && hand.isNotEmpty ? saveHand : null,
              icon: const Icon(Icons.bookmark_border, size: 18),
              label: const Text('保存这一手'),
            ),
          ],
        ),
        if (preview != null) ...[
          const SizedBox(height: 18),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(
              '识别画面 · $candidates 个候选',
              style: const TextStyle(fontSize: 12, color: muted),
            ),
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(preview!, height: 180, fit: BoxFit.contain),
              ),
            ],
          ),
        ],
      ],
    ),
  );
  Widget recommendations() {
    final options = List<Map<String, dynamic>>.from(analysis['options'] ?? []);
    return Glass(
      highlight: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionTitle('这一手，怎么打', eyebrow: 'YOUR NEXT MOVE'),
          const SizedBox(height: 24),
          if (options.isEmpty) ...[
            const Icon(Icons.psychology_outlined, size: 42, color: mint),
            const SizedBox(height: 16),
            Text(
              analysis['message'] ?? '等待分析',
              style: const TextStyle(fontSize: 20, height: 1.6),
            ),
            if (analysis['shanten'] != null)
              Text(
                '${analysis['shanten']} 向听 · ${analysis['ukeire']} 张进张',
                style: const TextStyle(color: mint),
              ),
          ] else ...[
            Row(
              children: [
                TileFace(options.first['discard'], size: 64, selected: true),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      pill('首选弃牌', color: gold),
                      const SizedBox(height: 10),
                      Text(
                        '打 ${options.first['tile']}',
                        style: const TextStyle(
                          fontSize: 29,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        options.first['shanten'] == 0
                            ? '听牌 · 等待好牌'
                            : '${options.first['shanten']} 向听',
                        style: const TextStyle(color: mint),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (options.first['priority_reason'] case final String reason) ...[
              const SizedBox(height: 12),
              Text(reason, style: const TextStyle(color: mint, height: 1.5)),
            ],
            const SizedBox(height: 26),
            Row(
              children: [
                Expanded(child: metric('${options.first['ukeire']}', '潜在进张')),
                Expanded(child: metric('${options.first['shanten']}', '向听数')),
              ],
            ),
            const SizedBox(height: 16),
            const Text('有效进张', style: TextStyle(color: muted, fontSize: 12)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 9,
              children: ((options.first['improving_tiles'] as List?) ?? [])
                  .map(
                    (e) => Column(
                      children: [
                        TileFace(
                          List.generate(
                            34,
                            MahjongEngine.tileName,
                          ).indexOf(e['tile']),
                          size: 27,
                        ),
                        const SizedBox(height: 7),
                        Text(
                          '×${e['remaining']}',
                          style: const TextStyle(color: muted, fontSize: 10),
                        ),
                      ],
                    ),
                  )
                  .toList(),
            ),
            const Divider(height: 34),
            ...options
                .skip(1)
                .map(
                  (r) => Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Row(
                      children: [
                        TileFace(r['discard'], size: 30),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            '备选 · ${r['tile']}',
                            style: const TextStyle(fontWeight: FontWeight.w500),
                          ),
                        ),
                        Text(
                          '${r['shanten']} 向听 · ${r['ukeire']} 张\n风险 ${r['point_off_range'][0]}–${r['point_off_range'][1]}%',
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            color: muted,
                            fontSize: 11,
                            height: 1.8,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
          ],
          if (options.isNotEmpty) ...[
            const Divider(height: 24),
            Text(
              '点炮粗估 ${options.first['point_off_range'][0]}–${options.first['point_off_range'][1]}%',
              style: const TextStyle(color: gold, fontSize: 13),
            ),
            const SizedBox(height: 8),
            ...((options.first['opponent_risk'] as List?) ?? []).map(
              (r) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  '${['上家', '对家', '下家'][(r['seat'] as int) - 1]} · ${r['level']}  ${(r['evidence'] as List).join('；')}',
                  style: const TextStyle(
                    color: muted,
                    fontSize: 11,
                    height: 1.5,
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 18),
          const Text(
            '建议基于已知牌面；风险为启发式估计，不是安全保证。',
            style: TextStyle(color: muted, fontSize: 11, height: 1.7),
          ),
        ],
      ),
    );
  }

  Widget metric(String value, String label) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(value, style: const TextStyle(fontSize: 28, color: gold)),
      Text(label, style: const TextStyle(fontSize: 11, color: muted)),
    ],
  );
  Widget publicPanel() => Glass(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(
          '公开信息',
          eyebrow: 'MORE CONTEXT, BETTER CHOICES',
          trailing: TextButton(onPressed: addMeld, child: const Text('＋ 副露')),
        ),
        const SizedBox(height: 16),
        if (melds.isNotEmpty)
          Wrap(
            spacing: 16,
            runSpacing: 12,
            children: melds
                .asMap()
                .entries
                .map(
                  (e) => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ...e.value.map(
                        (t) => Padding(
                          padding: const EdgeInsets.only(right: 3),
                          child: TileFace(t, size: 28),
                        ),
                      ),
                      IconButton(
                        tooltip: '移除此副露',
                        onPressed: () async {
                          await stop();
                          if (!mounted) return;
                          setState(() => melds.removeAt(e.key));
                          tracker.setKnownMelds(
                            melds
                                .map(
                                  (m) => {
                                    'kind': m.length == 4
                                        ? '杠'
                                        : m.toSet().length == 1
                                        ? '碰'
                                        : '吃',
                                    'tiles': m,
                                  },
                                )
                                .toList(),
                          );
                          inferredOpen = melds.length;
                          await analyze();
                        },
                        icon: const Icon(Icons.close, size: 16),
                      ),
                    ],
                  ),
                )
                .toList(),
          ),
        ...List.generate(
          3,
          (i) => ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              ['上家牌河', '对家牌河', '下家牌河'][i],
              style: const TextStyle(fontSize: 13),
            ),
            subtitle: Text(
              rivers[i].isEmpty
                  ? '尚未录入'
                  : rivers[i].map(MahjongEngine.tileName).join(' '),
              style: const TextStyle(color: muted, fontSize: 12),
            ),
            trailing: const Icon(Icons.chevron_right, size: 18),
            onTap: () => editTiles(
              ['上家牌河', '对家牌河', '下家牌河'][i],
              rivers[i],
              (v) => rivers[i] = v,
            ),
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('其他可见牌', style: TextStyle(fontSize: 13)),
          subtitle: Text(
            '${publicTiles.length} 张 · 不重复登记牌河和自身副露',
            style: const TextStyle(color: muted, fontSize: 12),
          ),
          trailing: const Icon(Icons.chevron_right, size: 18),
          onTap: () => editTiles('其他可见牌', publicTiles, (v) => publicTiles = v),
        ),
      ],
    ),
  );
  List<Widget> replayPage() => [
    Glass(
      child: Row(
        children: [
          Expanded(child: metric('${journal.entries.length}', '已保存的学习记录')),
          FilledButton.icon(
            onPressed: ready ? recordResult : null,
            icon: const Icon(Icons.flag_outlined),
            label: const Text('记录结果'),
          ),
        ],
      ),
    ),
    const SizedBox(height: 18),
    Row(
      children: [
        const Expanded(child: Text('最近记录', style: TextStyle(fontSize: 18))),
        TextButton.icon(
          onPressed: exportJournal,
          icon: const Icon(Icons.file_download_outlined),
          label: const Text('导出'),
        ),
      ],
    ),
    const SizedBox(height: 12),
    if (journal.entries.isEmpty)
      const Glass(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 38),
          child: Center(
            child: Text(
              '还没有记录\n在牌桌保存一手，开始积累自己的经验。',
              textAlign: TextAlign.center,
              style: TextStyle(color: muted, height: 2),
            ),
          ),
        ),
      )
    else
      ...journal.entries.reversed.map(
        (e) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Glass(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    pill(
                      e['kind'] == 'result'
                          ? '本局结果'
                          : e['kind'] == 'decision'
                          ? '出牌记录'
                          : '手牌快照',
                    ),
                    const Spacer(),
                    Text(
                      DateTime.parse(e['time'])
                          .toIso8601String()
                          .substring(0, 16)
                          .replaceAll('T', ' '),
                      style: const TextStyle(color: muted, fontSize: 11),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (e['kind'] == 'result')
                  Text(
                    '${e['outcome']} · 净得分 ${e['score']}',
                    style: const TextStyle(fontSize: 22, color: gold),
                  ),
                Wrap(
                  spacing: 4,
                  runSpacing: 9,
                  children: List<int>.from(e['hand'] ?? [])
                      .map((t) => TileFace(t, size: 28))
                      .toList(),
                ),
                if (e['actualDiscard'] != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      '实际打出：${MahjongEngine.tileName(e['actualDiscard'])}',
                      style: const TextStyle(color: mint),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
  ];
  List<Widget> settingsPage() => [
    const Glass(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionTitle('只读牌桌，不代替你操作'),
          SizedBox(height: 16),
          Text(
            '所有图像识别与牌效计算都在本机进行。请选择清晰的游戏画面，动画、遮挡、缩放均可能影响结果。识别不符时，请停止读取后手动校正。',
            style: TextStyle(color: muted, height: 1.9),
          ),
          SizedBox(height: 18),
          Text('风险说明', style: TextStyle(color: gold)),
          SizedBox(height: 8),
          Text(
            '点炮风险是启发式参考，未经真实牌谱校准。进张数量依赖公开信息完整性，不是胜率。',
            style: TextStyle(color: muted, height: 1.9),
          ),
        ],
      ),
    ),
    const SizedBox(height: 18),
    Glass(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionTitle('读取与权限'),
          const SizedBox(height: 12),
          Text(
            Platform.isMacOS
                ? 'macOS 14 或更高版本支持窗口捕获。请在系统设置允许屏幕录制，再选择游戏窗口。'
                : 'Android 使用系统屏幕共享，仅在授权后读取。通知栏可随时停止；显示悬浮建议需要悬浮窗权限。',
            style: const TextStyle(color: muted, height: 1.9),
          ),
          if (Platform.isMacOS)
            TextButton(
              onPressed: () => channel.invokeMethod('openPermissionSettings'),
              child: const Text('打开屏幕录制设置'),
            ),
        ],
      ),
    ),
    const SizedBox(height: 18),
    const Glass(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionTitle('雀研 · 本地学习助手'),
          SizedBox(height: 12),
          Text(
            '开发验收版本\n原模型仅供本机移植验证，未经授权不公开分发。',
            style: TextStyle(color: muted, height: 1.9),
          ),
        ],
      ),
    ),
  ];
}
