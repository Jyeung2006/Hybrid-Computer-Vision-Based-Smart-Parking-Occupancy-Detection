import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../data/lot_layout.dart';
import '../data/parking_snapshot.dart';
import '../theme.dart';

/// Shows which spaces are free, laid out like the real parking area.
class ParkingMap extends StatefulWidget {
  const ParkingMap({super.key, required this.name, required this.spaces});
  final String name;
  final List<ParkingSpace> spaces;

  @override
  State<ParkingMap> createState() => _ParkingMapState();
}

class _ParkingMapState extends State<ParkingMap>
    with SingleTickerProviderStateMixin {
  late final AnimationController entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  );

  void play() {
    if (MediaQuery.disableAnimationsOf(context)) {
      entrance.value = 1;
    } else {
      entrance.forward(from: 0);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (entrance.value == 0) play();
  }

  @override
  void didUpdateWidget(ParkingMap old) {
    super.didUpdateWidget(old);
    // Only a change of area replays the entrance, not each data refresh.
    if (old.name != widget.name) play();
  }

  @override
  void dispose() {
    entrance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = LotLayout.forSpaces(widget.spaces);
    final states = {for (final s in widget.spaces) s.id: s.state};
    return Semantics(
      container: true,
      label: mapDescription(widget.name, layout, states),
      child: LayoutBuilder(
        builder: (context, constraints) => ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: CustomPaint(
            size: Size(
              constraints.maxWidth,
              layout.height(constraints.maxWidth),
            ),
            painter: _LotPainter(layout, states, entrance),
          ),
        ),
      ),
    );
  }
}

/// The same information as the drawing, in words for screen readers.
String mapDescription(
  String name,
  LotLayout layout,
  Map<String, SpaceState> states,
) {
  final lines = <String>['Map of $name.'];
  for (final row in layout.rows) {
    String numbers(SpaceState state) => row.spots
        .where((spot) => states[spot.id] == state)
        .map((spot) => '${spot.number}')
        .join(', ');
    final free = numbers(SpaceState.free), unsure = numbers(SpaceState.unsure);
    lines.add(
      'Row ${row.number}: ${free.isEmpty ? 'no free spaces' : 'free $free'}'
      '${unsure.isEmpty ? '' : ', not sure $unsure'}.',
    );
  }
  return lines.join(' ');
}

