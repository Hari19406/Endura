import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../theme/app_colors.dart';
import '../utils/database_service.dart';
import '../utils/run_title.dart';
import '../utils/temperature_unit.dart';
import '../utils/unit_utils.dart';
import '../utils/workout_type_style.dart';
import '../widgets/route_trace_painter.dart';
import '../widgets/route_map_preview.dart';
import '../widgets/rename_run_sheet.dart';
import '../widgets/watch_import_card.dart';
import '../models/run_source.dart';
import '../services/location_service.dart';
import '../services/user_name_service.dart';

/// The You screen's History tab.
///
/// Renders straight off [RunRecord] (a superset of RunHistory) so filtering
/// can reorder freely — the old implementation paired `_runRecords[i]` with
/// `_runHistory[i]` positionally, which only held while the list was
/// unsorted and unfiltered.
///
/// Layout (2026-11 redesign, docs/prototypes/history_redesign/): filter
/// chips, then one open (cardless) activity per run — athlete header
/// (avatar, name, date/time, place), title, labelled stats, and the same
/// real-tile route map the Activity screen uses. Totals and trends live on the Stats tab, not here.
class HistoryTab extends StatefulWidget {
  final List<RunRecord> records;
  final Future<void> Function() onRefresh;
  final void Function(RunRecord) onOpenRun;

  /// Called after a long-press rename is saved, so the owner can re-read
  /// [records] without a full reload.
  final VoidCallback? onRunRenamed;

  /// The signed-in athlete, for each card's header. A null name falls back
  /// to [UserNameService]; a null avatar shows the name's initials.
  final String? athleteName;
  final String? avatarUrl;

  /// Test seam: start point → "Area, Region" (defaults to the geocoder).
  @visibleForTesting
  final Future<String?> Function(double lat, double lng)? placeLookup;

  const HistoryTab({
    super.key,
    required this.records,
    required this.onRefresh,
    required this.onOpenRun,
    this.onRunRenamed,
    this.athleteName,
    this.avatarUrl,
    this.placeLookup,
  });

  @override
  State<HistoryTab> createState() => _HistoryTabState();
}

/// A filter chip. A null [type] means "All".
class _TypeFilter {
  final String? type;
  final String label;
  const _TypeFilter(this.type, this.label);
}

const List<_TypeFilter> _filters = [
  _TypeFilter(null, 'All'),
  _TypeFilter('easy', 'Easy'),
  _TypeFilter('tempo', 'Tempo'),
  _TypeFilter('interval', 'Intervals'),
  _TypeFilter('long', 'Long'),
  _TypeFilter('free', 'Free Run'),
  _TypeFilter('race', 'Race'),
];

class _HistoryTabState extends State<HistoryTab> {
  String? _activeType;
  bool _useMiles = UnitUtils.useMilesNotifier.value;

  /// Decoded route per record, so scrolling doesn't re-decode polylines on
  /// every rebuild. Keyed by the record object: a reload hands us new ones.
  final Expando<List<Map<String, double>>> _routeCache = Expando();

  @override
  void initState() {
    super.initState();
    UnitUtils.useMilesNotifier.addListener(_onUnitPrefChanged);
  }

  @override
  void dispose() {
    UnitUtils.useMilesNotifier.removeListener(_onUnitPrefChanged);
    super.dispose();
  }

  void _onUnitPrefChanged() {
    if (mounted) setState(() => _useMiles = UnitUtils.useMilesNotifier.value);
  }

  // ── Derived data ─────────────────────────────────────────────────────────

  List<RunRecord> get _filtered {
    if (_activeType == null) return widget.records;
    return widget.records
        .where((r) => r.workoutType.toLowerCase() == _activeType)
        .toList();
  }

  List<Map<String, double>> _routeOf(RunRecord record) =>
      _routeCache[record] ??= record.toRunHistory().gpsPoints;

  /// Where each run started. Memoised per record so a rebuild doesn't
  /// restart the lookup (the geocoder also caches by coordinates).
  final Expando<Future<String?>> _placeCache = Expando();

  Future<String?>? _placeOf(RunRecord record, List<Map<String, double>> route) {
    if (route.isEmpty) return null;
    final start = route.first;
    return _placeCache[record] ??=
        (widget.placeLookup ?? LocationService.placeForCoordinates)(
          start['lat']!,
          start['lng']!,
        );
  }

