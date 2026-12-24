import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:parking_web/data/lot_layout.dart';
import 'package:parking_web/data/parking_snapshot.dart';

List<Map<String, dynamic>> preset(String name) =>
    ((jsonDecode(File('../../presets/$name').readAsStringSync())
                as Map<String, dynamic>)['slots']
            as List)
        .cast<Map<String, dynamic>>();

void main() {
  for (final (name, layout) in [
    ('chad-camera-1-expanded.json', LotLayout.areaA),
    ('overhead-all-bays.json', LotLayout.areaB),
  ]) {
    test('map has every bay of $name in the right order', () {
      final slots = preset(name);
      final spots = layout.spots.toList();
      expect(
        spots.map((s) => s.id).toSet(),
        slots.map((s) => s['bay_id']).toSet(),
      );
      expect(spots.length, slots.length);

      // Neighbours on the map are neighbours in the camera picture.
      final polygons = {for (final s in slots) s['bay_id']: s['polygon']};
      double middle(String id, int axis) {
        final points = polygons[id] as List;
        return points
                .map((p) => ((p as List)[axis] as num).toDouble())
                .reduce((a, b) => a + b) /
            points.length;
      }

      final along = layout.sideways ? 1 : 0;
      for (final row in layout.rows) {
        for (var i = 1; i < row.spots.length; i++) {
          final before = row.spots[i - 1], after = row.spots[i];
          expect(middle(before.id, along), lessThan(middle(after.id, along)));
          expect(before.number, lessThan(after.number));
        }
      }
      for (var i = 0; i < spots.length; i++) {
        final rect = spots[i].rect;
        expect(rect.left >= 0 && rect.right <= 1, isTrue);
        expect(rect.top >= 0 && rect.bottom <= 1, isTrue);
        for (final other in spots.skip(i + 1)) {
          expect(rect.deflate(.001).overlaps(other.rect), isFalse);
        }
      }
    });
  }

  test('unexpected bays fall back to a grid that shows all of them', () {
    final spaces = [
      for (var i = 0; i < 8; i++) ParkingSpace('X$i', SpaceState.free),
    ];
    final spots = LotLayout.forSpaces(spaces).spots;
    expect(spots.map((s) => s.id), spaces.map((s) => s.id));
    expect(LotLayout.forSpaces(const []).spots, isEmpty);
  });
}
