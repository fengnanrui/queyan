import 'config.dart';
import 'joypip.dart';
export 'config.dart';

import 'dart:math' as math;

import 'table_vision.dart';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:onnxruntime/onnxruntime.dart';

class TileDetection {
  final int? tile;
  final String label;
  final double confidence, x, y, width, height;
  const TileDetection(
    this.tile,
    this.label,
    this.confidence,
    this.x,
    this.y,
    this.width,
    this.height,
  );
  double get cx => x + width / 2;
  double get cy => y + height / 2;
}

class FrameResult {
  final List<TileDetection> detections;
  final List<int> hand;
  final List<List<int>> rivers;
  final int? wallRemaining;
  final double? wallConfidence;
  final bool? selfDraw;
  final List<int>? selectable;
  final List<String> warnings;
  const FrameResult({
    required this.detections,
    required this.hand,
    this.rivers = const [[], [], []],
    this.wallRemaining,
    this.wallConfidence,
    this.selfDraw,
    this.selectable,
    this.warnings = const [],
  });
}

class MahjongRecognizer {
  JoyPipFaces? _joyPip;
  OrtSession? _session;
  List<String> _labels = [];
  Future<void> initialize() async {
    if (_session != null) return;
    OrtEnv.instance.init();
    final options = OrtSessionOptions();
    try {
      final data = await rootBundle.load('assets/models/weights.onnx');
      _labels = (await rootBundle.loadString('assets/models/class_names.txt'))
          .trim()
          .split(RegExp(r'\s+'));
      _session = OrtSession.fromBuffer(data.buffer.asUint8List(), options);
    } finally {
      options.release();
    }
  }

  static int? tileId(String label) {
    const honors = {
      'EW': 27,
      'SW': 28,
      'WW': 29,
      'NW': 30,
      'RD': 31,
      'GD': 32,
      'WD': 33,
    };
    if (honors.containsKey(label)) return honors[label];
    if (label.length != 2) return null;
    final n = int.tryParse(label[0]);
    final suit = {'C': 0, 'D': 9, 'B': 18}[label[1]];
    return n != null && n >= 1 && n <= 9 && suit != null ? suit + n - 1 : null;
  }

  Future<FrameResult> recognize(
    Uint8List png, {
    RecognitionConfig config = const RecognitionConfig(),
  }) async {
    config.validate();
    if (config.profile == RecognitionProfile.joypip) {
      _joyPip ??= JoyPipFaces(
        await rootBundle.loadString('assets/models/joypip-faces.json'),
      );
      final row = await compute(readJoyPip, (png, _joyPip!, config.handRect));
      return FrameResult(
        detections: [
          for (final t in row)
            TileDetection(
              t.id,
              '',
              1,
              t.box.x.toDouble(),
              t.box.y.toDouble(),
              t.box.w.toDouble(),
              t.box.h.toDouble(),
            ),
        ],
        hand: [for (final t in row) t.id],
        selectable: [
          for (final t in row)
            if (t.enabled) t.id,
        ],
        warnings: const ['JoyPip 四川桌：请按游戏提示完成换三张、定缺和胡牌。终局后可记录结果。'],
      );
    }
    await initialize();
    final prepared = await compute(prepareConfiguredFrame, (png, config));
    final data = prepared.data, scale = prepared.scale;
    final dx = prepared.dx, dy = prepared.dy;
    const size = 640;
    final tensor = OrtValueTensor.createTensorWithDataList(data, [
      1,
      3,
      size,
      size,
    ]);
    final run = OrtRunOptions();
    List<OrtValue?>? outputs;
    final candidates = <TileDetection>[];
    try {
      outputs = await _session!.runAsync(run, {
        _session!.inputNames.first: tensor,
      });
      final planes = (outputs!.first!.value as List).first as List;
      if (planes.length != 46) throw StateError('不支持的模型输出维度 ${planes.length}');
      final count = (planes.first as List).length;
      for (var i = 0; i < count; i++) {
        var best = 0;
        double confidence = 0;
        for (var c = 0; c < 42; c++) {
          final v = ((planes[c + 4] as List)[i] as num).toDouble();
          if (v > confidence) {
            confidence = v;
            best = c;
          }
        }
        if (confidence < config.confidence) continue;
        double at(int p) => ((planes[p] as List)[i] as num).toDouble();
        final x1 = math.max(0, ((at(0) - at(2) / 2 - dx) / scale).toInt());
        final y1 = math.max(0, ((at(1) - at(3) / 2 - dy) / scale).toInt());
        final x2 = math.min(
          prepared.width,
          ((at(0) + at(2) / 2 - dx) / scale).toInt(),
        );
        final y2 = math.min(
          prepared.height,
          ((at(1) + at(3) / 2 - dy) / scale).toInt(),
        );
        if (x2 <= x1 || y2 <= y1) continue;
        candidates.add(
          TileDetection(
            tileId(_labels[best]),
            _labels[best],
            confidence,
            x1.toDouble(),
            y1.toDouble(),
            (x2 - x1).toDouble(),
            (y2 - y1).toDouble(),
          ),
        );
      }
    } finally {
      tensor.release();
      run.release();
      for (final output in outputs ?? <OrtValue?>[]) {
        output?.release();
      }
    }
    candidates.sort((a, b) => b.confidence.compareTo(a.confidence));
    final detections = <TileDetection>[];
    for (final d in candidates) {
      if (detections.any((other) => _iou(d, other) > .45)) continue;
      if (config.profile == RecognitionProfile.generic &&
          d.tile == 10 &&
          prepared.hasThreeDiagonalDots(d)) {
        detections.add(
          TileDetection(11, '3D', d.confidence, d.x, d.y, d.width, d.height),
        );
      } else {
        detections.add(d);
      }
    }
    final selected = selectConfiguredHand(
      detections,
      prepared.width.toDouble(),
      prepared.height.toDouble(),
      config,
    );
    final wall = prepared.wall;
    return FrameResult(
      wallRemaining: wall.$1,
      wallConfidence: wall.$2,
      selfDraw: prepared.selfDraw,
      rivers: config.profile == RecognitionProfile.weile
          ? detectRivers(
              detections,
              selected,
              prepared.width.toDouble(),
              prepared.height.toDouble(),
            )
          : const [[], [], []],
      detections: detections,
      hand: selected.map((e) => e.tile!).toList(),
      warnings: [
        if (config.profile == RecognitionProfile.generic)
          '通用布局：该游戏尚未验证准确率；未启用原微乐自摸、牌河及固定牌墙区域。',
        '图像识别存在误差，请核对手牌与公开牌。',
        if (selected.isEmpty) '未找到可靠手牌行。',
      ],
    );
  }

