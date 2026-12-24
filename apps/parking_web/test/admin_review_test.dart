import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:parking_web/admin/review_player.dart';
import 'package:parking_web/adminbeta_page.dart';
import 'package:parking_web/data/admin_review.dart';
import 'package:parking_web/data/parking_api.dart';
import 'package:parking_web/main.dart';

Map<String, dynamic> recording([String id = 'chad-1']) => {
  'id': id,
  'name': id == 'chad-1'
      ? 'CHAD · Camera 1 · Recording 1'
      : 'CHAD · Camera 1 · Recording 2',
  'width': 1280,
  'height': 720,
  'media_ready': true,
  'fps': 29.97,
  'duration_seconds': 33.0,
  'invalid_frames': [],
};
Map<String, dynamic> timeline([String id = 'chad-1']) => {
  'schema_version': 1,
  'mode': 'recorded',
  'live_availability': false,
  'recording_id': id,
  'run_id': 'saved-run-$id',
  'sample_interval_seconds': 3.0,
  'width': 1280,
  'height': 720,
  'polygons': [
    {
      'bay_id': 'P1',
      'label': 'B01',
      'points': [
        [0, 0],
        [630, 0],
        [630, 720],
        [0, 720],
      ],
    },
    {
      'bay_id': 'P2',
      'label': 'B02',
      'points': [
        [650, 0],
        [1280, 0],
        [1280, 720],
        [650, 720],
      ],
    },
  ],
  'samples': [
    for (final t in [0.0, 3.003, 6.006])
      {
        'seconds': t,
        'nominal_seconds': t,
        'frame_id': '$id-$t',
        'valid': true,
        'processed_at': '2026-11-02T00:00:00Z',
        'rows': [
          for (final bay in ['P1', 'P2'])
            {
              'bay_id': bay,
              'reference_state': 'uncertain',
              'mog2_state': 'unknown',
              'vehicle_state': 'vacant',
              'yolo_state': 'unknown',
              'yolo_requested': false,
              'final_state': bay == 'P1' ? 'occupied' : 'vacant',
              'final_provisional': bay == 'P1',
              'final_confirmed_by': 'mobilenet_empty_match',
              'final_reason': 'saved_reason',
            },
        ],
      },
  ],
};
Map<String, dynamic> catalog() => {
  'schema_version': 1,
  'mode': 'recorded',
  'live_availability': false,
  'recordings': [recording(), recording('chad-2')],
  'analysis': {'status': 'idle', 'message': 'Saved results'},
};

class FakePlayer extends ReviewPlayer {
  @override
  bool ready = false;
  @override
  bool playing = false;
  @override
  String? error;
  @override
  Duration position = Duration.zero;
  @override
  Duration duration = const Duration(seconds: 33);
  bool retired = false;
  @override
  Future<void> initialize() async {
    ready = true;
    notifyListeners();
  }

  @override
  Future<void> play() async {
    playing = true;
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    playing = false;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration p) async {
    position = p;
    notifyListeners();
  }

  @override
  Future<void> speed(double s) async {}
  @override
  Widget video() => const ColoredBox(color: Colors.black);
  @override
  void dispose() {
    retired = true;
    super.dispose();
  }
}

AdminReviewApi api({Future<http.Response> Function(http.Request)? handler}) =>
    AdminReviewApi(
      base: Uri.parse('http://localhost:8765'),
      client: MockClient(
        handler ??
            (req) async => http.Response(
              jsonEncode(
                req.url.path.endsWith('/recordings')
                    ? catalog()
                    : timeline(req.url.path.split('/')[4]),
              ),
              200,
            ),
      ),
    );

