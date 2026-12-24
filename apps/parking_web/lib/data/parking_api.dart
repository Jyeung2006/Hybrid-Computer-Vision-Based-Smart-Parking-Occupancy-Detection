import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'parking_snapshot.dart';

class ParkingApi {
  ParkingApi({http.Client? client, Uri? base})
    : client = client ?? http.Client(),
      base = base ?? Uri.base;
  final http.Client client;
  final Uri base;

  Future<ParkingSnapshot> fetch(String recording) async {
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

  Future<void> analyze() async {
    final response = await client
        .post(
          base.resolve('/api/analysis'),
          headers: {'X-Parking-Client': 'web'},
        )
        .timeout(const Duration(seconds: 8));
    if (response.statusCode != 202 && response.statusCode != 409) {
      throw StateError('Analysis could not start');
    }
  }

  void close() => client.close();
}

class ParkingController extends ChangeNotifier {
  ParkingController(this.api);
  final ParkingApi api;
  ParkingSnapshot? snapshot;
  String selectedRecording = 'chad-1';
  String? error, actionError;
  bool loading = false, submitting = false, _disposed = false;
  int _generation = 0;
  Timer? _timer;

  void start() {
    refresh();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!loading) refresh();
    });
  }

  Future<void> selectRecording(String recording) async {
    selectedRecording = recording;
    snapshot =
        null; // Do not show another recording's counts under a new selection.
    await refresh();
  }

  Future<void> refresh() async {
    if (_disposed) return;
    final generation = ++_generation;
    loading = true;
    notifyListeners();
    try {
      final next = await api.fetch(selectedRecording);
      if (_disposed || generation != _generation) return;
      snapshot = next;
      error = null;
    } catch (_) {
      if (_disposed || generation != _generation) return;
      snapshot = null;
      error =
          'Backend unavailable. Counts are hidden until the connection returns.';
    } finally {
      if (!_disposed && generation == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> analyze() async {
    if (submitting || snapshot?.analysisStatus == 'running') return;
    submitting = true;
    actionError = null;
    notifyListeners();
    try {
      await api.analyze();
      if (!_disposed) await refresh();
    } catch (_) {
      actionError =
          'Could not start the analysis. Check the backend and retry.';
    } finally {
      if (!_disposed) {
        submitting = false;
        notifyListeners();
      }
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
