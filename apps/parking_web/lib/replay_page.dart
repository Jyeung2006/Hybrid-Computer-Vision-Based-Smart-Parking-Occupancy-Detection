import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'data/area_labels.dart';
import 'data/parking_snapshot.dart';
import 'theme.dart';
import 'widgets/page_frame.dart';
import 'widgets/parking_map.dart';

Map<String, dynamic> validateReplaySnapshot(Map<String, dynamic> data) {
  if (data['mode'] != 'replay' ||
      data['live_availability'] != false ||
      data['simulation'] != true ||
      data['bays'] is! List) {
    throw const FormatException('Unexpected replay response');
  }
  final bays = (data['bays'] as List).cast<Map<String, dynamic>>();
  final counts = <String, int>{
    'occupied': 0,
    'vacant': 0,
    'unknown': 0,
    'stale': 0,
  };
  var available = 0;
  var provisionalOccupied = 0;
  final ids = <String>{};
  for (final bay in bays) {
    final state = bay['state'];
    final id = bay['bay_id'];
    if (!counts.containsKey(state) || id is! String || !ids.add(id)) {
      throw const FormatException('Invalid replay bay');
    }
    counts[state] = counts[state]! + 1;
    if (bay['available'] == true) {
      if (state != 'vacant' || bay['fresh'] != true) {
        throw const FormatException('Unavailable bay advertised as free');
      }
      available++;
    }
    if (state == 'occupied' && bay['provisional'] == true) {
      provisionalOccupied++;
    }
  }
  final serverCounts = data['counts'];
  if (data['capacity'] != bays.length ||
      data['available'] != available ||
      data['provisional_occupied'] != provisionalOccupied ||
      serverCounts is! Map ||
      counts.keys.any((key) => serverCounts[key] != counts[key])) {
    throw const FormatException('Inconsistent replay totals');
  }
  return data;
}

/// Historical frames arrive at a three-second cadence. This screen never
/// advertises current availability, even if a bay was vacant in the recording.
class ReplayPage extends StatefulWidget {
  const ReplayPage({super.key, this.client, this.base});
  final http.Client? client;
  final Uri? base;

  @override
  State<ReplayPage> createState() => _ReplayPageState();
}

class _ReplayPageState extends State<ReplayPage> {
  late final http.Client _client;
  late final bool _ownsClient;
  late final Uri _base;
  Timer? _timer;
  Map<String, dynamic>? _data;
  String _selected = 'chad-1';
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _ownsClient = widget.client == null;
    _client = widget.client ?? http.Client();
    _base = widget.base ?? Uri.base;
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _refresh());
  }

  Future<void> _refresh() async {
    if (_busy) return;
    try {
      final response = await _client
          .get(_base.resolve('/api/replay'))
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        throw StateError('Replay API unavailable');
      }
      final data = validateReplaySnapshot(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
      if (mounted) {
        setState(() {
          _data = data;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _data = null;
          _error = 'We could not reach Spotlens. Trying again.';
        });
      }
    }
  }

  Future<void> _post(String path, [Map<String, dynamic>? body]) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final response = await _client
          .post(
            _base.resolve(path),
            headers: {
              'X-Parking-Client': 'web',
              'Content-Type': 'application/json',
            },
            body: body == null ? null : jsonEncode(body),
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 202) {
        throw StateError(
          response.statusCode == 409
              ? 'Another recording is still playing. Stop it first.'
              : 'Something went wrong. Please try again.',
        );
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error.toString().replaceFirst('Bad state: ', ''),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _refresh();
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (_ownsClient) _client.close();
    super.dispose();
  }

  String get _statusText {
    if (_error != null) return _error!;
    final seconds = (_data?['replay_seconds'] as num?)?.round() ?? 0;
    return switch (_data?['status']) {
      null => 'Connecting…',
      'preparing' => 'Getting the recording ready. This can take a minute.',
      'playing' => 'Playing. $seconds seconds into the recording.',
      'stopping' => 'Stopping…',
      'stopped' => 'Stopped.',
      'complete' => 'Finished.',
      'complete_with_errors' => 'Finished. Some moments could not be read.',
      'failed' => 'This recording could not be played.',
      _ => 'Choose a recording and press Play.',
    };
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final running = const {
      'preparing',
      'playing',
      'stopping',
    }.contains(data?['status']);
    final sourceId = data?['source_id'] as String?;
    final spaces = data == null ? <ParkingSpace>[] : replaySpaces(data);
    return PageFrame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: const Text(
              'Watch a recording',
              style: TextStyle(
                fontSize: 31,
                height: 1.1,
                fontWeight: FontWeight.w800,
                letterSpacing: -1,
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'See spaces change as a saved recording plays. This is not a live camera.',
            key: Key('not-live'),
            style: TextStyle(color: ParkingColors.muted),
          ),
          const SizedBox(height: 24),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: DropdownButtonFormField<String>(
                  key: ValueKey(_selected),
                  initialValue: _selected,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: 'Recording',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  items: [
                    for (final id in const [
                      'chad-1',
                      'chad-2',
                      'chad-3',
                      'chad-4',
                      'overhead-1',
                    ])
                      DropdownMenuItem(
                        value: id,
                        child: Text(
                          recordingLabel(id),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: running
                      ? null
                      : (value) {
                          if (value != null) setState(() => _selected = value);
                        },
                ),
              ),
              if (running)
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _post('/api/replay/stop'),
                  icon: const Icon(Icons.stop_rounded),
                  label: const Text('Stop'),
                )
              else
                FilledButton.icon(
                  onPressed: _busy || data == null
                      ? null
                      : () => _post('/api/replay/start', {
                          'source_id': _selected,
                        }),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('Play'),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Semantics(
            liveRegion: true,
            child: Text(
              _statusText,
              style: TextStyle(
                color: _error == null
                    ? ParkingColors.muted
                    : Theme.of(context).colorScheme.error,
              ),
            ),
          ),
          if (sourceId != null && spaces.isNotEmpty) ...[
            const SizedBox(height: 28),
            Text(
              recordingLabel(sourceId),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            MapLegend(spaces: spaces),
            const SizedBox(height: 16),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ParkingMap(name: recordingLabel(sourceId), spaces: spaces),
            ),
          ],
        ],
      ),
    );
  }
}

/// A space is free only while the backend says so. A vacant result that is
/// old or not yet confirmed is shown as "Not sure".
List<ParkingSpace> replaySpaces(Map<String, dynamic> data) => [
  for (final bay in (data['bays'] as List).cast<Map<String, dynamic>>())
    ParkingSpace(
      bay['bay_id'] as String,
      bay['available'] == true
          ? SpaceState.free
          : bay['state'] == 'occupied'
          ? SpaceState.taken
          : SpaceState.unsure,
    ),
];
