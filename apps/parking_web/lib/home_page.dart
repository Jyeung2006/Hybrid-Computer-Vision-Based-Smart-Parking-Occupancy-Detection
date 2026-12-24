import 'package:flutter/material.dart';
import 'data/parking_api.dart';
import 'data/parking_snapshot.dart';
import 'theme.dart';
import 'widgets/page_frame.dart';
import 'widgets/parking_map.dart';

/// One question, answered in one screen: where is a free parking space?
class HomePage extends StatefulWidget {
  const HomePage({super.key, this.api});
  final ParkingApi? api;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final controller = ParkingController(widget.api ?? ParkingApi())
    ..start();
  String? picked;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void showHelp() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text(
        'How it works',
        style: TextStyle(fontWeight: FontWeight.w800),
      ),
      content: const SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Spotlens looks at camera recordings of a parking area and works out which spaces are empty.',
            ),
            SizedBox(height: 14),
            Text(
              'The recordings are saved ones, and each area was filmed at a different time. A space shown as free may be taken now.',
            ),
            SizedBox(height: 14),
            Text(
              'If Spotlens cannot tell, the space is marked "Not sure" and is never counted as free.',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => PageFrame(
    action: MediaQuery.textScalerOf(context).scale(1) > 1.4
        ? IconButton(
            onPressed: showHelp,
            tooltip: 'How it works',
            icon: const Icon(Icons.help_outline_rounded),
          )
        : TextButton(onPressed: showHelp, child: const Text('How it works')),
    child: ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final areas = controller.snapshot?.areas;
        // Start on the area with the most free spaces, then follow the visitor.
        final selected = areas == null
            ? null
            : areas.where((area) => area.id == picked).firstOrNull ??
                  areas.reduce((a, b) => b.free > a.free ? b : a);
        final intro = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _Intro(),
            const SizedBox(height: 24),
            if (areas != null)
              _AreaPicker(
                areas: areas,
                selected: selected!.id,
                onSelected: (id) => setState(() => picked = id),
                stacked: MediaQuery.sizeOf(context).width >= 980,
              ),
          ],
        );
        final Widget result = selected != null
            ? _AreaResult(area: selected)
            : controller.failed
            ? _Unavailable(onRetry: controller.refresh)
            : const _Loading();
        return LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 900) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [intro, const SizedBox(height: 28), result],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 350, child: intro),
                const SizedBox(width: 56),
                Expanded(child: result),
              ],
            );
          },
        );
      },
    ),
  );
}

class _Intro extends StatelessWidget {
  const _Intro();
  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            'Find a free parking space',
            style: TextStyle(
              fontSize: wide ? 44 : 31,
              height: 1.1,
              fontWeight: FontWeight.w800,
              letterSpacing: wide ? -1.6 : -1,
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'From saved recordings, not a live camera. Check the space when you arrive.',
          key: Key('not-live'),
          style: TextStyle(color: ParkingColors.muted),
        ),
      ],
    );
  }
}

class _AreaPicker extends StatelessWidget {
  const _AreaPicker({
    required this.areas,
    required this.selected,
    required this.onSelected,
    required this.stacked,
  });
  final bool stacked;
  final List<ParkingArea> areas;
  final String selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 12.0;
      final sideBySide =
          !stacked && MediaQuery.textScalerOf(context).scale(1) <= 1.3;
      final width = sideBySide
          ? (constraints.maxWidth - gap) / 2
          : constraints.maxWidth;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final area in areas)
            SizedBox(
              width: width,
              child: AreaTile(
                area: area,
                selected: area.id == selected,
                onTap: () => onSelected(area.id),
              ),
            ),
        ],
      );
    },
  );
}

class AreaTile extends StatelessWidget {
  const AreaTile({
    super.key,
    required this.area,
    required this.selected,
    required this.onTap,
  });
  final ParkingArea area;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(18);
    final summary = area.hasResult
        ? '${area.free} of ${area.capacity} spaces free'
        : 'No result right now';
    return Semantics(
      button: true,
      selected: selected,
      label: '${area.displayName}, $summary',
      excludeSemantics: true,
      onTap: onTap,
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: selected ? Colors.white : ParkingColors.surface,
          borderRadius: radius,
          border: Border.all(
            color: selected ? ParkingColors.ink : ParkingColors.surface,
            width: 2,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    area.displayName,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    area.hasResult ? '${area.free}' : '–',
                    key: Key('${area.id}-free'),
                    style: TextStyle(
                      fontSize: 52,
                      height: 1.1,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -2,
                      color: area.free > 0
                          ? ParkingColors.free
                          : ParkingColors.ink,
                    ),
                  ),
                  Text(
                    area.hasResult
                        ? 'free of ${area.capacity}'
                        : 'No result right now',
                    style: const TextStyle(color: ParkingColors.muted),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AreaResult extends StatelessWidget {
  const _AreaResult({required this.area});
  final ParkingArea area;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Semantics(
        header: true,
        child: Text(
          area.displayName,
          key: const Key('map-title'),
          style: const TextStyle(
            fontSize: 24,
            height: 1.25,
            fontWeight: FontWeight.w800,
            letterSpacing: -.6,
          ),
        ),
      ),
      const SizedBox(height: 8),
      if (area.hasResult) ...[
        MapLegend(spaces: area.spaces),
        const SizedBox(height: 16),
        ParkingMap(name: area.displayName, spaces: area.spaces),
      ] else
        const _Message(
          title: 'No result for this area right now',
          text: 'Spotlens could not read the latest recording clearly enough.',
        ),
      const SizedBox(height: 12),
      Text(
        [
          if (area.hasResult) 'Simple map, not to scale.',
          if (area.analysedAt != null)
            'Recording checked on ${formatDate(area.analysedAt!.toLocal())}.',
        ].join(' '),
        key: const Key('map-note'),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );
}

String formatDate(DateTime date) {
  const months = [
    'January', 'February', 'March', 'April', 'May', 'June', 'July', //
    'August', 'September', 'October', 'November', 'December',
  ];
  return '${date.day} ${months[date.month - 1]} ${date.year}';
}

class _Unavailable extends StatelessWidget {
  const _Unavailable({required this.onRetry});
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => _Message(
    title: 'Parking results are not available',
    text: 'We could not reach Spotlens. It will keep trying.',
    action: FilledButton(onPressed: onRetry, child: const Text('Try again')),
  );
}

class _Loading extends StatelessWidget {
  const _Loading();
  @override
  Widget build(BuildContext context) =>
      const _Message(title: 'Loading free spaces…');
}

class _Message extends StatelessWidget {
  const _Message({required this.title, this.text, this.action});
  final String title;
  final String? text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    constraints: const BoxConstraints(minHeight: 280),
    padding: const EdgeInsets.all(28),
    decoration: BoxDecoration(
      color: ParkingColors.surface,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
        ),
        if (text != null) ...[
          const SizedBox(height: 8),
          Text(
            text!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: ParkingColors.muted),
          ),
        ],
        if (action != null) ...[const SizedBox(height: 20), action!],
      ],
    ),
  );
}
