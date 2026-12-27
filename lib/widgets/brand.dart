import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Mint is a leaf and a place that makes coins. The house shape is both: a coin whose edge is drawn
/// out to a leaf tip, with the coin's milled edge as the leaf's teeth.
///
/// Drawn around zero with a coin radius of 1. The Android icons are the same shape: tool/brand_icons.py.
Path _outline({int teeth = 0, double amp = 0, double tip = 0.34}) {
  const steps = 288;
  return Path()
    ..addPolygon([
      for (var i = 0; i < steps; i++)
        () {
          final a = 2 * math.pi * i / steps, off = _degreesFromTip(a);
          final r = 1 +
              tip * math.pow(math.max(0, 1 - off / 62), 2.1) +
              amp * math.cos((a - math.pi / 4) * teeth) * (1 - math.exp(-off * off / 25));
          return Offset(r * math.cos(a), -r * math.sin(a));
        }(),
    ], true);
}

double _degreesFromTip(double a) {
  final d = (a * 180 / math.pi - 45).abs() % 360;
  return d > 180 ? 360 - d : d;
}

final _coinLeaf = _outline(teeth: 36, amp: 0.035), _face = _outline();
final _tileShape = _outline(teeth: 32, amp: 0.03);

final _veins = () {
  // Along the leaf, and to its side.
  Offset at(double along, [double side = 0]) => Offset(along + side, -along + side) * math.sqrt1_2;
  final path = Path()
    ..moveTo(at(-0.86).dx, at(-0.86).dy)
    ..lineTo(at(0.98).dx, at(0.98).dy);
  for (final (t, l) in const [(-0.48, 0.46), (-0.06, 0.5), (0.36, 0.36)]) {
    for (final side in const [1, -1]) {
      final from = at(t), bend = at(t + l * 0.42, side * l * 0.45), to = at(t + l * 0.98, side * l * 0.92);
      path
        ..moveTo(from.dx, from.dy)
        ..quadraticBezierTo(bend.dx, bend.dy, to.dx, to.dy);
    }
  }
  return path;
}();

const _gold = Color(0xFFD8A548), _shine = Color(0xFFF0CF87), _mint = Color(0xFF3C7D67);

/// The colours of the lock and start screens.
const brandDeep = Color(0xFF234E40);

Paint _stroke(Color color, double width) => Paint()
  ..color = color
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeCap = StrokeCap.round;

/// The logo, with [center] at the middle of its coin. In one [color], it is lines only.
void paintMintMark(Canvas canvas, Offset center, double radius, {Color? color}) {
  canvas
    ..save()
    ..translate(center.dx, center.dy)
    ..scale(radius);
  if (color == null) {
    canvas
      ..drawPath(_coinLeaf, Paint()..color = _gold)
      ..save()
      ..scale(0.885)
      ..drawPath(_face, Paint()..color = _shine)
      ..restore()
      ..save()
      ..scale(0.84)
      ..drawPath(_face, Paint()..color = _mint)
      ..restore();
  } else {
    canvas.drawPath(_face, _stroke(color, 0.17));
  }
  canvas
    ..scale(color == null ? 0.76 : 0.66)
    ..drawPath(_veins, _stroke(color ?? const Color(0xFFF3F7F1), color == null ? 0.11 : 0.2))
    ..restore();
}

/// The logo. Decoration: the words next to it say "Mint".
class MintMark extends StatelessWidget {
  const MintMark({super.key, this.size = 28, this.color});
  final double size;

  /// Draws lines in this colour only.
  final Color? color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
      child: CustomPaint(size: Size.square(size), painter: _MarkPainter(color)));
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.color);
  final Color? color;

  @override
  void paint(Canvas canvas, Size size) =>
      paintMintMark(canvas, size.center(Offset.zero), size.width / 2 / 1.09, color: color);

  @override
  bool shouldRepaint(_MarkPainter old) => old.color != color;
}

/// The house shape as a border, for tiles and buttons.
class CoinLeafBorder extends OutlinedBorder {
  const CoinLeafBorder({super.side});

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => _tileShape.transform(
      (Matrix4.translationValues(rect.center.dx, rect.center.dy, 0)
            ..scaleByDouble(rect.width / 2.1, rect.height / 2.1, 1, 1))
          .storage);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => getOuterPath(rect.deflate(side.strokeInset));

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style != BorderStyle.none) canvas.drawPath(getOuterPath(rect), side.toPaint());
  }

  @override
  ShapeBorder scale(double t) => CoinLeafBorder(side: side.scale(t));

  @override
  CoinLeafBorder copyWith({BorderSide? side}) => CoinLeafBorder(side: side ?? this.side);
}

