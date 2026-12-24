import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:parking_web/data/parking_api.dart';
import 'package:parking_web/data/parking_snapshot.dart';

Map<String, dynamic> fixture() =>
    jsonDecode(File('test/fixtures/recorded.json').readAsStringSync())
        as Map<String, dynamic>;
ParkingApi apiWith(Future<http.Response> Function(http.Request) handler) =>
    ParkingApi(
      client: MockClient(handler),
      base: Uri.parse('http://localhost:8765'),
    );
http.Response response(Map<String, dynamic> data) =>
    http.Response(jsonEncode(data), 200);

void main() {
  test('Python fixture keeps its final counts and analysis time', () {
    final data = ParkingSnapshot.fromJson(fixture());
    expect(
      [
        for (final a in data.areas) [a.capacity, a.taken, a.free, a.unsure],
      ],
      [
        [9, 2, 7, 0],
        [69, 54, 15, 0],
      ],
    );
    expect(data.areas.last.analysedAt!.isUtc, isTrue);
  });

  test('rejects wrong counts, missing source, duplicates and live claims', () {
    final damage = <String, void Function(Map<String, dynamic>)>{
      'count': (d) => d['areas'][0]['vacant'] = 8,
      'negative': (d) => d['areas'][0]['vacant'] = -1,
      'provisional': (d) => d['areas'][0]['provisional_occupied'] = 99,
      'source': (d) => d['areas'][0]['source'] = null,
      'sample': (d) => d['areas'][0]['has_sample'] = false,
      'no sample': (d) {
        d['areas'][0]['source'] = null;
        d['areas'][0]['has_sample'] = false;
      },
      'duplicate area': (d) => d['areas'][1]['id'] = 'chad',
      'duplicate bay': (d) => d['areas'][0]['bays'][1]['bay_id'] = 'CHAD-P001',
      'state': (d) => d['areas'][0]['bays'][0]['state'] = 'maybe',
      'live': (d) => d['live_availability'] = true,
    };
    for (final MapEntry(:key, :value) in damage.entries) {
      final json = fixture();
      value(json);
      expect(
        () => ParkingSnapshot.fromJson(json),
        throwsFormatException,
        reason: key,
      );
    }
  });

  test('only a confirmed vacant bay is free', () {
    expect(spaceState('vacant', provisional: false), SpaceState.free);
    expect(spaceState('vacant', provisional: true), SpaceState.unsure);
    expect(spaceState('uncertain', provisional: false), SpaceState.unsure);
    expect(spaceState('unknown', provisional: false), SpaceState.unsure);
    expect(spaceState('occupied', provisional: true), SpaceState.taken);
  });

  test('connection failure clears counts and recovers', () async {
    var failing = false;
    final controller = ParkingController(
      apiWith(
        (_) async =>
            failing ? http.Response('unavailable', 503) : response(fixture()),
      ),
    );
    addTearDown(controller.dispose);
    await controller.refresh();
    expect(controller.snapshot!.areas.first.taken, 2);
    failing = true;
    await controller.refresh();
    expect(controller.snapshot, isNull);
    expect(controller.failed, isTrue);
    failing = false;
    await controller.refresh();
    expect(controller.snapshot!.areas.first.taken, 2);
    expect(controller.failed, isFalse);
  });

  test('wrong recording response is rejected', () async {
    final api = apiWith((_) async => response(fixture()));
    addTearDown(api.close);
    await expectLater(api.fetch('chad-2'), throwsFormatException);
  });
}