  static List<TileDetection> selectConfiguredHand(
    List<TileDetection> all,
    double width,
    double height,
    RecognitionConfig config,
  ) {
    final rect = config.handRect;
    if (rect != null) {
      final selected = all
          .where(
            (d) =>
                d.tile != null &&
                d.cx / width >= rect.x &&
                d.cx / width <= rect.x + rect.width &&
                d.cy / height >= rect.y &&
                d.cy / height <= rect.y + rect.height,
          )
          .toList();
      final vertical =
          config.handEdge == HandEdge.left || config.handEdge == HandEdge.right;
      selected.sort(
        (a, b) => (vertical ? a.y : a.x).compareTo(vertical ? b.y : b.x),
      );
      return selected;
    }
    final candidates = config.profile == RecognitionProfile.generic
        ? all.where((d) => d.tile != null).toList()
        : all;
    return chooseHand(candidates, width, height, edge: config.handEdge);
  }

  static List<TileDetection> chooseHand(
    List<TileDetection> all,
    double width,
    double height, {
    HandEdge edge = HandEdge.auto,
  }) {
    final edges = [
      all.where((d) => d.cy >= height * .8).toList(),
      all.where((d) => d.cy <= height * .2).toList(),
      all.where((d) => d.cx <= width * .2).toList(),
      all.where((d) => d.cx >= width * .8).toList(),
    ];
    double confidence(List<TileDetection> row) =>
        row.fold(0, (v, d) => v + d.confidence);
    bool better(List<TileDetection> a, List<TileDetection> b) =>
        a.length > b.length ||
        (a.length == b.length && confidence(a) > confidence(b));
    var best = <TileDetection>[];
    for (var side = 0; side < 4; side++) {
      if (edge != HandEdge.auto && side != edge.index - 1) continue;
      final vertical = side >= 2;
      var row = <TileDetection>[];
      for (final anchor in edges[side]) {
        final cluster = edges[side]
            .where(
              (d) =>
                  (vertical ? d.cx - anchor.cx : d.cy - anchor.cy).abs() <=
                  (vertical ? width : height) * .055,
            )
            .toList();
        if (better(cluster, row)) row = cluster;
      }
      row.sort(
        (a, b) => (vertical ? a.y : a.x).compareTo(vertical ? b.y : b.x),
      );
      if (!vertical && row.length > 1) {
        final widths = row.map((d) => d.width).toList()..sort();
        final limit = widths[widths.length ~/ 2] * 1.8;
        final segments = <List<TileDetection>>[
          [row.first],
        ];
        for (final item in row.skip(1)) {
          if (item.cx - segments.last.last.cx > limit) {
            segments.add([item]);
          } else {
            segments.last.add(item);
          }
        }
        row = segments.first;
        for (final segment in segments.skip(1)) {
          if (better(segment, row)) row = segment;
        }
      }
      if (better(row, best)) best = row;
    }
    return best.where((d) => d.tile != null).toList();
  }

