import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';

const ink = Color(0xff102d31),
    jade = Color(0xff103f3c),
    mint = Color(0xffa9dcca),
    gold = Color(0xfff3d69c),
    muted = Color(0xffa1b7b3);

class Glass extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final bool highlight;
  const Glass({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(24),
    this.highlight = false,
  });
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(26),
    child: BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: highlight
                ? [const Color(0x3339bb96), const Color(0x15139580)]
                : [const Color(0x19ffffff), const Color(0x08ffffff)],
          ),
          border: Border.all(
            color: highlight
                ? mint.withValues(alpha: .3)
                : Colors.white.withValues(alpha: .12),
          ),
        ),
        child: child,
      ),
    ),
  );
}

class TileFace extends StatelessWidget {
  final int tile;
  final double size;
  final VoidCallback? onTap;
  final bool selected;
  const TileFace(
    this.tile, {
    super.key,
    this.size = 44,
    this.onTap,
    this.selected = false,
  });
  @override
  Widget build(BuildContext c) => Semantics(
    label: tile < 27
        ? '${tile % 9 + 1}${['万', '筒', '条'][tile ~/ 9]}'
        : ['东', '南', '西', '北', '中', '发', '白'][tile - 27],
    button: onTap != null,
    child: Tooltip(
      message: onTap != null ? '点击移除或选择' : '麻将牌',
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: size,
          height: size * 1.42,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(size * .13),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xfffffff6), Color(0xffe1e6d6)],
            ),
            border: Border.all(
              color: selected ? gold : const Color(0xffe2e8d9),
              width: selected ? 2 : 1,
            ),
            boxShadow: [
              const BoxShadow(color: Color(0xff588c76), offset: Offset(0, 4)),
              BoxShadow(
                color: Colors.black.withValues(alpha: .25),
                blurRadius: 8,
                offset: const Offset(0, 7),
              ),
            ],
          ),
          child: CustomPaint(painter: TilePainter(tile)),
        ),
      ),
    ),
  );
}

class TilePainter extends CustomPainter {
  final int tile;
  TilePainter(this.tile);
  @override
  void paint(Canvas canvas, Size s) {
    final red = Paint()..color = const Color(0xffb94337),
        green = Paint()..color = const Color(0xff17694d),
        blue = Paint()..color = const Color(0xff264d70);
    void text(String t, double y, double font, Color color) {
      final p = TextPainter(
        text: TextSpan(
          text: t,
          style: TextStyle(
            fontSize: font,
            fontWeight: FontWeight.w800,
            color: color,
            fontFamily: 'PingFang SC',
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      p.paint(canvas, Offset((s.width - p.width) / 2, y));
    }

    if (tile < 9) {
      text(
        ['一', '二', '三', '四', '五', '六', '七', '八', '九'][tile],
        s.height * .10,
        s.width * .48,
        red.color,
      );
      text('萬', s.height * .43, s.width * .48, red.color);
      return;
    }
    if (tile >= 27) {
      text(
        ['東', '南', '西', '北', '中', '發', '白'][tile - 27],
        s.height * .23,
        s.width * .67,
        tile == 31 ? red.color : green.color,
      );
      return;
    }
    final n = tile % 9 + 1;
    final positions = <Offset>[];
    if (n == 1) {
      positions.add(Offset(s.width * .5, s.height * .5));
    } else {
      final rows = (n / 3).ceil(), cols = math.min(3, n);
      for (var i = 0; i < n; i++) {
        final row = i ~/ 3;
        final count = math.min(cols, n - row * 3);
        positions.add(
          Offset(
            s.width * (.5 + (i % 3 - (count - 1) / 2) * .24),
            s.height * (.5 + (row - (rows - 1) / 2) * .23),
          ),
        );
      }
    }
    for (var i = 0; i < positions.length; i++) {
      final p = positions[i];
      if (tile < 18) {
        final radius = s.width * (n == 1 ? .24 : .085);
        canvas.drawCircle(p, radius, i % 3 == 1 ? red : blue);
        canvas.drawCircle(
          p,
          radius * .52,
          Paint()..color = const Color(0xfff4f5df),
        );
        canvas.drawCircle(p, radius * .23, green);
      } else {
        final width = s.width * (n == 1 ? .18 : .09);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: p,
              width: width,
              height: s.height * (n == 1 ? .42 : .16),
            ),
            Radius.circular(width / 2),
          ),
          green,
        );
        canvas.drawLine(
          Offset(p.dx - width / 2, p.dy),
          Offset(p.dx + width / 2, p.dy),
          Paint()
            ..color = const Color(0xff9dc69c)
            ..strokeWidth = 2,
        );
      }
    }
  }

  @override
  bool shouldRepaint(TilePainter old) => old.tile != tile;
}

class SectionTitle extends StatelessWidget {
  final String title;
  final String? eyebrow;
  final Widget? trailing;
  const SectionTitle(this.title, {super.key, this.eyebrow, this.trailing});
  @override
  Widget build(BuildContext c) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (eyebrow != null)
              Text(
                eyebrow!,
                style: const TextStyle(
                  fontSize: 10,
                  letterSpacing: 2,
                  color: mint,
                ),
              ),
            if (eyebrow != null) const SizedBox(height: 6),
            Text(
              title,
              style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
      ?trailing,
    ],
  );
}