  String get _athleteName {
    final n = widget.athleteName?.trim();
    return (n != null && n.isNotEmpty) ? n : UserNameService.displayOrFallback;
  }

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final runs = _filtered;

    if (widget.records.isEmpty) {
      return RefreshIndicator(
        color: c.accent,
        onRefresh: widget.onRefresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: WatchImportCard(
                onImported: widget.onRefresh,
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
              ),
            ),
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: _buildEmptyState()),
            ),
          ],
        ),
      );
    }

    // padding (not viewPadding) includes the floating nav's height.
    final bottomInset = 24 + MediaQuery.paddingOf(context).bottom;

    return RefreshIndicator(
      color: c.accent,
      onRefresh: widget.onRefresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: WatchImportCard(
              onImported: widget.onRefresh,
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
            ),
          ),
          // Not pinned: a pinned row slid under the You header's translucent
          // segmented tabs and showed through them.
          SliverPadding(
            padding: const EdgeInsets.only(top: 16),
            sliver: SliverToBoxAdapter(
              child: SizedBox(
                key: const Key('history-filter-row'),
                height: 60,
                child: _buildFilterRow(),
              ),
            ),
          ),
          if (runs.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _buildFilteredEmptyState(),
            )
          else
            // Open, Strava-style: no card box, the map runs edge to edge,
            // and a hairline separates runs.
            SliverList.separated(
              itemCount: runs.length,
              separatorBuilder: (_, _) => Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Divider(color: c.divider, height: 1, thickness: 1),
              ),
              itemBuilder: (context, i) => _buildRunCard(runs[i]),
            ),
          SliverToBoxAdapter(child: SizedBox(height: bottomInset)),
        ],
      ),
    );
  }

  // ── Filter chips ─────────────────────────────────────────────────────────

  /// Horizontally scrollable rather than wrapped, so every chip stays
  /// reachable without the row growing.
  Widget _buildFilterRow() {
    return ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(24, 6, 24, 6),
      itemCount: _filters.length,
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (context, i) => _buildChip(_filters[i]),
    );
  }

  Widget _buildChip(_TypeFilter filter) {
    final c = context.colors;
    final selected = _activeType == filter.type;
    final tint = filter.type == null
        ? c.chartAccent
        : WorkoutTypeStyle.color(context, filter.type!);

    return Semantics(
      button: true,
      selected: selected,
      label: filter.label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _activeType = filter.type);
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            constraints: const BoxConstraints(minHeight: 48),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: selected ? tint.withValues(alpha: 0.16) : c.surfaceAlt,
              border: Border.all(
                color: selected ? tint.withValues(alpha: 0.55) : c.border,
              ),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Text(
              filter.label,
              style: TextStyle(
                fontSize: 13,
                // Weight shifts too — selection is never colour-only.
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? tint : c.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── Run card ─────────────────────────────────────────────────────────────

  Future<void> _renameRun(RunRecord record) async {
    final id = record.id;
    if (id == null) return;
    final renamed = await showRenameRunSheet(
      context,
      runId: id,
      currentTitle: RunTitle.display(record.title, record.workoutType),
      surface: 'history',
    );
    if (renamed != null) widget.onRunRenamed?.call();
  }

  Widget _buildRunCard(RunRecord record) {
    final c = context.colors;
    final typeLabel = WorkoutTypeStyle.label(record.workoutType);
    final title = RunTitle.display(record.title, record.workoutType);
    final route = _routeOf(record);

    return Semantics(
      // Keyed by run: the list reuses elements by index, and the map keeps
      // its route in State, so a filter change must not hand one run's map
      // to another run.
      key: ValueKey('history-run-${record.id ?? identityHashCode(record)}'),
      button: true,
      label: '$typeLabel run, $title',
      onLongPressHint: 'Rename',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => widget.onOpenRun(record),
          onLongPress: record.id == null ? null : () => _renameRun(record),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                // 24: lines up with the filter chips.
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildAthleteHeader(record, route),
                    const SizedBox(height: 14),
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                        letterSpacing: -0.3,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 14),
                    _buildStatRow(record),
                    ..._buildFooter(record),
                  ],
                ),
              ),
              // Treadmill / pre-polyline runs simply end after the stats —
              // no empty map box.
              if (route.length > 1) _buildRouteMap(route),
            ],
          ),
        ),
      ),
    );
  }

  /// Strava-style header: avatar, then the athlete's name over
  /// "Tue 27 Oct at 6:20 AM · ⌚ Garmin Connect" and, once geocoded, the
  /// place the run started. The run type isn't shown here (the filter chips
  /// cover it).
  Widget _buildAthleteHeader(
    RunRecord record,
    List<Map<String, double>> route,
  ) {
    final c = context.colors;
    final imported = RunSource.isImported(record.source);
    final source = RunSource.label(
      source: record.source,
      sourceApp: record.sourceApp,
    );
    final meta = TextStyle(
      fontSize: 12.5,
      color: c.textTertiary,
      fontWeight: FontWeight.w500,
    );
    final place = _placeOf(record, route);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildAvatar(),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _athleteName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Row(
                children: [
                  Flexible(
                    child: Text(
                      _formatWhen(record.date) + (imported ? '  ·' : ''),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: meta,
                    ),
                  ),
                  // Imported from a watch: the cue plus the app it came from.
                  // Live runs show no source label.
                  if (imported) ...[
                    const SizedBox(width: 6),
                    Semantics(
                      label: 'Recorded with $source',
                      child: Icon(
                        PhosphorIconsRegular.watch,
                        size: 13,
                        color: c.textTertiary,
                      ),
                    ),
                    const SizedBox(width: 3),
                    Flexible(
                      child: ExcludeSemantics(
                        child: Text(
                          source,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: meta,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              if (place != null)
                FutureBuilder<String?>(
                  future: place,
                  builder: (context, snap) {
                    final label = snap.data;
                    if (label == null) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Row(
                        children: [
                          ExcludeSemantics(
                            child: Icon(
                              PhosphorIconsRegular.mapPin,
                              size: 13,
                              color: c.textTertiary,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              label,
                              key: const Key('history-run-place'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: meta,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// The athlete's photo, or their initials on a tinted disc.
  Widget _buildAvatar() {
    final c = context.colors;
    const radius = 20.0;
    final url = widget.avatarUrl;
    if (url != null && url.isNotEmpty) {
      return ExcludeSemantics(
        child: CircleAvatar(
          radius: radius,
          backgroundColor: c.surfaceAlt,
          backgroundImage: NetworkImage(url),
        ),
      );
    }
    final parts = _athleteName.trim().split(RegExp(r'\s+'));
    final initials = parts.length > 1
        ? parts.first.characters.first + parts.last.characters.first
        : parts.first.characters.take(2).toString();
    return ExcludeSemantics(
      child: CircleAvatar(
        radius: radius,
        backgroundColor: c.surfaceAlt,
        child: Text(
          initials.toUpperCase(),
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: c.textSecondary,
          ),
        ),
      ),
    );
  }

  /// Distance / Pace / Time, label above value (Strava,
  /// Endorphins). A Wrap, so a large text scale drops a stat onto a second
  /// line instead of overflowing.
  Widget _buildStatRow(RunRecord record) {
    final distance = UnitUtils.displayDistance(record.distanceKm, _useMiles);
    final unit = UnitUtils.unitLabel(_useMiles);

    return Wrap(
      spacing: 28,
      runSpacing: 12,
      children: [
        _stat('Distance', distance.toStringAsFixed(2), unit),
        _stat(
          'Pace',
          UnitUtils.formatPaceString(record.averagePace, _useMiles),
          '/${_useMiles ? 'mi' : 'km'}',
        ),
        if (record.durationSeconds > 0)
          _stat('Time', _formatClock(record.durationSeconds), null),
      ],
    );
  }

  Widget _stat(String label, String value, String? unit) {
    final c = context.colors;
    return Semantics(
      label: '$label $value${unit == null ? '' : ' $unit'}',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: c.textTertiary)),
          const SizedBox(height: 3),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: value),
                if (unit != null)
                  TextSpan(
                    text: unit.startsWith('/') ? unit : ' $unit',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: c.textSecondary,
                      letterSpacing: 0,
                    ),
                  ),
              ],
            ),
            maxLines: 1,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w600,
              color: c.textPrimary,
              letterSpacing: -0.3,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  /// Weather, average HR and RPE — only what this run actually stored.
  List<Widget> _buildFooter(RunRecord record) {
    final weather = record.weather;
    final items = [
      if (weather != null)
        _metaItem(
          PhosphorIconsRegular.thermometerSimple,
          '${TemperatureUnit.format(weather.tempC)}  ·  ${weather.humidityPercent}% humidity',
        ),
      if (record.avgHeartRate != null)
        _metaItem(PhosphorIconsRegular.heartbeat, '${record.avgHeartRate} bpm'),
      if (record.rpe != null)
        _metaItem(PhosphorIconsRegular.gauge, 'RPE ${record.rpe}/10'),
    ];
    if (items.isEmpty) return const [];
    return [
      const SizedBox(height: 14),
      Wrap(spacing: 16, runSpacing: 6, children: items),
    ];
  }

  Widget _metaItem(IconData icon, String text) {
    final c = context.colors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Decorative: the adjacent text already carries the meaning.
        ExcludeSemantics(child: Icon(icon, size: 13, color: c.textTertiary)),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: c.textSecondary,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }

  /// The Activity screen's map: real MapTiler tiles fitted to the route,
  /// start / finish dots, and the plain trace underneath while tiles load or
  /// if they can't. Full screen width, square corners (Strava).
  Widget _buildRouteMap(List<Map<String, double>> route) {
    final c = context.colors;
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: DecoratedBox(
        decoration: BoxDecoration(color: c.background),
        child: RouteMapPreview(
          points: route,
          fallback: CustomPaint(
            size: Size.infinite,
            painter: RouteTracePainter(
              points: route,
              color: c.chartAccent,
              strokeWidth: 3,
              padding: RouteMapPreview.fitPadding.left,
              startDot: true,
            ),
          ),
        ),
      ),
    );
  }

  // ── Empty states ─────────────────────────────────────────────────────────

  Widget _buildEmptyState() {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.all(40),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: c.divider,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Center(
              child: Icon(
                PhosphorIconsRegular.personSimpleRun,
                size: 32,
                color: c.textFaint,
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text(
            'No runs yet',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Your first run will show here',
            style: TextStyle(fontSize: 13, color: c.textTertiary),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildFilteredEmptyState() {
    final c = context.colors;
    final label = _activeType == null
        ? 'runs'
        : '${WorkoutTypeStyle.label(_activeType!).toLowerCase()}s';

    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 48, 40, 40),
      child: Column(
        children: [
          Icon(
            PhosphorIconsRegular.funnelSimpleX,
            size: 28,
            color: c.textFaint,
          ),
          const SizedBox(height: 16),
          Text(
            'No $label yet',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: c.textPrimary,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () {
              HapticFeedback.selectionClick();
              setState(() => _activeType = null);
            },
            child: Text(
              'Clear filter',
              style: TextStyle(color: c.chartAccent, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  // ── Formatting helpers ───────────────────────────────────────────────────

  /// "Today at 6:12 AM", "Yesterday at 7:03 PM", "Tue 27 Oct at 6:20 AM",
  /// or "27 Oct 2025 at 7:00 AM" for an earlier year.
  String _formatWhen(DateTime date) => formatHistoryWhen(date, DateTime.now());

  /// Stopwatch style, like the activity screen: "1:15:32" or "30:28".
  String _formatClock(int totalSeconds) {
    final h = totalSeconds ~/ 3600;
    final m = (totalSeconds % 3600) ~/ 60;
    final s = totalSeconds % 60;
    final ss = s.toString().padLeft(2, '0');
    if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$ss';
    return '$m:$ss';
  }
}

/// The History card's date line. Compares calendar days, not 24-hour spans:
/// `now.difference(date).inDays` called an 11pm run "Today" at 9am the next
/// morning.
@visibleForTesting
String formatHistoryWhen(DateTime date, DateTime now) {
  final day = DateTime(date.year, date.month, date.day);
  final today = DateTime(now.year, now.month, now.day);
  // Rounded: across a DST change two midnights can be 23 or 25 hours apart.
  final daysAgo = (today.difference(day).inHours / 24).round();
  final time = DateFormat('h:mm a').format(date);

  if (daysAgo == 0) return 'Today at $time';
  if (daysAgo == 1) return 'Yesterday at $time';
  if (date.year == now.year) {
    return '${DateFormat('EEE d MMM').format(date)} at $time';
  }
  return '${DateFormat('d MMM yyyy').format(date)} at $time';
}
