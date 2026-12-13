import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../recognition/config.dart';

/// The image is laid out at its real aspect ratio so normalized coordinates
/// never include letterbox padding on a phone or a desktop window.
class RegionPicker extends StatefulWidget {
  final Uint8List image;
  final String title;
  const RegionPicker({super.key, required this.image, required this.title});
  @override
  State<RegionPicker> createState() => _RegionPickerState();
}

class _RegionPickerState extends State<RegionPicker> {
  Offset? start, end;
  double? aspect;
  @override
  void initState() {
    super.initState();
    final stream = MemoryImage(widget.image).resolve(ImageConfiguration.empty);
    late ImageStreamListener listener;
    listener = ImageStreamListener((info, _) {
      if (mounted) {
        setState(() => aspect = info.image.width / info.image.height);
      }
      stream.removeListener(listener);
    });
    stream.addListener(listener);
  }

  Rect? get selection =>
      start == null || end == null ? null : Rect.fromPoints(start!, end!);
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 760,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('在图片上拖动，框住完整区域。重新拖动可调整。'),
            const SizedBox(height: 12),
            if (aspect == null)
              const CircularProgressIndicator()
            else
              AspectRatio(
                aspectRatio: aspect!,
                child: LayoutBuilder(
                  builder: (context, c) {
                    Offset normalize(Offset p) => Offset(
                      (p.dx / c.maxWidth).clamp(0, 1),
                      (p.dy / c.maxHeight).clamp(0, 1),
                    );
                    final rect = selection;
                    return GestureDetector(
                      onPanStart: (d) => setState(() {
                        start = normalize(d.localPosition);
                        end = start;
                      }),
                      onPanUpdate: (d) =>
                          setState(() => end = normalize(d.localPosition)),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.memory(widget.image, fit: BoxFit.fill),
                          if (rect != null)
                            Positioned(
                              left: rect.left * c.maxWidth,
                              top: rect.top * c.maxHeight,
                              width: rect.width * c.maxWidth,
                              height: rect.height * c.maxHeight,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: Colors.tealAccent.withValues(
                                    alpha: .2,
                                  ),
                                  border: Border.all(
                                    color: Colors.tealAccent,
                                    width: 2,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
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
        onPressed:
            selection == null ||
                selection!.width < .01 ||
                selection!.height < .01
            ? null
            : () {
                final r = selection!;
                Navigator.pop(
                  context,
                  NormalizedRegion(r.left, r.top, r.width, r.height),
                );
              },
        child: const Text('使用区域'),
      ),
    ],
  );
}
