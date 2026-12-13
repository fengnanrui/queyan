enum RecognitionProfile { weile, generic, joypip }

enum HandEdge { auto, bottom, top, left, right }

class NormalizedRegion {
  final double x, y, width, height;
  const NormalizedRegion(this.x, this.y, this.width, this.height);
  bool get isValid =>
      [x, y, width, height].every((v) => v.isFinite) &&
      x >= 0 &&
      y >= 0 &&
      width > 0 &&
      height > 0 &&
      x + width <= 1 &&
      y + height <= 1;
  Map<String, dynamic> toJson() => {
    'x': x,
    'y': y,
    'width': width,
    'height': height,
  };
  factory NormalizedRegion.fromJson(Map<String, dynamic> j) => NormalizedRegion(
    (j['x'] as num).toDouble(),
    (j['y'] as num).toDouble(),
    (j['width'] as num).toDouble(),
    (j['height'] as num).toDouble(),
  );
}

class RecognitionConfig {
  final RecognitionProfile profile;
  final HandEdge handEdge;
  final NormalizedRegion? handRect, wallRect;
  final double confidence;
  const RecognitionConfig({
    this.profile = RecognitionProfile.weile,
    this.handEdge = HandEdge.auto,
    this.handRect,
    this.wallRect,
    this.confidence = .25,
  });
  void validate() {
    if (!confidence.isFinite || confidence <= 0 || confidence > 1) {
      throw ArgumentError('识别阈值需在0到1之间');
    }
    if (handRect != null && !handRect!.isValid) {
      throw ArgumentError('手牌区域须位于图片内');
    }
    if (wallRect != null && !wallRect!.isValid) {
      throw ArgumentError('牌墙区域须位于图片内');
    }
  }

  Map<String, dynamic> toJson() => {
    'profile': profile.name,
    'handEdge': handEdge.name,
    'handRect': handRect?.toJson(),
    'wallRect': wallRect?.toJson(),
    'confidence': confidence,
  };
  factory RecognitionConfig.fromJson(Map<String, dynamic> j) {
    final c = RecognitionConfig(
      profile: RecognitionProfile.values.byName(
        j['profile'] as String? ?? 'weile',
      ),
      handEdge: HandEdge.values.byName(j['handEdge'] as String? ?? 'auto'),
      handRect: j['handRect'] == null
          ? null
          : NormalizedRegion.fromJson(Map<String, dynamic>.from(j['handRect'])),
      wallRect: j['wallRect'] == null
          ? null
          : NormalizedRegion.fromJson(Map<String, dynamic>.from(j['wallRect'])),
      confidence: (j['confidence'] as num? ?? .25).toDouble(),
    );
    c.validate();
    return c;
  }
}