class _LotPainter extends CustomPainter {
  _LotPainter(this.layout, this.states, this.entrance)
    : super(repaint: entrance);
  final LotLayout layout;
  final Map<String, SpaceState> states;
  final Animation<double> entrance;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = ParkingColors.asphalt);
    Rect place(Rect r) => Rect.fromLTWH(
      r.left * size.width,
      r.top * size.height,
      r.width * size.width,
      r.height * size.height,
    );
    for (final (kind, rect) in layout.ground) {
      _ground(canvas, kind, place(rect));
    }
    if (layout.pavement case final rect?) {
      _ground(canvas, GroundKind.planted, place(rect));
      _text(
        canvas,
        'Pavement',
        place(rect).center,
        const TextStyle(fontSize: 12, color: ParkingColors.paint),
      );
    }
    for (final (index, row) in layout.rows.indexed) {
      // Rows arrive one after another, then stay still.
      final start = index / layout.rows.length * .5;
      final t = Curves.easeOutCubic.transform(
        ((entrance.value - start) / .5).clamp(0.0, 1.0),
      );
      final free = row.spots
          .where((spot) => states[spot.id] == SpaceState.free)
          .length;
      _rowLabel(canvas, place(row.label), row.number, free, size.width);
      for (final spot in row.spots) {
        final rect = place(spot.rect);
        _lines(canvas, rect);
        if (t > 0) {
          _space(canvas, rect, spot, states[spot.id] ?? SpaceState.unsure, t);
        }
      }
    }
  }

  void _ground(Canvas canvas, GroundKind kind, Rect rect) {
    final box = RRect.fromRectAndRadius(
      rect.deflate(3),
      const Radius.circular(8),
    );
    canvas.drawRRect(box, Paint()..color = ParkingColors.asphaltLight);
    if (kind == GroundKind.noParking) {
      canvas.save();
      canvas.clipRRect(box);
      final stripe = Paint()
        ..color = ParkingColors.paint.withValues(alpha: .35)
        ..strokeWidth = 2;
      for (var x = rect.left - rect.height; x < rect.right; x += 12) {
        canvas.drawLine(
          Offset(x, rect.bottom),
          Offset(x + rect.height, rect.top),
          stripe,
        );
      }
      canvas.restore();
    }
  }

  void _lines(Canvas canvas, Rect rect) {
    final line = Paint()
      ..color = ParkingColors.paint.withValues(alpha: .4)
      ..strokeWidth = 1.5;
    if (layout.sideways) {
      canvas.drawLine(rect.topLeft, rect.topRight, line);
      canvas.drawLine(rect.bottomLeft, rect.bottomRight, line);
    } else {
      canvas.drawLine(rect.topLeft, rect.bottomLeft, line);
      canvas.drawLine(rect.topRight, rect.bottomRight, line);
    }
  }

  void _space(
    Canvas canvas,
    Rect rect,
    LotSpot spot,
    SpaceState state,
    double t,
  ) {
    TextStyle mark(Color color) => TextStyle(
      fontSize: (rect.shortestSide * .42).clamp(13, 26),
      fontWeight: FontWeight.w800,
      color: color.withValues(alpha: t),
    );
    switch (state) {
      case SpaceState.free:
        final inner = rect.deflate(3.5);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: inner.center,
              width: inner.width * (.7 + .3 * t),
              height: inner.height * (.7 + .3 * t),
            ),
            const Radius.circular(6),
          ),
          Paint()..color = ParkingColors.freeOnAsphalt.withValues(alpha: t),
        );
        _text(canvas, '${spot.number}', rect.center, mark(ParkingColors.ink));
      case SpaceState.taken:
        _car(canvas, rect, t);
      case SpaceState.unsure:
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect.deflate(4.5), const Radius.circular(6)),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = ParkingColors.unsureOnAsphalt.withValues(alpha: t),
        );
        _text(canvas, '?', rect.center, mark(ParkingColors.unsureOnAsphalt));
    }
  }

  /// A quiet car shape seen from above, so the free spaces stand out.
  void _car(Canvas canvas, Rect rect, double t) {
    final length = rect.longestSide * .8;
    final width = math.min(rect.shortestSide * .68, length * .5);
    canvas.save();
    canvas.translate(rect.center.dx, rect.center.dy);
    if (!layout.sideways) canvas.rotate(-math.pi / 2);
    final body = Paint()..color = ParkingColors.car.withValues(alpha: t);
    final glass = Paint()..color = ParkingColors.carGlass.withValues(alpha: t);
    void box(double x, double w, double h, double radius, Paint paint) =>
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset(x, 0), width: w, height: h),
            Radius.circular(radius),
          ),
          paint,
        );
    box(0, length, width, width * .32, body);
    box(-length * .05, length * .56, width * .76, width * .22, glass);
    box(-length * .05, length * .3, width * .66, width * .12, body);
    canvas.restore();
  }

  void _rowLabel(Canvas canvas, Rect rect, int row, int free, double width) {
    final large = width >= 560;
    final name = TextStyle(
      fontSize: large ? 14 : 12,
      fontWeight: FontWeight.w600,
      color: ParkingColors.paint,
    );
    final count = name.copyWith(
      fontWeight: FontWeight.w800,
      color: free > 0 ? ParkingColors.freeOnAsphalt : ParkingColors.paint,
    );
    if (layout.sideways) {
      final gap = large ? 10.0 : 8.5;
      _text(canvas, 'Row $row', rect.center.translate(0, -gap), name);
      _text(canvas, '$free free', rect.center.translate(0, gap), count);
      return;
    }
    final title = _layout('Row $row', name);
    final value = _layout('$free free', count);
    final y = rect.center.dy - title.height / 2;
    title.paint(canvas, Offset(rect.left, y));
    value.paint(canvas, Offset(rect.left + title.width + 10, y));
  }

  TextPainter _layout(String text, TextStyle style) => TextPainter(
    text: TextSpan(
      text: text,
      style: style.copyWith(fontFamily: 'Manrope', height: 1.2),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  void _text(Canvas canvas, String text, Offset center, TextStyle style) {
    final painter = _layout(text, style);
    painter.paint(
      canvas,
      center - Offset(painter.width / 2, painter.height / 2),
    );
  }

  @override
  bool shouldRepaint(_LotPainter old) => true;
}

/// Colour key for the map. It also carries the counts.
class MapLegend extends StatelessWidget {
  const MapLegend({super.key, required this.spaces});
  final List<ParkingSpace> spaces;

  @override
  Widget build(BuildContext context) {
    int count(SpaceState state) => spaces.where((s) => s.state == state).length;
    final unsure = count(SpaceState.unsure);
    return Wrap(
      spacing: 20,
      runSpacing: 6,
      children: [
        _key(ParkingColors.freeOnAsphalt, null, 'Free', count(SpaceState.free)),
        _key(ParkingColors.car, null, 'Taken', count(SpaceState.taken)),
        if (unsure > 0)
          _key(Colors.white, const Color(0xFFB98412), 'Not sure', unsure),
      ],
    );
  }

  Widget _key(Color color, Color? outline, String label, int value) =>
      MergeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(4),
                border: outline == null
                    ? null
                    : Border.all(color: outline, width: 2),
              ),
            ),
            const SizedBox(width: 8),
            Text(label, style: const TextStyle(color: ParkingColors.muted)),
            const SizedBox(width: 6),
            Text(
              '$value',
              key: Key('legend-$label'),
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ],
        ),
      );
}
