import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

/// The ScrollVow mark: a copper "W" under a short bar.
///
/// The geometry is shared with tool/branding/generate_icons.py, which renders
/// the app icon and launch image, so the three cannot drift apart.
class SvLogo extends StatelessWidget {
  const SvLogo({super.key, this.size = 72, this.showTile = true});

  final double size;

  /// Draws the rounded graphite tile behind the mark, as on the app icon.
  final bool showTile;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'ScrollVow',
      image: true,
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _LogoPainter(showTile: showTile)),
      ),
    );
  }
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter({required this.showTile});

  final bool showTile;

  static const List<Offset> _bar = [Offset(0.405, 0.285), Offset(0.595, 0.285)];
  static const List<Offset> _w = [
    Offset(0.245, 0.395),
    Offset(0.372, 0.715),
    Offset(0.500, 0.470),
    Offset(0.628, 0.715),
    Offset(0.755, 0.395),
  ];
  static const double _stroke = 0.038;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    if (showTile) {
      final tile = RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, side, side),
        Radius.circular(side * 0.22),
      );
      canvas.drawRRect(tile, Paint()..color = SvPalette.graphite);
    }

    final paint = Paint()
      ..color = SvPalette.copper
      ..style = PaintingStyle.stroke
      ..strokeWidth = side * _stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawLine(_bar[0] * side, _bar[1] * side, paint);

    final path = Path()..moveTo(_w.first.dx * side, _w.first.dy * side);
    for (final point in _w.skip(1)) {
      path.lineTo(point.dx * side, point.dy * side);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_LogoPainter oldDelegate) => oldDelegate.showTile != showTile;
}

/// The wordmark: "scroll" in the text colour, "vow." in copper.
class SvWordmark extends StatelessWidget {
  const SvWordmark({super.key, this.fontSize = 34});

  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: 'ScrollVow',
      child: ExcludeSemantics(
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: 'scroll',
                style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.8,
                  color: scheme.onSurface,
                ),
              ),
              TextSpan(
                text: 'vow.',
                style: TextStyle(
                  fontSize: fontSize * 0.6,
                  fontWeight: FontWeight.w600,
                  color: scheme.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
