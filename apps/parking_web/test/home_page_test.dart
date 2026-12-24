import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:parking_web/data/parking_api.dart';
import 'package:parking_web/home_page.dart';
import 'package:parking_web/main.dart';
import 'package:parking_web/widgets/parking_map.dart';

Map<String, dynamic> fixture() =>
    jsonDecode(File('test/fixtures/recorded.json').readAsStringSync())
        as Map<String, dynamic>;

/// Changes bays and keeps the backend's own counts in step.
void setBays(Map<String, dynamic> area, String state, {int? first}) {
  final bays = area['bays'] as List;
  for (final bay in bays.take(first ?? bays.length)) {
    bay['state'] = state;
    bay['provisional'] = false;
  }
  for (final key in ['occupied', 'vacant', 'uncertain', 'unknown']) {
    area[key] = bays.where((bay) => bay['state'] == key).length;
  }
  for (final (key, value) in [
    ('provisional_occupied', 'occupied'),
    ('provisional_vacant', 'vacant'),
  ]) {
    area[key] = bays
        .where((bay) => bay['state'] == value && bay['provisional'] == true)
        .length;
  }
}

void main() {
  Future<void> open(
    WidgetTester tester, {
    Map<String, dynamic>? data,
    Size size = const Size(390, 844),
    int status = 200,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ParkingApp(
        api: ParkingApi(
          base: Uri.parse('http://localhost:8765'),
          client: MockClient(
            (_) async => http.Response(jsonEncode(data ?? fixture()), status),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  // Unmounting stops the refresh timer.
  Future<void> close(WidgetTester tester) =>
      tester.pumpWidget(const SizedBox());

  String text(WidgetTester tester, String key) =>
      tester.widget<Text>(find.byKey(Key(key))).data!;

  for (final size in const [
    Size(1440, 900),
    Size(1000, 800),
    Size(768, 1024),
    Size(390, 844),
    Size(320, 640),
  ]) {
    testWidgets('counts and layout are right at ${size.width}', (tester) async {
      await open(tester, size: size);
      expect(text(tester, 'chad-free'), '7');
      expect(text(tester, 'overhead-free'), '15');
      // The area with the most free spaces is open first.
      expect(text(tester, 'map-title'), 'Parking Area B');
      expect(text(tester, 'legend-Free'), '15');
      expect(text(tester, 'legend-Taken'), '54');
      expect(find.byKey(const Key('legend-Not sure')), findsNothing);
      expect(text(tester, 'not-live'), contains('not a live camera'));
      expect(text(tester, 'map-note'), contains('24 September 2026'));
      final map = tester.getRect(find.byType(ParkingMap));
      final tile = tester.getRect(find.byType(AreaTile).first);
      expect(map.left, greaterThanOrEqualTo(0));
      expect(map.right, lessThanOrEqualTo(size.width));
      if (size.width >= 1000) {
        expect(tile.right, lessThan(map.left));
      } else {
        expect(tile.bottom, lessThan(map.top));
      }
      await close(tester);
    });
  }

  testWidgets('nothing technical is shown to visitors', (tester) async {
    await open(tester, size: const Size(1440, 1200));
    for (final word in [
      'CHAD', 'Overhead', 'provisional', '(P)', 'sample', 'model', //
      'analysis', 'replay', 'unresolved', 'backend',
    ]) {
      expect(
        find.textContaining(RegExp(RegExp.escape(word), caseSensitive: false)),
        findsNothing,
        reason: word,
      );
    }
    await close(tester);
  });

  testWidgets('choosing an area changes the map and survives a refresh', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Parking Area A'));
    await tester.pumpAndSettle();
    expect(text(tester, 'map-title'), 'Parking Area A');
    expect(text(tester, 'legend-Free'), '7');
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(text(tester, 'map-title'), 'Parking Area A');
    await close(tester);
  });

  testWidgets('spaces that cannot be read are shown and not counted free', (
    tester,
  ) async {
    final data = fixture();
    setBays((data['areas'] as List).last, 'uncertain', first: 7);
    await open(tester, data: data);
    // WL07 was one of the 15 free bays.
    expect(text(tester, 'overhead-free'), '14');
    expect(text(tester, 'legend-Not sure'), '7');
    await close(tester);
  });

  testWidgets('a full area says 0 and an unreadable area says no result', (
    tester,
  ) async {
    final data = fixture();
    setBays((data['areas'] as List).first, 'occupied');
    setBays((data['areas'] as List).last, 'unknown');
    await open(tester, data: data);
    expect(text(tester, 'chad-free'), '0');
    expect(text(tester, 'overhead-free'), '–');
    await tester.tap(find.text('Parking Area B').first);
    await tester.pumpAndSettle();
    expect(find.text('No result for this area right now'), findsOneWidget);
    expect(find.byType(ParkingMap), findsNothing);
    await close(tester);
  });

  testWidgets('a failed connection hides all counts and offers a retry', (
    tester,
  ) async {
    await open(tester, status: 503);
    expect(find.byType(AreaTile), findsNothing);
    expect(find.byType(ParkingMap), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
    await close(tester);
  });

  testWidgets('help opens and closes with the keyboard', (tester) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.textContaining('may be taken now'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.textContaining('may be taken now'), findsNothing);
    await close(tester);
  });

  testWidgets('large text and reduced motion work on a phone', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await open(tester);
    await tester.ensureVisible(find.byType(ParkingMap));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('map has words for screen readers, and controls are accessible', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await open(tester, size: const Size(1440, 1000));
    expect(
      find.bySemanticsLabel(
        RegExp(r'Map of Parking Area B\. Row 1: free 7\. Row 2: free 8, 11\.'),
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Parking Area A, 7 of 9 spaces free'),
      findsOneWidget,
    );
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await close(tester);
    semantics.dispose();
  });
}
