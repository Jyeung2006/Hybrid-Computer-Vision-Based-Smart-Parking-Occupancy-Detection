import 'package:flutter/foundation.dart';
import 'area_labels.dart';

/// What a driver needs to know about one space.
enum SpaceState { free, taken, unsure }

@immutable
class ParkingSpace {
  const ParkingSpace(this.id, this.state);
  final String id;
  final SpaceState state;
}

/// Only a confirmed vacant bay is shown as free. A provisional vacant,
/// uncertain or unknown bay is shown as "Not sure".
SpaceState spaceState(String state, {required bool provisional}) =>
    switch (state) {
      'occupied' => SpaceState.taken,
      'vacant' => provisional ? SpaceState.unsure : SpaceState.free,
      'uncertain' || 'unknown' => SpaceState.unsure,
      _ => throw FormatException('Invalid bay state $state'),
    };

@immutable
class ParkingArea {
  const ParkingArea({
    required this.id,
    required this.name,
    required this.spaces,
    this.analysedAt,
  });

  final String id;
  final String name;
  final List<ParkingSpace> spaces;

  /// When the recording was analysed. The filming time is not known.
  final DateTime? analysedAt;

  String get displayName => parkingAreaLabel(id, name);
  int get capacity => spaces.length;
  int get free => count(SpaceState.free);
  int get taken => count(SpaceState.taken);
  int get unsure => count(SpaceState.unsure);

  /// False when there is no result, or the latest frame could not be used.
  bool get hasResult => unsure < capacity;

  int count(SpaceState state) => spaces.where((s) => s.state == state).length;

  factory ParkingArea.fromJson(Map<String, dynamic> json) {
    int read(String key) {
      final value = json[key];
      if (value is! int || value < 0) throw FormatException('Invalid $key');
      return value;
    }

    final bays = (json['bays'] as List).cast<Map<String, dynamic>>();
    int bayCount(String state, [bool provisionalOnly = false]) => bays
        .where(
          (bay) =>
              bay['state'] == state &&
              (!provisionalOnly || bay['provisional'] == true),
        )
        .length;

    if (read('capacity') != bays.length ||
        bays.map((bay) => bay['bay_id']).toSet().length != bays.length ||
        read('occupied') != bayCount('occupied') ||
        read('vacant') != bayCount('vacant') ||
        read('uncertain') != bayCount('uncertain') ||
        read('unknown') != bayCount('unknown') ||
        read('provisional_occupied') != bayCount('occupied', true) ||
        read('provisional_vacant') != bayCount('vacant', true)) {
      throw const FormatException('Inconsistent parking counts');
    }
    final source = json['source'] as Map<String, dynamic>?;
    if (json['has_sample'] != (source != null)) {
      throw const FormatException('Missing source');
    }
    final area = ParkingArea(
      id: json['id'] as String,
      name: json['name'] as String,
      spaces: List.unmodifiable([
        for (final bay in bays)
          ParkingSpace(
            bay['bay_id'] as String,
            spaceState(
              bay['state'] as String,
              provisional: bay['provisional'] as bool,
            ),
          ),
      ]),
      analysedAt: source == null
          ? null
          : DateTime.parse(source['processed_at'] as String),
    );
    if (source == null && area.hasResult) {
      throw const FormatException('Definite counts without a sample');
    }
    return area;
  }
}

@immutable
class ParkingSnapshot {
  const ParkingSnapshot({required this.areas, required this.chadRecording});
  final List<ParkingArea> areas;
  final String chadRecording;

  factory ParkingSnapshot.fromJson(Map<String, dynamic> json) {
    if (json['schema_version'] != 1 ||
        json['mode'] != 'recorded' ||
        json['live_availability'] != false) {
      throw const FormatException('Unsupported results format');
    }
    final areas = (json['areas'] as List)
        .map((area) => ParkingArea.fromJson(area as Map<String, dynamic>))
        .toList();
    if (areas.length != 2 ||
        !areas.any((a) => a.id == 'chad') ||
        !areas.any((a) => a.id == 'overhead')) {
      throw const FormatException('Unexpected parking areas');
    }
    return ParkingSnapshot(
      areas: List.unmodifiable(areas),
      chadRecording: json['chad_recording'] as String,
    );
  }
}
