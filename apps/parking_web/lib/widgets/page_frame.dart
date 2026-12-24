import 'package:flutter/material.dart';
import '../theme.dart';

/// Shared header, page width and margins.
class PageFrame extends StatelessWidget {
  const PageFrame({super.key, required this.child, this.action});
  final Widget child;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final gutter = width < 600 ? 20.0 : 40.0;
    Widget contained(Widget child) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1240),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: gutter),
          child: SizedBox(width: double.infinity, child: child),
        ),
      ),
    );
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          key: const Key('page-scroll'),
          child: Column(
            children: [
              contained(
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    children: [
                      const SpotlensMark(),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Spotlens',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -.6,
                          ),
                        ),
                      ),
                      ?action,
                    ],
                  ),
                ),
              ),
              SizedBox(height: width < 900 ? 16 : 40),
              contained(child),
              const SizedBox(height: 48),
            ],
          ),
        ),
      ),
    );
  }
}

/// A free space between two painted lines. Same drawing as favicon.svg.
class SpotlensMark extends StatelessWidget {
  const SpotlensMark({super.key, this.size = 34});
  final double size;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(size: Size.square(size), painter: const _MarkPainter()),
  );
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 64);
    RRect box(double x, double y, double w, double h, double r) =>
        RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r));
    canvas.drawRRect(
      box(0, 0, 64, 64, 16),
      Paint()..color = ParkingColors.asphalt,
    );
    final line = Paint()..color = Colors.white;
    for (final x in [13.0, 46.0]) {
      canvas.drawRRect(box(x, 13, 5, 38, 2.5), line);
    }
    canvas.drawRRect(
      box(23, 17, 18, 30, 5),
      Paint()..color = ParkingColors.freeOnAsphalt,
    );
  }

  @override
  bool shouldRepaint(_MarkPainter oldDelegate) => false;
}