void main() {
  test(
    'time selection never borrows a future frame, survives seeks, expires gaps',
    () {
      final data = ReviewTimeline.fromJson(timeline(), 'chad-1');
      final rec = ReviewRecording.fromJson(recording());
      expect(data.at(3.0, rec)!.seconds, 0);
      expect(data.at(3.003, rec)!.seconds, 3.003);
      expect(data.at(6.006, rec)!.seconds, 6.006);
      expect(data.at(0, rec)!.seconds, 0);
      expect(data.at(9.05, rec), isNull);
      expect(data.at(-1, rec), isNull);
      expect(data.at(0, ReviewRecording.fromJson(recording('chad-2'))), isNull);
    },
  );
  test(
    'bad alignment video frames, failed samples and missing history are unavailable',
    () {
      final r = recording();
      r['invalid_frames'] = [1];
      expect(
        ReviewTimeline.fromJson(
          timeline(),
          'chad-1',
        ).at(.05, ReviewRecording.fromJson(r)),
        isNull,
      );
      final t = timeline();
      (t['samples'] as List)[0]['valid'] = false;
      expect(
        ReviewTimeline.fromJson(
          t,
          'chad-1',
        ).at(0, ReviewRecording.fromJson(recording())),
        isNull,
      );
      t['samples'] = [];
      expect(
        ReviewTimeline.fromJson(
          t,
          'chad-1',
        ).at(0, ReviewRecording.fromJson(recording())),
        isNull,
      );
    },
  );
  test(
    'rejects live flags, mismatched bays, wrong source and unordered samples',
    () {
      final t = timeline();
      t['live_availability'] = true;
      expect(() => ReviewTimeline.fromJson(t, 'chad-1'), throwsFormatException);
      expect(
        () => ReviewTimeline.fromJson(timeline(), 'chad-2'),
        throwsFormatException,
      );
      final wrong = timeline();
      (wrong['samples'] as List)[0]['rows'][0]['bay_id'] = 'P2';
      expect(
        () => ReviewTimeline.fromJson(wrong, 'chad-1'),
        throwsFormatException,
      );
      final unordered = timeline();
      unordered['samples'] = (unordered['samples'] as List).reversed.toList();
      expect(
        () => ReviewTimeline.fromJson(unordered, 'chad-1'),
        throwsFormatException,
      );
    },
  );

  for (final width in [320.0, 390.0, 768.0, 1440.0]) {
    testWidgets('viewer and table fit width $width with shared states', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 1100);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final player = FakePlayer();
      await tester.pumpWidget(
        MaterialApp(
          home: AdminBetaPage(api: api(), playerFactory: (_) => player),
        ),
      );
      await tester.pumpAndSettle();
      final table = tester.widget<DataTable>(
        find.byKey(const Key('review-table')),
      );
      expect(
        table.columns.map((c) => (c.label as Text).data),
        containsAll([
          'Reference',
          'MOG2',
          'MobileNet + empty',
          'YOLOv8',
          'Final',
        ]),
      );
      expect(find.text('SKIPPED'), findsNWidgets(2));
      expect(find.textContaining('saved-run-chad-1'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await player.seek(const Duration(milliseconds: 3003));
      await tester.pump();
      expect(find.textContaining('Analysis sample: 00:03.003'), findsOneWidget);
      await player.seek(const Duration(seconds: 12));
      await tester.pump();
      expect(
        find.textContaining('Analysis sample: Unavailable'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      expect(player.retired, isTrue);
    });
  }

  testWidgets(
    'polygon and row share selection; opening and playback never POST inference',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 1100);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var posts = 0;
      final player = FakePlayer();
      final client = api(
        handler: (req) async {
          if (req.method == 'POST') posts++;
          return http.Response(
            jsonEncode(
              req.url.path.endsWith('/recordings') ? catalog() : timeline(),
            ),
            200,
          );
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: AdminBetaPage(api: client, playerFactory: (_) => player),
        ),
      );
      await tester.pumpAndSettle();
      final rect = tester.getRect(find.byKey(const Key('bay-video')));
      await tester.tapAt(
        rect.topLeft + Offset(rect.width * .75, rect.height * .5),
      );
      await tester.pump();
      expect(
        tester
            .widget<DataTable>(find.byKey(const Key('review-table')))
            .rows[1]
            .selected,
        isTrue,
      );
      await tester.ensureVisible(find.byKey(const Key('review-play')));
      await tester.tap(find.byKey(const Key('review-play')));
      await tester.pump();
      expect(player.playing, isTrue);
      expect(posts, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'late previous-recording results cannot replace selected recording',
    (tester) async {
      final late = Completer<http.Response>();
      final players = <FakePlayer>[];
      final client = api(
        handler: (req) async {
          if (req.url.path.endsWith('/recordings')) {
            return http.Response(jsonEncode(catalog()), 200);
          }
          if (req.url.path.contains('chad-1')) return late.future;
          return http.Response(jsonEncode(timeline('chad-2')), 200);
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: AdminBetaPage(
            api: client,
            playerFactory: (_) {
              final p = FakePlayer();
              players.add(p);
              return p;
            },
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Parking Area A · Recording 2').last);
      await tester.pumpAndSettle();
      late.complete(http.Response(jsonEncode(timeline()), 200));
      await tester.pumpAndSettle();
      expect(find.textContaining('saved-run-chad-2'), findsOneWidget);
      expect(find.textContaining('saved-run-chad-1'), findsNothing);
      expect(players.first.retired, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('homepage has no admin entry link', (tester) async {
    await tester.pumpWidget(
      ParkingApp(
        api: ParkingApi(
          base: Uri.parse('http://localhost:8765'),
          client: MockClient(
            (_) async => http.Response(
              File('test/fixtures/recorded.json').readAsStringSync(),
              200,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Find a free parking space'), findsOneWidget);
    expect(find.textContaining('adminbeta'), findsNothing);
    expect(find.text('ADMIN BETA'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
