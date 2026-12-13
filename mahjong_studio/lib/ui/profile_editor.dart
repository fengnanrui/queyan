import 'dart:typed_data';

import 'region_picker.dart';

import 'package:flutter/material.dart';

import '../services/game_profiles.dart';
import '../engine/rule_engine.dart';
import '../engine/mahjong_engine.dart';
import '../recognition/config.dart';

class ProfileEditor extends StatefulWidget {
  final GameProfile profile;
  final Uint8List? image;
  const ProfileEditor({super.key, required this.profile, this.image});
  @override
  State<ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<ProfileEditor> {
  late final TextEditingController name, app, handRegion, wallRegion;
  late String rule;
  late int wild, copies, missing;
  late bool pairs, orphans;
  late RecognitionProfile recognition;
  late HandEdge edge;
  late double confidence;
  String? error;
  String regionText(NormalizedRegion? r) =>
      r == null ? '' : '${r.x}, ${r.y}, ${r.width}, ${r.height}';
  @override
  void initState() {
    super.initState();
    final p = widget.profile, r = p.rules, v = p.vision;
    name = TextEditingController(text: p.name);
    app = TextEditingController(text: p.application);
    handRegion = TextEditingController(text: regionText(v.handRect));
    wallRegion = TextEditingController(text: regionText(v.wallRect));
    rule = r.profile;
    wild = r.wildcardTile ?? 31;
    copies = r.wildcardCopies;
    missing = r.missingSuit ?? 0;
    pairs = r.sevenPairs;
    orphans = r.thirteenOrphans;
    recognition = v.profile;
    edge = v.handEdge;
    confidence = v.confidence;
  }

  @override
  void dispose() {
    for (final c in [name, app, handRegion, wallRegion]) {
      c.dispose();
    }
    super.dispose();
  }

  NormalizedRegion? parse(String text) {
    if (text.trim().isEmpty) return null;
    final values = text
        .split(RegExp(r'[,，\s]+'))
        .where((v) => v.isNotEmpty)
        .map(double.parse)
        .toList();
    if (values.length != 4) throw const FormatException('区域请输入四个数字');
    final r = NormalizedRegion(values[0], values[1], values[2], values[3]);
    if (!r.isValid) throw const FormatException('区域需位于图片内，坐标比例为 0 到 1');
    return r;
  }

  Widget select<T>(
    String label,
    T value,
    Map<T, String> choices,
    ValueChanged<T> changed,
  ) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: DropdownButtonFormField<T>(
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: choices.entries
          .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
          .toList(),
      onChanged: (v) {
        if (v != null) setState(() => changed(v));
      },
    ),
  );
  Future<void> pickRegion(
    TextEditingController controller,
    String title,
  ) async {
    final r = await showDialog<NormalizedRegion>(
      context: context,
      builder: (_) => RegionPicker(image: widget.image!, title: title),
    );
    if (r != null && mounted) setState(() => controller.text = regionText(r));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('游戏与识别配置'),
    content: SizedBox(
      width: 560,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              decoration: const InputDecoration(
                labelText: '配置名称',
                helperText: '改名保存为新配置，可为不同 App 分别保留',
              ),
            ),
            TextField(
              controller: app,
              decoration: const InputDecoration(
                labelText: '关联 Mac 应用名称（可选）',
                helperText: '与选择窗口时显示的应用名一致时自动切换',
              ),
            ),
            select('麻将规则', rule, {
              'standard': '普通麻将',
              'sichuan': '四川麻将',
              'wildcard': '癞子麻将',
              'legacy': '原助手兼容',
            }, (v) => rule = v),
            if (rule == 'sichuan')
              select('本局定缺', missing, {
                0: '万',
                1: '筒',
                2: '条',
              }, (v) => missing = v),
            if (rule == 'wildcard') ...[
              select('癞子牌', wild, {
                for (var i = 0; i < 34; i++) i: MahjongEngine.tileName(i),
              }, (v) => wild = v),
              select('牌库中的癞子总数', copies, {4: '四张', 8: '八张'}, (v) => copies = v),
            ],
            if (rule != 'legacy') ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('允许七对'),
                value: pairs,
                onChanged: (v) => setState(() => pairs = v),
              ),
              if (rule != 'sichuan')
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('允许十三幺'),
                  value: orphans,
                  onChanged: (v) => setState(() => orphans = v),
                ),
            ],
            select('画面适配', recognition, {
              RecognitionProfile.generic: '通用画面 · 自选布局',
              RecognitionProfile.weile: '原微乐画面兼容',
              RecognitionProfile.joypip: 'JoyPip 四川麻将横向牌桌',
            }, (v) => recognition = v),
            select('手牌所在边缘', edge, {
              HandEdge.auto: '自动判断',
              HandEdge.bottom: '下方',
              HandEdge.top: '上方',
              HandEdge.left: '左侧',
              HandEdge.right: '右侧',
            }, (v) => edge = v),
            const SizedBox(height: 12),
            if (widget.image != null)
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => pickRegion(handRegion, '框选手牌'),
                    icon: const Icon(Icons.crop),
                    label: const Text('框选手牌'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => pickRegion(wallRegion, '框选剩余牌数'),
                    icon: const Icon(Icons.crop_free),
                    label: const Text('框选牌数'),
                  ),
                ],
              ),
            TextField(
              controller: handRegion,
              decoration: const InputDecoration(
                labelText: '手牌区域（可选）',
                helperText: '左、上、宽、高比例，例如 0.1, 0.8, 0.8, 0.2',
              ),
            ),
            TextField(
              controller: wallRegion,
              decoration: const InputDecoration(
                labelText: '剩余牌数区域（可选）',
                helperText: '需包含完整绿色计数框；留空不使用固定位置',
              ),
            ),
            const SizedBox(height: 12),
            Text('识别阈值 ${confidence.toStringAsFixed(2)}'),
            Slider(
              value: confidence,
              min: .05,
              max: 1,
              divisions: 19,
              onChanged: (v) => setState(() => confidence = v),
            ),
            const Text('通用配置不推测自摸按钮及固定牌河。地方番型、起和限制及结算需按实际游戏核对。'),
            if (error != null)
              Text(error!, style: const TextStyle(color: Colors.redAccent)),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          try {
            if (name.text.trim().isEmpty) {
              throw const FormatException('请输入配置名称');
            }
            final v = RecognitionConfig(
              profile: recognition,
              handEdge: edge,
              handRect: parse(handRegion.text),
              wallRect: parse(wallRegion.text),
              confidence: confidence,
            );
            v.validate();
            Navigator.pop(
              context,
              GameProfile(
                name.text.trim(),
                RuleConfig(
                  profile: rule,
                  wildcardTile: wild,
                  wildcardCopies: copies,
                  missingSuit: missing,
                  sevenPairs: pairs,
                  thirteenOrphans: rule != 'sichuan' && orphans,
                  allowQuadPairs: widget.profile.rules.allowQuadPairs,
                ),
                v,
                application: app.text.trim(),
              ),
            );
          } catch (e) {
            setState(() => error = e.toString());
          }
        },
        child: const Text('保存配置'),
      ),
    ],
  );
}