  static List<List<int>> detectRivers(
    List<TileDetection> detections,
    List<TileDetection> own,
    double width,
    double height,
  ) {
    final items = detections
        .where((d) => d.tile != null && !own.contains(d))
        .toList();
    List<TileDetection> cluster(List<TileDetection> candidates, bool vertical) {
      var best = <TileDetection>[];
      for (final anchor in candidates) {
        final row = candidates
            .where(
              (d) =>
                  (vertical
                          ? d.cx / width - anchor.cx / width
                          : d.cy / height - anchor.cy / height)
                      .abs() <=
                  .035,
            )
            .toList();
        if (row.length > best.length) best = row;
      }
      return best;
    }

    final top = cluster(
      items
          .where(
            (d) =>
                d.cy / height >= .18 &&
                d.cy / height <= .45 &&
                d.cx / width >= .18 &&
                d.cx / width <= .84,
          )
          .toList(),
      false,
    );
    final used = <TileDetection>{if (top.length >= 3) ...top};
    final bottom = cluster(
      items
          .where(
            (d) =>
                !used.contains(d) &&
                d.cy / height >= .44 &&
                d.cy / height <= .73 &&
                d.cx / width >= .18 &&
                d.cx / width <= .84,
          )
          .toList(),
      false,
    );
    if (bottom.length >= 3) used.addAll(bottom);
    final side = items
        .where(
          (d) =>
              !used.contains(d) && d.cy / height >= .3 && d.cy / height <= .66,
        )
        .toList();
    final left = cluster(
      side.where((d) => d.cx / width >= .15 && d.cx / width <= .39).toList(),
      true,
    );
    final right = cluster(
      side.where((d) => d.cx / width >= .61 && d.cx / width <= .86).toList(),
      true,
    );
    return [
      left,
      top,
      right,
    ].map((r) => r.map((d) => d.tile!).toList()).toList();
  }

  static double _iou(TileDetection a, TileDetection b) {
    final w = math.max(
      0.0,
      math.min(a.x + a.width, b.x + b.width) - math.max(a.x, b.x),
    );
    final h = math.max(
      0.0,
      math.min(a.y + a.height, b.y + b.height) - math.max(a.y, b.y),
    );
    final intersection = w * h;
    return intersection /
        (a.width * a.height + b.width * b.height - intersection);
  }

  void dispose() {
    _session?.release();
    _session = null;
  }
}

class PreparedFrame {
  final Float32List data;
  final double scale;
  final int width, height, dx, dy;
  final (int?, double) wall;
  final bool? selfDraw;
  // A two-dot face has an empty centre. Require all three coloured
  // pips along a diagonal and clear opposite corners before correcting it.
  bool hasThreeDiagonalDots(TileDetection box) {
    const size = 640, plane = size * size;
    final w = box.width * scale, h = box.height * scale;
    if (w < 16 || h < 16) return false;
    double ink(double x, double y) {
      final cx = dx + box.x * scale + x * w;
      final cy = dy + box.y * scale + y * h;
      var count = 0, total = 0;
      for (var row = (cy - h * .12).round(); row < cy + h * .12; row++) {
        for (var col = (cx - w * .14).round(); col < cx + w * .14; col++) {
          if (row < 0 || row >= size || col < 0 || col >= size) continue;
          final i = row * size + col;
          final r = data[i], g = data[plane + i], b = data[2 * plane + i];
          if (math.max(g, b) - r > .18) count++;
          total++;
        }
      }
      return total == 0 ? 0 : count / total;
    }

    if (ink(.5, .5) < .22) return false;
    final a = ink(.30, .25), b = ink(.70, .75);
    final c = ink(.70, .25), d = ink(.30, .75);
    return (a > .2 && b > .2 && c < .08 && d < .08) ||
        (c > .2 && d > .2 && a < .08 && b < .08);
  }

  PreparedFrame(
    this.data,
    this.scale,
    this.width,
    this.height,
    this.dx,
    this.dy,
    this.wall,
    this.selfDraw,
  );
}

PreparedFrame prepareFrame(Uint8List png) =>
    prepareConfiguredFrame((png, const RecognitionConfig()));
PreparedFrame prepareConfiguredFrame((Uint8List, RecognitionConfig) input) {
  final png = input.$1, config = input.$2;
  final source = img.decodeImage(png);
  if (source == null) throw const FormatException('无法读取图片');
  const size = 640;
  final scale = math.min(size / source.width, size / source.height);
  final w = (source.width * scale).round(), h = (source.height * scale).round();
  final dx = (size - w) ~/ 2, dy = (size - h) ~/ 2;
  final resized = img.copyResize(
    source,
    width: w,
    height: h,
    interpolation: img.Interpolation.linear,
  );
  final data = Float32List(3 * size * size);
  data.fillRange(0, data.length, 114 / 255);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = resized.getPixel(x, y), i = (y + dy) * size + x + dx;
      data[i] = p.r / 255;
      data[size * size + i] = p.g / 255;
      data[2 * size * size + i] = p.b / 255;
    }
  }
  return PreparedFrame(
    data,
    scale,
    source.width,
    source.height,
    dx,
    dy,
    config.wallRect != null
        ? readConfiguredWall(
            img.copyCrop(
              source,
              x: (config.wallRect!.x * source.width).floor(),
              y: (config.wallRect!.y * source.height).floor(),
              width: math.max(
                1,
                (config.wallRect!.width * source.width).floor(),
              ),
              height: math.max(
                1,
                (config.wallRect!.height * source.height).floor(),
              ),
            ),
          )
        : config.profile == RecognitionProfile.weile
        ? readWall(source)
        : (null, 0.0),
    config.profile == RecognitionProfile.weile ? detectSelfDraw(source) : null,
  );
}
