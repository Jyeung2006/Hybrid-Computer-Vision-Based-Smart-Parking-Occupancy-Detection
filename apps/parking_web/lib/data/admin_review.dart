import 'dart:convert';
import 'dart:ui';
import 'package:http/http.dart' as http;
import 'area_labels.dart';

const reviewStates = ['occupied', 'vacant', 'uncertain', 'unknown'];

double _number(dynamic v) {
  if (v is! num || !v.isFinite) throw const FormatException('Invalid number');
  return v.toDouble();
}

void _recorded(Map<String, dynamic> json) {
  if (json['schema_version'] != 1 ||
      json['mode'] != 'recorded' ||
      json['live_availability'] != false) {
    throw const FormatException('Expected recorded results');
  }
}

class ReviewRecording {
  ReviewRecording.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      name = json['name'] as String,
      width = _number(json['width']),
      height = _number(json['height']),
      mediaReady = json['media_ready'] == true,
      fps = json['fps'] == null ? 30 : _number(json['fps']),
      duration = json['duration_seconds'] == null
          ? 0
          : _number(json['duration_seconds']),
      issue = json['issue'] as String?,
      invalidFrames = (json['invalid_frames'] as List).cast<int>().toSet() {
    if (width <= 0 ||
        height <= 0 ||
        fps <= 0 ||
        duration < 0 ||
        !['chad-1', 'chad-2', 'chad-3', 'chad-4', 'overhead-1'].contains(id)) {
      throw const FormatException('Invalid recording');
    }
  }
  final String id, name;
  String get displayName => recordingLabel(id, name);
  final double width, height, fps, duration;
  final bool mediaReady;
  final String? issue;
  final Set<int> invalidFrames;
}

class ReviewBay {
  ReviewBay(this.id, this.label, this.points);
  final String id, label;
  final List<Offset> points;
}

class ReviewRow {
  ReviewRow(this.values);
  final Map<String, dynamic> values;
  String get id => values['bay_id'] as String;
  String state(String method) =>
      values['${method}_state'] as String? ?? 'unknown';
  bool get provisional => values['final_provisional'] == true;
  bool get yoloRequested => values['yolo_requested'] == true;
  String get source =>
      values['final_confirmed_by'] as String? ?? 'No definite source';
  String get reason => values['final_reason'] as String? ?? 'No usable sample';
  factory ReviewRow.unknown(String id) => ReviewRow({
    'bay_id': id,
    'final_reason': 'No usable sample at this video position',
  });
}

class ReviewSample {
  ReviewSample(
    this.seconds,
    this.nominalSeconds,
    this.frameId,
    this.processedAt,
    this.valid,
    this.rows,
  );
  final double seconds, nominalSeconds;
  final String frameId;
  final String? processedAt;
  final bool valid;
  final List<ReviewRow> rows;
}

class ReviewTimeline {
  ReviewTimeline.fromJson(Map<String, dynamic> json, String expected) {
    _recorded(json);
    if (json['recording_id'] != expected) {
      throw const FormatException('Wrong recording');
    }
    recordingId = expected;
    runId = json['run_id'] as String?;
    issue = json['issue'] as String?;
    width = _number(json['width']);
    height = _number(json['height']);
    interval = _number(json['sample_interval_seconds']);
    if (width <= 0 || height <= 0 || interval <= 0) {
      throw const FormatException('Invalid geometry');
    }
    bays = (json['polygons'] as List).map((dynamic b) {
      final points = (b['points'] as List)
          .map((dynamic p) => Offset(_number(p[0]), _number(p[1])))
          .toList();
      if (points.length < 3) throw const FormatException('Invalid polygon');
      return ReviewBay(b['bay_id'] as String, b['label'] as String, points);
    }).toList();
    final ids = bays.map((b) => b.id).toSet();
    if (ids.length != bays.length) throw const FormatException('Duplicate bay');
    samples = (json['samples'] as List).map((dynamic s) {
      final rows = (s['rows'] as List)
          .map((dynamic r) => ReviewRow(Map<String, dynamic>.from(r as Map)))
          .toList();
      if (rows.length != ids.length ||
          rows.map((r) => r.id).toSet().length != ids.length ||
          rows.any(
            (r) =>
                !ids.contains(r.id) || !reviewStates.contains(r.state('final')),
          )) {
        throw const FormatException('Mismatched sample bays');
      }
      return ReviewSample(
        _number(s['seconds']),
        _number(s['nominal_seconds']),
        s['frame_id'] as String,
        s['processed_at'] as String?,
        s['valid'] == true,
        rows,
      );
    }).toList();
    double previous = -1;
    for (final sample in samples) {
      if (sample.seconds <= previous) {
        throw const FormatException('Unordered samples');
      }
      previous = sample.seconds;
    }
  }
  late final String recordingId;
  late final String? runId, issue;
  late final double width, height, interval;
  late final List<ReviewBay> bays;
  late final List<ReviewSample> samples;

  ReviewSample? at(double seconds, ReviewRecording recording) {
    if (!seconds.isFinite ||
        seconds < 0 ||
        recording.id != recordingId ||
        recording.invalidFrames.contains(
          (seconds * recording.fps + 1e-7).floor(),
        )) {
      return null;
    }
    int lo = 0, hi = samples.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (samples[mid].seconds <= seconds + 1e-8) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    if (lo == 0) return null;
    final sample = samples[lo - 1];
    if (!sample.valid ||
        seconds - sample.seconds > interval + 1 / recording.fps + 1e-8) {
      return null;
    }
    return sample;
  }
}

class ReviewCatalog {
  ReviewCatalog.fromJson(Map<String, dynamic> json) {
    _recorded(json);
    recordings = (json['recordings'] as List)
        .map(
          (dynamic r) =>
              ReviewRecording.fromJson(Map<String, dynamic>.from(r as Map)),
        )
        .toList();
    if (recordings.map((r) => r.id).toSet().length != recordings.length) {
      throw const FormatException('Duplicate recording');
    }
    analysis = Map<String, dynamic>.from(json['analysis'] as Map);
  }
  late final List<ReviewRecording> recordings;
  late final Map<String, dynamic> analysis;
}

class AdminReviewApi {
  AdminReviewApi({http.Client? client, Uri? base})
    : client = client ?? http.Client(),
      base = base ?? Uri.base;
  final http.Client client;
  final Uri base;
  Future<Map<String, dynamic>> get(String path) async {
    final response = await client
        .get(base.resolve(path))
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw StateError('Backend unavailable (${response.statusCode})');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<ReviewCatalog> catalog() async =>
      ReviewCatalog.fromJson(await get('/api/adminbeta/recordings'));
  Future<ReviewTimeline> timeline(String id) async => ReviewTimeline.fromJson(
    await get('/api/adminbeta/recordings/$id/timeline'),
    id,
  );
  Uri video(String id) => base.resolve('/api/adminbeta/recordings/$id/video');
  Future<void> analyze() async {
    final response = await client
        .post(
          base.resolve('/api/analysis'),
          headers: {'X-Parking-Client': 'web'},
        )
        .timeout(const Duration(seconds: 12));
    if (![202, 409].contains(response.statusCode)) {
      throw StateError('Analysis could not start');
    }
  }

  void close() => client.close();
}