/// Progress as a mint sprig: a leaf opens for each sixth, and the coin is at the end.
class Sprig extends StatelessWidget {
  const Sprig(this.fraction, {super.key});
  final double fraction;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '${(fraction * 100).floor()}%',
        child: CustomPaint(
          size: const Size(double.infinity, 46),
          painter: _SprigPainter(fraction.clamp(0, 1), context.series[0],
              Theme.of(context).colorScheme.surfaceContainerHighest, Theme.of(context).cardTheme.color!,
              rtl: Directionality.of(context) == TextDirection.rtl),
        ),
      );
}

final _leafPath = () {
  // Pointing right from its stem, 1 long.
  final upper = <Offset>[], lower = <Offset>[];
  for (var i = 0; i <= 60; i++) {
    final t = i / 60;
    final half = 0.32 * math.pow(math.sin(math.pi * math.pow(t, 0.8)).abs(), 0.85) +
        (t > 0.06 && t < 0.94 ? 0.03 * ((t * 7) % 1 - 0.5) : 0);
    upper.add(Offset(t, -half));
    lower.add(Offset(t, half));
  }
  return Path()..addPolygon([...upper, ...lower.reversed], true);
}();

class _SprigPainter extends CustomPainter {
  const _SprigPainter(this.fraction, this.grown, this.bare, this.vein, {required this.rtl});
  final double fraction;
  final Color grown, bare, vein;
  final bool rtl;

  static const _leaves = 6;

  @override
  void paint(Canvas canvas, Size size) {
    if (rtl) {
      canvas
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    final end = Offset(size.width - 16, 16), start = Offset(2, size.height - 12);
    Offset stem(double t) => Offset.lerp(start, end, t)! + Offset(0, 5 * math.sin(math.pi * t));
    void branch(double to, Color color) => canvas.drawPath(
        Path()..addPolygon([for (var i = 0; i <= 24; i++) stem(to * i / 24)], false), _stroke(color, 3));
    branch(1, bare);
    if (fraction > 0) branch(fraction, grown);
    for (var i = 0; i < _leaves; i++) {
      final open = (fraction * _leaves - i).clamp(0.0, 1.0), at = stem((i + 0.35) / (_leaves + 0.3));
      canvas
        ..save()
        ..translate(at.dx, at.dy)
        ..rotate(i.isEven ? -0.95 : 0.75)
        ..scale(20)
        ..drawPath(_leafPath, Paint()..color = Color.lerp(bare, grown, open)!)
        ..drawLine(const Offset(0.1, 0), const Offset(0.8, 0), _stroke(vein, 0.07))
        ..restore();
    }
    paintMintMark(canvas, end, 13, color: fraction >= 1 ? null : Color.lerp(bare, grown, fraction));
  }

  @override
  bool shouldRepaint(_SprigPainter old) =>
      old.fraction != fraction || old.grown != grown || old.bare != bare || old.vein != vein || old.rtl != rtl;
}

/// Leaves and coins in rows, behind the lock screen.
class MintPattern extends StatelessWidget {
  const MintPattern({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
      color: brandDeep, child: RepaintBoundary(child: CustomPaint(painter: const _PatternPainter(), child: child)));
}

class _PatternPainter extends CustomPainter {
  const _PatternPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    const across = 74.0, down = 62.0, leaf = Color(0x4D8CC0AA), coin = Color(0x40E0BC74);
    for (var row = 0; row * down < size.height + down; row++) {
      for (var i = 0; i * across < size.width + across; i++) {
        final at = Offset(i * across + (row.isOdd ? across / 2 : 0), row * down + 24);
        if ((row + i).isEven) {
          paintMintMark(canvas, at, 15, color: leaf);
        } else {
          canvas
            ..drawCircle(at, 15, _stroke(coin, 2))
            ..drawCircle(at, 10, _stroke(coin, 1.5));
        }
      }
    }
  }

  @override
  bool shouldRepaint(_PatternPainter old) => false;
}
