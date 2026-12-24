import 'dart:async';
import 'dart:math' as math;
import 'package:pointer_interceptor/pointer_interceptor.dart';
import 'package:flutter/material.dart';
import 'admin/fullscreen.dart';
import 'admin/review_player.dart';
import 'data/admin_review.dart';
import 'theme.dart';

String reviewClock(double seconds) {
  final ms = (seconds * 1000).round();
  return '${(ms ~/ 60000).toString().padLeft(2, '0')}:${((ms ~/ 1000) % 60).toString().padLeft(2, '0')}.${(ms % 1000).toString().padLeft(3, '0')}';
}

String reviewSource(String source) =>
    const {
      'reference': 'Reference',
      'mog2': 'MOG2',
      'reference_and_mog2': 'Reference + MOG2',
      'mobilenet': 'MobileNet vehicle',
      'mobilenet_empty_match': 'MobileNet + empty match',
      'mobilenet_reviewed_empty': 'MobileNet + empty match',
      'mobilenet_ssd': 'MobileNet vehicle',
      'vehicle_empty_match': 'MobileNet + empty match',
      'yolov8': 'YOLOv8',
      'reviewed_empty_and_three_clean_no_detections': 'Three-check empty match',
    }[source] ??
    source.replaceAll('_', ' ');

Color reviewColor(String state, [bool provisional = false]) => provisional
    ? const Color(0xFF9C6814)
    : switch (state) {
        'occupied' => const Color(0xFFBA3D58),
        'vacant' => ParkingColors.green,
        'uncertain' => const Color(0xFF996417),
        _ => ParkingColors.muted,
      };

class AdminBetaPage extends StatefulWidget {
  const AdminBetaPage({super.key, this.api, this.playerFactory});
  final AdminReviewApi? api;
  final ReviewPlayer Function(Uri uri)? playerFactory;
  @override
  State<AdminBetaPage> createState() => _AdminBetaPageState();
}

