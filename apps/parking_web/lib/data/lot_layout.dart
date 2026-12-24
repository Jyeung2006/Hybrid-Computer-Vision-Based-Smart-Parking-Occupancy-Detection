import 'dart:ui';
import 'parking_snapshot.dart';

enum GroundKind { planted, noParking }

class LotRow {
  const LotRow(this.number, this.label, this.spots);
  final int number;

  /// Where the row name goes, as a fraction of the map.
  final Rect label;
  final List<LotSpot> spots;
}

class LotSpot {
  const LotSpot(this.id, this.number, this.rect);
  final String id;
  final int number;
  final Rect rect;
}

/// A simplified plan of one parking area. Every rectangle is a fraction of the
/// map, so the same plan works on a phone and on a desktop screen.
class LotLayout {
  const LotLayout({
    required this.rows,
    required this.sideways,
    required this.height,
    this.ground = const [],
    this.pavement,
  });
  final List<LotRow> rows;

  /// True when cars park facing left or right on the map.
  final bool sideways;

  /// Height for a given width, in logical pixels.
  final double Function(double width) height;
  final List<(GroundKind, Rect)> ground;

  /// A labelled area of pavement, to help drivers recognise the place.
  final Rect? pavement;

  Iterable<LotSpot> get spots => rows.expand((row) => row.spots);

  /// Falls back to a plain grid if the backend's bays do not match the plan.
  static LotLayout forSpaces(List<ParkingSpace> spaces) {
    final ids = spaces.map((space) => space.id).toSet();
    for (final layout in [areaA, areaB]) {
      final planned = layout.spots.map((spot) => spot.id).toSet();
      if (planned.length == ids.length && planned.containsAll(ids)) {
        return layout;
      }
    }
    return _grid(spaces);
  }

  /// Seven spaces on the far side and two opposite the fourth and fifth.
  static final areaA = _areaA();

  /// Three double rows, seen from above.
  static final areaB = _areaB();
}

LotLayout _areaA() {
  const left = .03, width = .94 / 7;
  LotRow row(int number, double top, int column, List<String> bays) => LotRow(
    number,
    Rect.fromLTWH(left + column * width, top - .105, .6, .085),
    [
      for (final (i, bay) in bays.indexed)
        LotSpot(
          'CHAD-$bay',
          i + 1,
          Rect.fromLTWH(left + (column + i) * width, top, width, .3),
        ),
    ],
  );
  return LotLayout(
    sideways: false,
    height: (width) => (width * .84).clamp(300, 560),
    pavement: const Rect.fromLTWH(.03, .665, .94 / 7 * 2.6, .3),
    rows: [
      row(1, .125, 0, ['P004', 'P001', 'P002', 'P003', 'P005', 'P006', 'P007']),
      row(2, .665, 3, ['P008', 'P009']),
    ],
  );
}

LotLayout _areaB() {
  // Column order on the map, left to right. A null is not a parking space.
  List<String?> column(String prefix, Map<int, String?> special) => [
    for (var i = 1; i <= 12; i++)
      special.containsKey(i)
          ? special[i]
          : '$prefix${i.toString().padLeft(2, '0')}',
  ];
  final columns = [
    column('WL', const {}),
    column('WR', const {8: 'W02', 11: 'W01'}),
    column('ML', const {9: null}),
    column('MR', const {9: null}),
    column('EL', const {6: 'E01'}),
    column('ER', const {1: null}),
  ];
  const lefts = [.025, .155, .36, .49, .695, .845];
  const width = .13, top = .145, step = .815 / 12;
  return LotLayout(
    sideways: true,
    height: (width) => (width * .82).clamp(470, 640),
    ground: const [
      (GroundKind.noParking, Rect.fromLTWH(.36, top + 8 * step, .26, step)),
      (GroundKind.planted, Rect.fromLTWH(.845, top, .13, step)),
    ],
    rows: [
      for (final (c, bays) in columns.indexed)
        LotRow(c + 1, Rect.fromLTWH(lefts[c], .02, width, .11), [
          for (final (i, bay) in bays.indexed)
            if (bay != null)
              LotSpot(
                'OVER-$bay',
                i + 1,
                Rect.fromLTWH(lefts[c], top + i * step, width, step),
              ),
        ]),
    ],
  );
}

LotLayout _grid(List<ParkingSpace> spaces) {
  const perRow = 6;
  final rowCount = (spaces.length / perRow).ceil();
  return LotLayout(
    sideways: false,
    height: (_) => 130.0 * rowCount + 12,
    rows: [
      for (var r = 0; r < rowCount; r++)
        LotRow(r + 1, Rect.fromLTWH(.03, r / rowCount, .9, .3 / rowCount), [
          for (
            var i = r * perRow;
            i < spaces.length && i < (r + 1) * perRow;
            i++
          )
            LotSpot(
              spaces[i].id,
              i - r * perRow + 1,
              Rect.fromLTWH(
                .03 + (i - r * perRow) * .94 / perRow,
                (r + .3) / rowCount,
                .94 / perRow,
                .66 / rowCount,
              ),
            ),
        ]),
    ],
  );
}
