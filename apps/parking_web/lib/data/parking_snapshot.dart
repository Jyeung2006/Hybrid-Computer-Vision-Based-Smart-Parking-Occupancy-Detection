import 'package:flutter/foundation.dart';
import 'area_labels.dart';

/// Explicit backend counts: unresolved bays never count as available.
@immutable
class ParkingArea {
  const ParkingArea({
    required this.id,
    required this.name,
    required this.capacity,
    required this.occupied,
    this.vacant,
    this.uncertain = 0,
    this.unknown = 0,
    this.provisionalOccupied = 0,
    this.provisionalVacant = 0,
    this.hasSample = true,
    this.recordingId,
    this.sampleSeconds,
    this.processedAt,
    this.runId,
  }) : assert(capacity >= 0),
       assert(occupied >= 0 && occupied <= capacity);

  final String id;
  final String name;
  String get displayName => parkingAreaLabel(id, name);
  String get viewDescription => parkingAreaView(id);
  final int capacity;
  final int occupied;
  final int? vacant;
  final int uncertain, unknown, provisionalOccupied, provisionalVacant;
  final bool hasSample;
  final String? recordingId, runId;
  final double? sampleSeconds;
  final DateTime? processedAt;

  int get available => vacant ?? capacity - occupied - uncertain - unknown;
  int get unresolved => uncertain + unknown;
  double get occupancy => capacity == 0 ? 0 : occupied / capacity;

  factory ParkingArea.fromJson(Map<String, dynamic> json) {
    int count(String key) {
      final value = json[key];
      if (value is! int || value < 0) throw FormatException('Invalid $key');
      return value;
    }

    final capacity = count('capacity'),
        occupied = count('occupied'),
        vacant = count('vacant');
    final uncertain = count('uncertain'), unknown = count('unknown');
    final provisionalOccupied = count('provisional_occupied'),
        provisionalVacant = count('provisional_vacant');
    if (occupied + vacant + uncertain + unknown != capacity ||
        provisionalOccupied > occupied ||
        provisionalVacant > vacant ||
        json['has_sample'] is! bool) {
      throw const FormatException('Inconsistent parking counts');
    }
    final source = json['source'] as Map<String, dynamic>?;
    if (json['has_sample'] == true && source == null) {
      throw const FormatException('Missing source');
    }
    if (json['has_sample'] == false && (occupied > 0 || vacant > 0)) {
      throw const FormatException('Definite counts without a sample');
    }
    return ParkingArea(
      id: json['id'] as String,
      name: json['name'] as String,
      capacity: capacity,
      occupied: occupied,
      vacant: vacant,
      uncertain: uncertain,
      unknown: unknown,
      provisionalOccupied: provisionalOccupied,
      provisionalVacant: provisionalVacant,
      hasSample: json['has_sample'] as bool,
      recordingId: source?['recording_id'] as String?,
      runId: source?['run_id'] as String?,
      sampleSeconds: (source?['sample_seconds'] as num?)?.toDouble(),
      processedAt: source == null
          ? null
          : DateTime.parse(source['processed_at'] as String),
    );
  }
}

@immutable
class ParkingSnapshot {
  const ParkingSnapshot({
    required this.areas,
    this.isDemo = true,
    this.analysisStatus = 'idle',
    this.analysisMessage = '',
    this.chadRecording = 'chad-1',
  });
  final List<ParkingArea> areas;
  final bool isDemo;
  final String analysisStatus, analysisMessage, chadRecording;
  int get capacity => areas.fold(0, (sum, area) => sum + area.capacity);
  int get occupied => areas.fold(0, (sum, area) => sum + area.occupied);
  int get available => areas.fold(0, (sum, area) => sum + area.available);
  int get unresolved => areas.fold(0, (sum, area) => sum + area.unresolved);
  int get provisionalOccupied =>
      areas.fold(0, (sum, area) => sum + area.provisionalOccupied);
  int get provisionalVacant =>
      areas.fold(0, (sum, area) => sum + area.provisionalVacant);
  bool get hasSamples => areas.any((area) => area.hasSample);
  double get occupancy => capacity == 0 ? 0 : occupied / capacity;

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
        areas.map((a) => a.id).toSet().length != 2 ||
        !areas.any((a) => a.id == 'chad') ||
        !areas.any((a) => a.id == 'overhead')) {
      throw const FormatException('Unexpected parking areas');
    }
    final snapshot = ParkingSnapshot(
      areas: List.unmodifiable(areas),
      isDemo: false,
      chadRecording: json['chad_recording'] as String,
      analysisStatus: json['analysis']['status'] as String,
      analysisMessage: json['analysis']['message'] as String,
    );
    final totals = json['totals'] as Map<String, dynamic>;
    if (totals['capacity'] != snapshot.capacity ||
        totals['occupied'] != snapshot.occupied ||
        totals['vacant'] != snapshot.available ||
        totals['unknown'] + totals['uncertain'] != snapshot.unresolved ||
        totals['provisional_occupied'] != snapshot.provisionalOccupied ||
        totals['provisional_vacant'] != snapshot.provisionalVacant) {
      throw const FormatException('Inconsistent aggregate counts');
    }
    return snapshot;
  }
}

const unavailableSnapshot = ParkingSnapshot(
  isDemo: false,
  areas: [
    ParkingArea(
      id: 'chad',
      name: 'CHAD',
      capacity: 9,
      occupied: 0,
      vacant: 0,
      unknown: 9,
      hasSample: false,
    ),
    ParkingArea(
      id: 'overhead',
      name: 'Overhead',
      capacity: 69,
      occupied: 0,
      vacant: 0,
      unknown: 69,
      hasSample: false,
    ),
  ],
);

const demoSnapshot = ParkingSnapshot(
  areas: [
    ParkingArea(id: 'chad', name: 'CHAD', capacity: 9, occupied: 7),
    ParkingArea(id: 'overhead', name: 'Overhead', capacity: 69, occupied: 45),
  ],
);