class _AdminBetaPageState extends State<AdminBetaPage> {
  late final AdminReviewApi api;
  ReviewCatalog? catalog;
  ReviewTimeline? timeline;
  ReviewRecording? recording;
  ReviewPlayer? player;
  ReviewSample? sample;
  String selected = 'chad-1';
  String? selectedBay, error, actionError;
  bool loading = true, polling = false, submitting = false, markings = true;
  bool lastReady = false, lastPlaying = false, resumeAfterSeek = false;
  String? lastVideoError;
  double speed = 1, scrub = -1;
  int generation = 0;
  Timer? timer;
  bool videoFullscreen = false;
  void Function()? cancelFullscreen;
  final dataKey = GlobalKey(), videoKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    api = widget.api ?? AdminReviewApi();
    cancelFullscreen = listenFullscreen((active) {
      if (mounted) setState(() => videoFullscreen = active);
    });
    boot();
    timer = Timer.periodic(const Duration(seconds: 3), (_) => poll());
  }

  Future<void> boot() async {
    try {
      final result = await api.catalog();
      if (!mounted) return;
      setState(() {
        catalog = result;
        error = null;
      });
      await select(selected);
    } catch (_) {
      if (mounted) {
        setState(() {
          error =
              'Cannot connect to the recorded-review backend. Check the Python service and retry.';
          loading = false;
        });
      }
    }
  }

  void retirePlayer() {
    final previous = player;
    player = null;
    previous?.removeListener(onVideo);
    previous?.dispose();
  }

  Future<void> select(String id) async {
    final token = ++generation;
    retirePlayer();
    final rec = catalog!.recordings.firstWhere((r) => r.id == id);
    setState(() {
      selected = id;
      recording = rec;
      timeline = null;
      sample = null;
      selectedBay = null;
      error = null;
      loading = true;
      scrub = -1;
      speed = 1;
      lastReady = lastPlaying = false;
      lastVideoError = null;
    });
    // Model analysis is never started by selecting or playing a recording.
    final future = api.timeline(id);
    if (rec.mediaReady) {
      final next = (widget.playerFactory ?? BrowserReviewPlayer.new)(
        api.video(id),
      );
      player = next;
      next.addListener(onVideo);
      unawaited(initializePlayer(next, token));
    }
    try {
      final result = await future;
      if (!mounted || token != generation) return;
      if (result.width != rec.width || result.height != rec.height) {
        throw const FormatException('Media/geometry mismatch');
      }
      setState(() {
        timeline = result;
        selectedBay = result.bays.firstOrNull?.id;
        loading = false;
        updateSample();
      });
    } catch (_) {
      if (mounted && token == generation) {
        setState(() {
          error =
              'Could not load a validated timeline for this recording. Retry the connection.';
          loading = false;
        });
      }
    }
  }

  Future<void> initializePlayer(ReviewPlayer next, int token) async {
    try {
      await next.initialize();
      if (mounted && token == generation && identical(player, next)) onVideo();
    } catch (_) {
      if (mounted && token == generation) {
        setState(() {
          lastVideoError =
              'Video could not load. Check the review media and video API.';
          sample = null;
        });
      }
    }
  }

  void updateSample() {
    sample =
        player?.ready == true &&
            player?.error == null &&
            lastVideoError == null &&
            recording != null
        ? timeline?.at(player!.position.inMicroseconds / 1000000, recording!)
        : null;
  }

  void onVideo() {
    if (!mounted || player == null) return;
    final previous = sample;
    updateSample();
    if (previous != sample ||
        player!.ready != lastReady ||
        player!.playing != lastPlaying ||
        player!.error != lastVideoError) {
      setState(() {
        lastReady = player!.ready;
        lastPlaying = player!.playing;
        lastVideoError = player!.error;
      });
    }
  }

  Future<void> refresh() async {
    if (catalog == null || recording?.mediaReady != true || player == null) {
      return boot();
    }
    final token = generation;
    try {
      final result = await api.timeline(selected);
      if (!mounted || token != generation) return;
      if (result.width != recording!.width ||
          result.height != recording!.height) {
        throw const FormatException('Wrong geometry');
      }
      setState(() {
        timeline = result;
        error = null;
        updateSample();
      });
    } catch (_) {
      if (mounted && token == generation) {
        setState(() {
          error =
              'Results could not refresh. The identified saved run remains displayed.';
        });
      }
    }
  }

  Future<void> poll() async {
    if (polling || catalog == null) return;
    polling = true;
    try {
      final result = await api.catalog();
      if (!mounted) return;
      final finished =
          catalog?.analysis['status'] == 'running' &&
          result.analysis['status'] == 'complete';
      setState(() {
        catalog = result;
      });
      if (finished) await refresh();
    } catch (_) {
      // A pinned historical timeline remains a historical result if status polling fails.
    } finally {
      polling = false;
    }
  }

  Future<void> analyze() async {
    setState(() {
      submitting = true;
      actionError = null;
    });
    try {
      await api.analyze();
      if (!mounted) return;
      await poll();
    } catch (_) {
      if (mounted) {
        setState(() {
          actionError =
              'Analysis could not start. Check the backend and retry.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          submitting = false;
        });
      }
    }
  }

  Future<void> seek(double seconds) async {
    final target = player;
    final token = generation;
    if (target == null) return;
    await target.seek(Duration(microseconds: (seconds * 1000000).round()));
    if (!mounted || token != generation) return;
    setState(() {
      scrub = -1;
      updateSample();
    });
    if (resumeAfterSeek) await target.play();
  }

  @override
  void dispose() {
    generation++;
    cancelFullscreen?.call();
    timer?.cancel();
    retirePlayer();
    api.close();
    super.dispose();
  }

  List<ReviewRow> get rows =>
      sample?.rows ??
      timeline?.bays.map((b) => ReviewRow.unknown(b.id)).toList() ??
      [];

  @override
  Widget build(BuildContext context) {
    final list = rows;
    final counts = {
      for (final s in reviewStates)
        s: list.where((r) => r.state('final') == s).length,
    };
    final running = submitting || catalog?.analysis['status'] == 'running';
    if (videoFullscreen) return _fullscreen(list);
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1176),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: MediaQuery.sizeOf(context).width < 600 ? 20 : 32,
                  vertical: 24,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 16,
                      runSpacing: 12,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: ParkingColors.blue,
                                borderRadius: BorderRadius.circular(13),
                              ),
                              child: const Icon(
                                Icons.local_parking_rounded,
                                color: Colors.white,
                                size: 24,
                              ),
                            ),
                            const SizedBox(width: 12),
                            const Text(
                              'Spotlens',
                              style: TextStyle(
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                        _badge('ADMIN BETA', ParkingColors.blue),
                        const Text(
                          'Recorded results · No live availability',
                          style: TextStyle(
                            color: ParkingColors.muted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 32),
                    const Text(
                      'Recording review.',
                      style: TextStyle(
                        fontSize: 34,
                        height: 1.15,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -1.2,
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'See each bay, and the evidence behind its result.',
                      style: TextStyle(
                        color: ParkingColors.muted,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 24),
                    _card(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          LayoutBuilder(
                            builder: (context, c) => Wrap(
                              spacing: 14,
                              runSpacing: 12,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                SizedBox(
                                  width: math.min(330, c.maxWidth),
                                  child: DropdownButtonFormField<String>(
                                    key: ValueKey(selected),
                                    initialValue: catalog == null
                                        ? null
                                        : selected,
                                    isExpanded: true,
                                    decoration: const InputDecoration(
                                      labelText: 'Recording',
                                      border: OutlineInputBorder(),
                                      contentPadding: EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 14,
                                      ),
                                    ),
                                    items: catalog?.recordings
                                        .map(
                                          (r) => DropdownMenuItem(
                                            value: r.id,
                                            child: Text(
                                              r.displayName,
                                              style: const TextStyle(
                                                fontSize: 13,
                                              ),
                                            ),
                                          ),
                                        )
                                        .toList(),
                                    onChanged: (value) {
                                      if (value != null) select(value);
                                    },
                                  ),
                                ),
                                OutlinedButton.icon(
                                  onPressed: loading ? null : refresh,
                                  icon: const Icon(
                                    Icons.refresh_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('Refresh results'),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(48, 50),
                                  ),
                                ),
                                OutlinedButton.icon(
                                  onPressed: running ? null : analyze,
                                  icon: Icon(
                                    running
                                        ? Icons.hourglass_top_rounded
                                        : Icons.auto_awesome_outlined,
                                    size: 18,
                                  ),
                                  label: Text(
                                    running
                                        ? 'Analyzing recordings…'
                                        : 'Run new analysis',
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(48, 50),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            catalog?.analysis['message'] as String? ??
                                'Connecting to the backend…',
                            style: const TextStyle(
                              color: ParkingColors.muted,
                              fontSize: 12,
                            ),
                          ),
                          if (error != null || actionError != null) ...[
                            const SizedBox(height: 10),
                            Text(
                              error ?? actionError!,
                              style: const TextStyle(color: Color(0xFFBA3D58)),
                            ),
                            TextButton.icon(
                              onPressed: boot,
                              icon: const Icon(Icons.refresh),
                              label: const Text('Retry connection'),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                    _card(
                      key: videoKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _title(
                            'Recording',
                            'Smooth playback. Detection results are sampled every 3 seconds.',
                          ),
                          const SizedBox(height: 18),
                          _videoSurface(list),
                          if (player != null)
                            ListenableBuilder(
                              listenable: player!,
                              builder: (context, _) {
                                final p = player!;
                                final duration =
                                    p.duration.inMicroseconds / 1000000;
                                final position =
                                    p.position.inMicroseconds / 1000000;
                                return Column(
                                  children: [
                                    const SizedBox(height: 8),
                                    Slider(
                                      semanticFormatterCallback: (v) =>
                                          'Video ${reviewClock(v)}',
                                      min: 0,
                                      max: math.max(duration, .01),
                                      value: (scrub >= 0 ? scrub : position)
                                          .clamp(0, math.max(duration, .01)),
                                      onChangeStart: p.ready
                                          ? (v) {
                                              resumeAfterSeek = p.playing;
                                              p.pause();
                                            }
                                          : null,
                                      onChanged: p.ready
                                          ? (v) => setState(() => scrub = v)
                                          : null,
                                      onChangeEnd: p.ready ? seek : null,
                                    ),
                                    Wrap(
                                      spacing: 12,
                                      runSpacing: 8,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        FilledButton.icon(
                                          key: const Key('review-play'),
                                          onPressed: p.ready && p.error == null
                                              ? () async {
                                                  if (p.playing) {
                                                    await p.pause();
                                                  } else {
                                                    if (p.position >=
                                                        p.duration) {
                                                      await p.seek(
                                                        Duration.zero,
                                                      );
                                                    }
                                                    await p.play();
                                                  }
                                                }
                                              : null,
                                          icon: Icon(
                                            p.playing
                                                ? Icons.pause_rounded
                                                : Icons.play_arrow_rounded,
                                          ),
                                          label: Text(
                                            p.playing ? 'Pause' : 'Play',
                                          ),
                                        ),
                                        Text(
                                          '${reviewClock(position)} / ${reviewClock(duration)}',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            fontFeatures: [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                        SizedBox(
                                          width: 125,
                                          child:
                                              DropdownButtonFormField<double>(
                                                initialValue: speed,
                                                decoration:
                                                    const InputDecoration(
                                                      labelText: 'Speed',
                                                      contentPadding:
                                                          EdgeInsets.symmetric(
                                                            horizontal: 10,
                                                          ),
                                                    ),
                                                items: [.5, 1.0, 1.5, 2.0]
                                                    .map(
                                                      (v) => DropdownMenuItem(
                                                        value: v,
                                                        child: Text('${v}x'),
                                                      ),
                                                    )
                                                    .toList(),
                                                onChanged: p.ready
                                                    ? (v) async {
                                                        if (v != null) {
                                                          await p.speed(v);
                                                          if (context.mounted) {
                                                            setState(
                                                              () => speed = v,
                                                            );
                                                          }
                                                        }
                                                      }
                                                    : null,
                                              ),
                                        ),
                                        OutlinedButton.icon(
                                          onPressed: () async {
                                            try {
                                              await toggleFullscreen();
                                            } catch (_) {
                                              if (context.mounted) {
                                                ScaffoldMessenger.of(
                                                  context,
                                                ).showSnackBar(
                                                  const SnackBar(
                                                    content: Text(
                                                      'Fullscreen is unavailable in this browser.',
                                                    ),
                                                  ),
                                                );
                                              }
                                            }
                                          },
                                          icon: const Icon(
                                            Icons.fullscreen_rounded,
                                          ),
                                          label: const Text('Fullscreen'),
                                        ),
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Switch(
                                              value: markings,
                                              onChanged: (v) =>
                                                  setState(() => markings = v),
                                            ),
                                            const Text(
                                              'Bay markings',
                                              style: TextStyle(fontSize: 12),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ],
                                );
                              },
                            ),
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 12,
                            runSpacing: 8,
                            children: [
                              for (final s in reviewStates)
                                _badge(s.toUpperCase(), reviewColor(s)),
                              _badge(
                                'OCCUPIED (P)',
                                reviewColor('occupied', true),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'Select a marked bay for its details below. Pinch or scroll over the recording to zoom.',
                            style: TextStyle(
                              fontSize: 12,
                              color: ParkingColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                    _card(
                      key: dataKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _title(
                            'Detection data',
                            'One recording, one analysis sample. Provisional occupied is included in the occupied count.',
                          ),
                          const SizedBox(height: 14),
                          if (loading) const LinearProgressIndicator(),
                          if (timeline != null) ...[
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                for (final s in reviewStates)
                                  _stat(
                                    s.toUpperCase(),
                                    counts[s]!,
                                    reviewColor(s),
                                  ),
                                _stat(
                                  'OCCUPIED (P)',
                                  list
                                      .where(
                                        (r) =>
                                            r.provisional &&
                                            r.state('final') == 'occupied',
                                      )
                                      .length,
                                  reviewColor('occupied', true),
                                ),
                                _stat(
                                  'MAPPED BAYS',
                                  timeline!.bays.length,
                                  ParkingColors.navy,
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'Analysis sample: ${sample == null ? 'Unavailable' : reviewClock(sample!.seconds)}  ·  Run: ${timeline!.runId ?? 'None'}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              'Processed: ${_processed(sample?.processedAt)}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: ParkingColors.muted,
                              ),
                            ),
                            if (sample != null)
                              Text(
                                'Frame: ${sample!.frameId}',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: ParkingColors.muted,
                                ),
                              ),
                            if (sample == null)
                              Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: Text(
                                  timeline!.issue ??
                                      'No usable analysis sample at this position. Bays are unknown; unknown does not mean vacant.',
                                  style: const TextStyle(
                                    color: ParkingColors.muted,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            const SizedBox(height: 18),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: DataTable(
                                key: const Key('review-table'),
                                showCheckboxColumn: false,
                                columnSpacing: 22,
                                horizontalMargin: 8,
                                dataRowMinHeight: 58,
                                dataRowMaxHeight: 90,
                                headingRowColor: const WidgetStatePropertyAll(
                                  ParkingColors.paleBlue,
                                ),
                                columns: [
                                  for (final label in [
                                    'Bay',
                                    'Reference',
                                    'MOG2',
                                    'MobileNet + empty',
                                    'YOLOv8',
                                    'Final',
                                    'Decision source',
                                    'Reason',
                                  ])
                                    DataColumn(
                                      label: Text(
                                        label,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                ],
                                rows: [
                                  for (final row in list)
                                    DataRow(
                                      selected: row.id == selectedBay,
                                      onSelectChanged: (_) =>
                                          setState(() => selectedBay = row.id),
                                      cells: [
                                        DataCell(
                                          Text(
                                            row.id,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                              fontSize: 12,
                                            ),
                                          ),
                                        ),
                                        for (final method in [
                                          'reference',
                                          'mog2',
                                          'vehicle',
                                          'yolo',
                                          'final',
                                        ])
                                          DataCell(
                                            _state(
                                              row.state(method),
                                              method == 'final' &&
                                                  row.provisional,
                                              skipped:
                                                  method == 'yolo' &&
                                                  sample != null &&
                                                  !row.yoloRequested,
                                            ),
                                          ),
                                        DataCell(
                                          SizedBox(
                                            width: 155,
                                            child: Text(
                                              reviewSource(row.source),
                                              style: const TextStyle(
                                                fontSize: 12,
                                              ),
                                            ),
                                          ),
                                        ),
                                        DataCell(
                                          SizedBox(
                                            width: 245,
                                            child: Text(
                                              row.reason.replaceAll('_', ' '),
                                              maxLines: 3,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 12,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                          ] else if (!loading)
                            const Text(
                              'Connect to the backend to load the mapped bays and detection data.',
                            ),
                        ],
                      ),
                    ),
                    if (selectedBay != null && list.isNotEmpty) ...[
                      const SizedBox(height: 22),
                      _details(
                        list.firstWhere(
                          (r) => r.id == selectedBay,
                          orElse: () => list.first,
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    const Text(
                      'Beta visualization · Historical recordings · Detector scores are not calibrated occupancy probabilities.',
                      style: TextStyle(
                        fontSize: 12,
                        color: ParkingColors.muted,
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _fullscreen(List<ReviewRow> list) => Scaffold(
    backgroundColor: const Color(0xFF13223A),
    body: SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    recording?.displayName ?? 'Recording',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Exit fullscreen',
                  onPressed: toggleFullscreen,
                  icon: const Icon(
                    Icons.fullscreen_exit_rounded,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
          Expanded(child: Center(child: _videoSurface(list))),
          if (player != null)
            ListenableBuilder(
              listenable: player!,
              builder: (context, _) {
                final p = player!;
                final end = math.max(.01, p.duration.inMicroseconds / 1000000);
                final pos = p.position.inMicroseconds / 1000000;
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Column(
                    children: [
                      Slider(
                        min: 0,
                        max: end,
                        value: (scrub >= 0 ? scrub : pos).clamp(0, end),
                        onChangeStart: (v) {
                          resumeAfterSeek = p.playing;
                          p.pause();
                        },
                        onChanged: (v) => setState(() => scrub = v),
                        onChangeEnd: seek,
                      ),
                      Row(
                        children: [
                          IconButton(
                            tooltip: p.playing ? 'Pause' : 'Play',
                            onPressed: () async {
                              if (p.playing) {
                                await p.pause();
                              } else {
                                if (p.position >= p.duration) {
                                  await p.seek(Duration.zero);
                                }
                                await p.play();
                              }
                            },
                            icon: Icon(
                              p.playing ? Icons.pause : Icons.play_arrow,
                              color: Colors.white,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              '${reviewClock(pos)} / ${reviewClock(end)}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: toggleFullscreen,
                            child: const Text(
                              'Exit fullscreen',
                              style: TextStyle(color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    ),
  );

  Widget _videoSurface(List<ReviewRow> list) => ClipRRect(
    borderRadius: BorderRadius.circular(16),
    child: ColoredBox(
      color: const Color(0xFF13223A),
      child: AspectRatio(
        aspectRatio: (recording?.width ?? 16) / (recording?.height ?? 9),
        child: player?.ready == true && lastVideoError == null
            ? InteractiveViewer(
                minScale: 1,
                maxScale: 4,
                child: KeyedSubtree(
                  key: const Key('bay-video'),
                  child: LayoutBuilder(
                    builder: (context, c) => GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (tap) {
                        if (timeline == null || !markings) {
                          return;
                        }
                        final point = Offset(
                          tap.localPosition.dx * timeline!.width / c.maxWidth,
                          tap.localPosition.dy * timeline!.height / c.maxHeight,
                        );
                        for (final bay in timeline!.bays.reversed) {
                          final path = Path()..addPolygon(bay.points, true);
                          if (path.contains(point)) {
                            setState(() {
                              selectedBay = bay.id;
                            });
                            break;
                          }
                        }
                      },
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          player!.video(),
                          PointerInterceptor(
                            child: CustomPaint(
                              painter: markings && timeline != null
                                  ? BayOverlay(
                                      timeline!.bays,
                                      list,
                                      Size(timeline!.width, timeline!.height),
                                      selectedBay,
                                      unavailable: sample == null,
                                    )
                                  : null,
                              child: const SizedBox.expand(),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              )
            : Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    lastVideoError ?? recording?.issue ?? 'Loading recording…',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                  ),
                ),
              ),
      ),
    ),
  );

  Widget _details(ReviewRow row) => _card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _title('Bay ${row.id}', 'Decision source: ${reviewSource(row.source)}'),
        const SizedBox(height: 12),
        _state(row.state('final'), row.provisional),
        const SizedBox(height: 12),
        Text(row.reason.replaceAll('_', ' ')),
        const SizedBox(height: 6),
        Text(
          'Reason code: ${row.reason}',
          style: const TextStyle(fontSize: 11, color: ParkingColors.muted),
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 24,
          runSpacing: 14,
          children: [
            for (final entry in {
              'Reference difference': 'reference_difference',
              'MOG2 foreground ratio': 'mog2_foreground_ratio',
              'MobileNet detection score': 'vehicle_detector_score',
              'Empty-match difference': 'vehicle_empty_difference',
              'Empty-match limit': 'vehicle_empty_limit',
              'YOLO detection score': 'yolo_detector_score',
              'Reference time (ms)': 'reference_ms',
              'MOG2 time (ms)': 'mog2_ms',
              'MobileNet time (ms)': 'vehicle_ms',
              'YOLO time (ms)': 'yolo_ms',
            }.entries)
              SizedBox(
                width: 185,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.key,
                      style: const TextStyle(
                        fontSize: 11,
                        color: ParkingColors.muted,
                      ),
                    ),
                    Text(
                      row.values[entry.value] is num
                          ? (row.values[entry.value] as num).toStringAsFixed(
                              entry.value.endsWith('_ms') ? 2 : 5,
                            )
                          : '—',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 18),
        for (final method in ['reference', 'mog2', 'vehicle', 'yolo'])
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              '${method == 'vehicle' ? 'MobileNet + empty' : method.toUpperCase()}: ${row.values['${method}_reason'] ?? (sample == null ? 'No usable sample' : 'Reason not stored in this analysis run')}',
              style: const TextStyle(fontSize: 12, color: ParkingColors.muted),
            ),
          ),
      ],
    ),
  );
}

String _processed(String? value) {
  final date = DateTime.tryParse(value ?? '')?.toLocal();
  return date == null
      ? 'Unavailable'
      : '${date.toIso8601String().replaceFirst('T', ' ')} (browser local time)';
}

Widget _title(String title, String sub) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    Text(
      title,
      style: const TextStyle(
        fontSize: 21,
        fontWeight: FontWeight.w800,
        letterSpacing: -.5,
      ),
    ),
    const SizedBox(height: 5),
    Text(sub, style: const TextStyle(color: ParkingColors.muted, fontSize: 12)),
  ],
);
Widget _card({Key? key, required Widget child}) => Container(
  key: key,
  width: double.infinity,
  padding: const EdgeInsets.all(22),
  decoration: BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(24),
    border: Border.all(color: ParkingColors.border),
    boxShadow: [
      BoxShadow(
        color: ParkingColors.navy.withValues(alpha: .025),
        blurRadius: 25,
        offset: const Offset(0, 8),
      ),
    ],
  ),
  child: child,
);
Widget _badge(String text, Color color) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
  decoration: BoxDecoration(
    color: color.withValues(alpha: .08),
    borderRadius: BorderRadius.circular(8),
  ),
  child: Text(
    text,
    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: color),
  ),
);
Widget _state(String value, bool provisional, {bool skipped = false}) => _badge(
  skipped ? 'SKIPPED' : '${value.toUpperCase()}${provisional ? ' (P)' : ''}',
  skipped ? ParkingColors.muted : reviewColor(value, provisional),
);
Widget _stat(String label, int value, Color color) => Container(
  width: 145,
  padding: const EdgeInsets.all(14),
  decoration: BoxDecoration(
    color: color.withValues(alpha: .05),
    borderRadius: BorderRadius.circular(14),
  ),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        '$value',
        style: TextStyle(
          fontSize: 27,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
      Text(
        label,
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: ParkingColors.muted,
        ),
      ),
    ],
  ),
);

class BayOverlay extends CustomPainter {
  BayOverlay(
    this.bays,
    this.rows,
    this.sourceSize,
    this.selected, {
    this.unavailable = false,
  });
  final List<ReviewBay> bays;
  final List<ReviewRow> rows;
  final Size sourceSize;
  final String? selected;
  final bool unavailable;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(
      size.width / sourceSize.width,
      size.height / sourceSize.height,
    );
    final byId = {for (final row in rows) row.id: row};
    final dense = bays.length > 20;
    for (final bay in bays) {
      final row = byId[bay.id];
      final color = reviewColor(
        row?.state('final') ?? 'unknown',
        row?.provisional ?? false,
      );
      final path = Path()..addPolygon(bay.points, true);
      canvas.drawPath(
        path,
        Paint()..color = color.withValues(alpha: bay.id == selected ? .2 : .07),
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..strokeWidth = (bay.id == selected
              ? 3.5
              : dense
              ? 1.2
              : 2.2)
          ..style = PaintingStyle.stroke,
      );
      final label = TextPainter(
        text: TextSpan(
          text: '${bay.label}${row?.provisional == true ? ' P' : ''}',
          style: TextStyle(
            fontFamily: 'Manrope',
            fontWeight: FontWeight.w800,
            fontSize: dense ? 10 : 17,
            color: Colors.white,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final p = bay.points.first;
      final origin = Offset(
        p.dx.clamp(0, sourceSize.width - label.width - 4),
        (p.dy - label.height - 3).clamp(0, sourceSize.height - label.height),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            origin.dx - 2,
            origin.dy - 1,
            label.width + 4,
            label.height + 2,
          ),
          const Radius.circular(2),
        ),
        Paint()..color = color.withValues(alpha: .92),
      );
      label.paint(canvas, origin);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant BayOverlay old) =>
      old.rows != rows ||
      old.selected != selected ||
      old.bays != bays ||
      old.unavailable != unavailable;
}
