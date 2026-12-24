import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'parking_snapshot.dart';

/// The recording shown to visitors for Parking Area A.
const visitorRecording = 'chad-1';

class ParkingApi {
  ParkingApi({http.Client? client, Uri? base})
    : client = client ?? http.Client(),
      base = base ?? Uri.base;
  final http.Client client;
  final Uri base;

  Future<ParkingSnapshot> fetch([String recording = visitorRecording]) async {
    final uri = base
        .resolve('/api/occupancy')
        .replace(queryParameters: {'chad': recording});
    final response = await client.get(uri).timeout(const Duration(seconds: 8));
    if (response.statusCode != 200) throw StateError('Backend unavailable');
    final snapshot = ParkingSnapshot.fromJson(
      jsonDecode(response.body) as Map<String, dynamic>,
    );
    if (snapshot.chadRecording != recording) {
      throw const FormatException('Wrong recording returned');
    }
    return snapshot;
  }

  void close() => client.close();
}

class ParkingController extends ChangeNotifier {
  ParkingController(this.api);
  final ParkingApi api;
  ParkingSnapshot? snapshot;
  bool failed = false, loading = false, _disposed = false;
  Timer? _timer;

  void start() {
    refresh();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => refresh());
  }

  /// Counts are cleared on failure, so old numbers are never left on screen.
  Future<void> refresh() async {
    if (_disposed || loading) return;
    loading = true;
    notifyListeners();
    try {
      snapshot = await api.fetch();
      failed = false;
    } catch (_) {
      snapshot = null;
      failed = true;
    } finally {
      loading = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    api.close();
    super.dispose();
  }
}
