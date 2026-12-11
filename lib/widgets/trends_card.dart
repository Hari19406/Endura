// lib/widgets/trends_card.dart
//
// You → Stats "TRENDS" card: a compact range control (8W / 6M / 1Y / All) in
// the header, one metric selector (a sheet listing all seven metrics), a
// headline with its change vs the previous equivalent period, and one
// compact chart. The current bucket is solid, past buckets lighter, totals
// get a dashed average line, and the right edge labels the scale; tapping a
// bucket reads it out under the chart. All maths lives in
// `trend_analytics.dart`; this widget only lays out what it returns. Missing
// HR is shown as missing (gaps and an "N of M runs" coverage caption), never
// filled in.

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../services/best_efforts_service.dart';
import '../theme/app_colors.dart';
import '../utils/trend_analytics.dart';
import '../utils/unit_utils.dart';
import 'glass_surface.dart';
import 'stats/stats_card.dart';

typedef BestEffortSeriesLoader =
    Future<List<BestEffortPoint>> Function(DistanceCategory category);

class TrendsCard extends StatefulWidget {
  final List<TrendRun> runs;
  final BestEffortSeriesLoader loadBestEfforts;
  final bool useMiles;

  /// Test seam: "today" for the window maths.
  final DateTime? now;
  final TrendRange initialRange;
  final TrendMetric initialMetric;
  final DistanceCategory initialCategory;

  const TrendsCard({
    super.key,
    required this.runs,
    required this.loadBestEfforts,
    required this.useMiles,
    this.now,
    this.initialRange = TrendRange.weeks8,
    this.initialMetric = TrendMetric.distance,
    this.initialCategory = DistanceCategory.k5,
  });

  @override
  State<TrendsCard> createState() => _TrendsCardState();
}

class _TrendsCardState extends State<TrendsCard> {
  late TrendRange _range = widget.initialRange;
  late TrendMetric _metric = widget.initialMetric;
  late DistanceCategory _category = widget.initialCategory;

  /// Tapped bucket / effort index; null = the latest one.
  int? _selected;

  final Map<DistanceCategory, List<BestEffortPoint>> _efforts = {};
  final Set<DistanceCategory> _loading = {};
  int _generation = 0;

  static const double _chartHeight = 140;
  static const double _bottomReserved = 30;
  static const double _axisWidth = 44;

  @override
  void initState() {
    super.initState();
    if (_metric == TrendMetric.bestEffort) _ensureEfforts(_category);
  }

  @override
  void didUpdateWidget(TrendsCard old) {
    super.didUpdateWidget(old);
    if (!identical(old.runs, widget.runs)) {
      // Runs reloaded (a run was added or deleted): efforts may have changed.
      _generation++;
      _efforts.clear();
      _loading.clear();
      _selected = null;
      if (_metric == TrendMetric.bestEffort) _ensureEfforts(_category);
    }
  }

  Future<void> _ensureEfforts(DistanceCategory category) async {
    if (_efforts.containsKey(category) || _loading.contains(category)) return;
    final generation = _generation;
    _loading.add(category);
    List<BestEffortPoint> points;
    try {
      points = TrendAnalytics.withProgressivePrs(
        await widget.loadBestEfforts(category),
      );
    } catch (_) {
      points = const [];
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _loading.remove(category);
      _efforts[category] = points;
    });
  }

  DateTime get _now => widget.now ?? DateTime.now();

  void _setRange(TrendRange r) => setState(() {
    _range = r;
    _selected = null;
  });

  void _setMetric(TrendMetric m) {
    setState(() {
      _metric = m;
      _selected = null;
    });
    if (m == TrendMetric.bestEffort) _ensureEfforts(_category);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final p = StatsPalette.of(context);
    return StatsCard(child: widget.runs.isEmpty ? _empty(p) : _content(c, p));
  }

  Widget _empty(StatsPalette p) => Column(
    key: const Key('trends-empty'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const StatsCardHeader('Trends'),
      Text(
        'Your trends will appear here once you have logged a run.',
        style: TextStyle(fontSize: 13, color: p.label, height: 1.4),
      ),
    ],
  );

  Widget _content(AppColors c, StatsPalette p) {
    final isEffort = _metric == TrendMetric.bestEffort;
    // Beside the title at normal sizes; on its own row when large text would
    // squeeze the four range buttons.
    final stackRange = MediaQuery.textScalerOf(context).scale(12) > 16;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StatsCardHeader(
          'Trends',
          trailing: stackRange ? null : _rangeControl(c, p),
        ),
        if (stackRange)
          Align(alignment: Alignment.centerLeft, child: _rangeControl(c, p)),
        const SizedBox(height: 4),
        _metricButton(c, p),
        if (isEffort) ...[
          const SizedBox(height: 4),
          StatsChipRow(
            chips: [
              for (final d in DistanceCategory.values)
                StatsChip(
                  key: Key('trends-be-category-${d.name}'),
                  label: d.label,
                  selected: d == _category,
                  onTap: () {
                    setState(() {
                      _category = d;
                      _selected = null;
                    });
                    _ensureEfforts(d);
                  },
                ),
            ],
          ),
        ],
        const SizedBox(height: 10),
        if (isEffort) ..._effortBody(c, p) else ..._metricBody(c, p),
      ],
    );
  }

  /// 8W / 6M / 1Y / All as one compact segmented control. Each segment is
  /// 26px tall visually but its tap area fills the 44px header row.
  Widget _rangeControl(AppColors c, StatsPalette p) {
    // Tighter segments at large text so all four still fit a small phone.
    final big = MediaQuery.textScalerOf(context).scale(12) > 16;
    final box = _rangeBox(c, p, big);
    // Last resort on the narrowest phones: shrink the group, never clip it.
    return big
        ? FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: box,
          )
        : box;
  }

  Widget _rangeBox(AppColors c, StatsPalette p, bool big) => Container(
    padding: const EdgeInsets.all(2),
    decoration: BoxDecoration(
      border: Border.all(color: c.border),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final r in TrendRange.values)
          Semantics(
            button: true,
            selected: r == _range,
            child: GestureDetector(
              key: Key('trends-range-${r.label}'),
              behavior: HitTestBehavior.opaque,
              onTap: () => _setRange(r),
              child: Container(
                constraints: BoxConstraints(
                  minWidth: big ? 0 : 40,
                  minHeight: 26,
                ),
                padding: EdgeInsets.symmetric(horizontal: big ? 5 : 8),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: r == _range ? p.chart.withValues(alpha: 0.08) : null,
                  border: r == _range ? Border.all(color: p.chart) : null,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  r.label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: r == _range ? FontWeight.w700 : FontWeight.w500,
                    color: r == _range ? c.textPrimary : p.label,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _metricButton(AppColors c, StatsPalette p) => Align(
    alignment: Alignment.centerLeft,
    child: InkWell(
      key: const Key('trends-metric-button'),
      onTap: _openMetricSheet,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Container(
          constraints: const BoxConstraints(minHeight: 32),
          padding: const EdgeInsets.only(left: 12, right: 8),
          decoration: BoxDecoration(
            border: Border.all(color: c.border),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  _metric.label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Icon(PhosphorIconsRegular.caretDown, size: 18, color: p.label),
            ],
          ),
        ),
      ),
    ),
  );

  static const _volumeMetrics = [
    TrendMetric.distance,
    TrendMetric.time,
    TrendMetric.runs,
    TrendMetric.elevation,
  ];
  static const _performanceMetrics = [
    TrendMetric.pace,
    TrendMetric.heartRate,
    TrendMetric.bestEffort,
  ];

  Future<void> _openMetricSheet() async {
    final c = context.colors;
    final p = StatsPalette.of(context);
    final picked = await showGlassBottomSheet<TrendMetric>(
      context: context,
      showDragHandle: true,
      // Size to the content (not the default 9/16-of-screen cap), keep it
      // clear of the status bar / notch, and never taller than 85% of the
      // screen — the list scrolls inside that on short phones.
      isScrollControlled: true,
      useSafeArea: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      builder: (sheetContext) {
        Widget group(String title, List<TrendMetric> metrics) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
              child: Text(
                title.toUpperCase(),
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.2,
                  color: p.label,
                ),
              ),
            ),
            for (final m in metrics)
              InkWell(
                key: Key('trends-metric-${m.name}'),
                onTap: () => Navigator.of(sheetContext).pop(m),
                child: Container(
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          m.label,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: m == _metric
                                ? FontWeight.w700
                                : FontWeight.w400,
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                      if (m == _metric)
                        Icon(
                          PhosphorIconsRegular.check,
                          size: 18,
                          color: p.chart,
                        ),
                    ],
                  ),
                ),
              ),
          ],
        );
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            key: const Key('trends-metric-sheet'),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    'Show trend for',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                    ),
                  ),
                ),
                group('Volume', _volumeMetrics),
                group('Performance', _performanceMetrics),
                const SizedBox(height: 12),
              ],
            ),
          ),
        );
      },
    );
    if (picked != null && mounted) _setMetric(picked);
  }

  // ── Totals / pace / HR ────────────────────────────────────────────────────

  List<Widget> _metricBody(AppColors c, StatsPalette p) {
    final result = TrendAnalytics.build(widget.runs, _range, now: _now);
    final summary = result.summary;
    final value = summary.valueFor(_metric);
    final hasData = _hasData(summary);

    return [
      _headline(
        c,
        value == null || !hasData ? '—' : _format(_metric, value),
        _deltaText(result),
      ),
      if (_metric == TrendMetric.heartRate) ...[
        const SizedBox(height: 2),
        Text(
          '${summary.hrRuns} of ${summary.runCount} runs with heart rate',
          key: const Key('trends-hr-coverage'),
          style: TextStyle(fontSize: 12, color: p.label),
        ),
      ],
      const SizedBox(height: 12),
      if (!hasData)
        _noData(p, _noDataText(_metric))
      else ...[
        switch (_metric) {
          TrendMetric.pace || TrendMetric.heartRate => _lineChart(c, p, result),
          _ => _barChart(c, p, result),
        },
        const SizedBox(height: 6),
        _readout(p, _bucketReadout(result)),
      ],
    ];
  }

  bool _hasData(TrendSummary s) => switch (_metric) {
    TrendMetric.pace => s.paceSecondsPerKm != null,
    TrendMetric.heartRate => s.avgHr != null,
    _ => s.runCount > 0,
  };

  String _noDataText(TrendMetric m) => switch (m) {
    TrendMetric.pace => 'No pace data in this period.',
    TrendMetric.heartRate => 'No heart-rate data in this period.',
    _ => 'No runs in this period.',
  };

  Widget _noData(StatsPalette p, String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 24),
    child: Center(
      child: Text(
        text,
        key: const Key('trends-no-data'),
        style: TextStyle(fontSize: 13, color: p.label),
      ),
    ),
  );

  Widget _headline(AppColors c, String value, String? delta) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        value,
        key: const Key('trends-headline'),
        style: TextStyle(
          fontSize: 32,
          fontWeight: FontWeight.w700,
          color: c.textPrimary,
          letterSpacing: -0.8,
          height: 1.1,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      if (delta != null) ...[
        const SizedBox(height: 4),
        Text(
          delta,
          key: const Key('trends-delta'),
          style: TextStyle(fontSize: 12, color: c.textSecondary),
        ),
      ],
    ],
  );

  Widget _readout(StatsPalette p, String text) => Text(
    text,
    key: const Key('trends-readout'),
    style: TextStyle(
      fontSize: 12,
      color: p.label,
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
  );

  /// "▲ 12% vs previous 8 weeks" — null when there is nothing honest to
  /// compare (All, no previous data, or the previous value was zero).
  String? _deltaText(TrendResult result) {
    final previousLabel = result.range.previousLabel;
    final delta = result.deltaFor(_metric);
    if (previousLabel == null || delta == null) return null;

    switch (_metric) {
      case TrendMetric.pace:
        final cur = UnitUtils.displayPaceSeconds(
          delta.current,
          widget.useMiles,
        );
        final prev = UnitUtils.displayPaceSeconds(
          delta.previous,
          widget.useMiles,
        );
        final diff = (cur - prev).round();
        if (diff == 0) return 'Same pace as $previousLabel';
        final unit = UnitUtils.perUnitLabel(widget.useMiles);
        return '${UnitUtils.formatSeconds(diff.abs())} $unit '
            '${diff < 0 ? 'faster' : 'slower'} than $previousLabel';
      case TrendMetric.heartRate:
        final diff = (delta.current - delta.previous).round();
        if (diff == 0) return 'Same as $previousLabel';
        return '${diff > 0 ? '+' : '−'}${diff.abs()} bpm vs $previousLabel';
      default:
        final pct = delta.percent;
        if (pct == null) return null;
        final rounded = pct.round();
        if (rounded == 0) return 'No change vs $previousLabel';
        return '${rounded > 0 ? '▲' : '▼'} ${rounded.abs()}% vs $previousLabel';
    }
  }

  String _format(TrendMetric metric, double v) {
    switch (metric) {
      case TrendMetric.distance:
        return '${UnitUtils.displayDistance(v, widget.useMiles).toStringAsFixed(1)} '
            '${UnitUtils.unitLabel(widget.useMiles)}';
      case TrendMetric.time:
        final total = v.round();
        final h = total ~/ 3600;
        final m = (total % 3600) ~/ 60;
        if (h > 0) return m > 0 ? '${h}h ${m}m' : '${h}h';
        return '${m}m';
      case TrendMetric.runs:
        final n = v.round();
        return n == 1 ? '1 run' : '$n runs';
      case TrendMetric.elevation:
        return '${v.round()} m';
      case TrendMetric.pace:
        final secs = UnitUtils.displayPaceSeconds(v, widget.useMiles).round();
        return '${UnitUtils.formatSeconds(secs)} '
            '${UnitUtils.perUnitLabel(widget.useMiles)}';
      case TrendMetric.heartRate:
        return '${v.round()} bpm';
      case TrendMetric.bestEffort:
        return BestEffortsService.formatElapsed(v.round());
    }
  }

  // ── Charts ────────────────────────────────────────────────────────────────

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  String _bucketLabel(TrendBucket b, TrendGranularity g) =>
      g == TrendGranularity.week
      ? 'Week of ${b.start.day} ${_months[b.start.month - 1]}'
      : '${_months[b.start.month - 1]} ${b.start.year}';

  int _selectedBucket(TrendResult result) =>
      (_selected ?? result.buckets.length - 1).clamp(
        0,
        result.buckets.length - 1,
      );

  String _bucketReadout(TrendResult result) {
    final i = _selectedBucket(result);
    final b = result.buckets[i];
    final v = b.summary.valueFor(_metric);
    final label = _bucketLabel(b, result.window.granularity);
    if (b.summary.runCount == 0 || v == null) return '$label · no runs';
    return '$label · ${_format(_metric, v)}';
  }

  /// Month name under the first bucket of each month (weekly) or every few
  /// months (monthly), with the year on January and on the first bucket.
  Widget _bottomTitle(TrendResult result, double value, StatsPalette p) {
    final buckets = result.buckets;
    final index = value.round();
    if (value != index.toDouble() || index < 0 || index >= buckets.length) {
      return const SizedBox.shrink();
    }
    final g = result.window.granularity;
    final start = buckets[index].start;
    final month = start.month;

    if (g == TrendGranularity.week) {
      if (index > 0 && buckets[index - 1].start.month == month) {
        return const SizedBox.shrink();
      }
    } else {
      final step = (buckets.length / 6).ceil();
      if (index % step != 0) return const SizedBox.shrink();
    }
    final showYear = index == 0 || month == 1;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        showYear
            ? '${_months[month - 1]}\n’${(start.year % 100).toString().padLeft(2, '0')}'
            : _months[month - 1],
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 11, color: p.label, height: 1.2),
      ),
    );
  }

  FlTitlesData _titles(
    Widget Function(double value) bottom, {
    double interval = 1,
  }) => FlTitlesData(
    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
    leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
    bottomTitles: AxisTitles(
      sideTitles: SideTitles(
        showTitles: true,
        reservedSize: _bottomReserved,
        interval: interval,
        getTitlesWidget: (value, meta) => bottom(value),
      ),
    ),
  );

  /// Chart plus a right-hand scale column. [labels] maps a y value to its
  /// text; each is placed at that value's height in the plot area. Taps are
  /// mapped to a fraction (0–1) of the plot width.
  Widget _chartFrame({
    required Widget chart,
    required double minY,
    required double maxY,
    required Map<double, String> labels,
    required StatsPalette p,
    required void Function(double fraction) onTapFraction,
  }) {
    const plotHeight = _chartHeight - _bottomReserved;
    double top(double v) =>
        ((maxY - v) / (maxY - minY) * plotHeight).clamp(0.0, plotHeight) - 7;
    return SizedBox(
      height: _chartHeight,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) => onTapFraction(
                  (d.localPosition.dx / box.maxWidth).clamp(0.0, 0.9999),
                ),
                child: chart,
              ),
            ),
          ),
          SizedBox(
            width: _axisWidth,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (final e in labels.entries)
                  Positioned(
                    top: top(e.key),
                    right: 0,
                    child: Text(
                      e.value,
                      style: TextStyle(
                        fontSize: 11,
                        color: p.label,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _barChart(AppColors c, StatsPalette p, TrendResult result) {
    final values = [
      for (final b in result.buckets) b.summary.valueFor(_metric) ?? 0.0,
    ];
    // Distance charts in the user's unit so the axis matches the headline.
    double shown(double v) => _metric == TrendMetric.distance
        ? UnitUtils.displayDistance(v, widget.useMiles)
        : v;
    final maxValue = values.fold<double>(0, (m, v) => v > m ? v : m);
    final maxY = maxValue <= 0 ? 1.0 : shown(maxValue) * 1.2;
    final many = values.length > 30;
    final selected = _selectedBucket(result);

    final withRuns = [
      for (var i = 0; i < values.length; i++)
        if (result.buckets[i].summary.runCount > 0) shown(values[i]),
    ];
    final avg = withRuns.isEmpty
        ? 0.0
        : withRuns.reduce((a, b) => a + b) / withRuns.length;
    String axis(double displayed) => _metric == TrendMetric.time
        ? _format(_metric, displayed)
        : _metric == TrendMetric.distance
        ? displayed.toStringAsFixed(1)
        : displayed.round().toString();

    return _chartFrame(
      p: p,
      minY: 0,
      maxY: maxY,
      labels: {
        if (maxValue > 0) shown(maxValue): axis(shown(maxValue)),
        0: '0',
      },
      onTapFraction: (f) =>
          setState(() => _selected = (f * values.length).floor()),
      chart: BarChart(
        BarChartData(
          minY: 0,
          maxY: maxY,
          alignment: BarChartAlignment.spaceAround,
          gridData: const FlGridData(show: false),
          borderData: FlBorderData(
            show: true,
            border: Border(bottom: BorderSide(color: c.divider)),
          ),
          titlesData: _titles((v) => _bottomTitle(result, v, p)),
          barTouchData: BarTouchData(enabled: false),
          extraLinesData: ExtraLinesData(
            horizontalLines: [
              if (avg > 0)
                HorizontalLine(
                  y: avg,
                  color: p.label,
                  strokeWidth: 1,
                  dashArray: const [3, 3],
                  label: HorizontalLineLabel(
                    show: true,
                    alignment: Alignment.topLeft,
                    padding: const EdgeInsets.only(bottom: 2),
                    style: TextStyle(fontSize: 11, color: p.label),
                    labelResolver: (_) => 'avg ${axis(avg)}',
                  ),
                ),
            ],
          ),
          barGroups: [
            for (var i = 0; i < values.length; i++)
              BarChartGroupData(
                x: i,
                barRods: [
                  BarChartRodData(
                    toY: shown(values[i]),
                    width: many ? 3 : (values.length > 12 ? 6 : 12),
                    color: i == selected ? p.chart : p.chartPast,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(2),
                    ),
                  ),
                ],
              ),
          ],
        ),
        swapAnimationDuration: Duration.zero,
      ),
    );
  }

  /// Pace and HR as a line with real gaps: a bucket with no data is a break,
  /// never a zero or an interpolated point. Pace is plotted negated so a
  /// faster (smaller) pace sits higher.
  Widget _lineChart(AppColors c, StatsPalette p, TrendResult result) {
    final isPace = _metric == TrendMetric.pace;
    final color = isPace ? p.chart : p.hr;

    double? raw(TrendBucket b) {
      final v = b.summary.valueFor(_metric);
      if (v == null || b.summary.runCount == 0) return null;
      return isPace ? -UnitUtils.displayPaceSeconds(v, widget.useMiles) : v;
    }

    final ys = [for (final b in result.buckets) raw(b)];
    final present = ys.whereType<double>().toList();
    final lo = present.reduce((a, b) => a < b ? a : b);
    final hi = present.reduce((a, b) => a > b ? a : b);
    final pad = _atLeast((hi - lo) * 0.2, isPace ? 5.0 : 2.0);
    final selected = _selectedBucket(result);

    final spots = [
      for (var i = 0; i < ys.length; i++)
        ys[i] == null ? FlSpot.nullSpot : FlSpot(i.toDouble(), ys[i]!),
    ];
    String axis(double y) =>
        isPace ? UnitUtils.formatSeconds((-y).round()) : '${y.round()} bpm';

    return _chartFrame(
      p: p,
      minY: lo - pad,
      maxY: hi + pad,
      labels: {hi: axis(hi), if (hi != lo) lo: axis(lo)},
      onTapFraction: (f) => setState(() => _selected = (f * ys.length).floor()),
      chart: LineChart(
        LineChartData(
          // Half a bucket either side so each point sits in the middle of
          // its slot (matches the tap mapping and the bar layout).
          minX: -0.5,
          maxX: ys.length - 0.5,
          minY: lo - pad,
          maxY: hi + pad,
          gridData: const FlGridData(show: false),
          borderData: FlBorderData(
            show: true,
            border: Border(bottom: BorderSide(color: c.divider)),
          ),
          titlesData: _titles((v) => _bottomTitle(result, v, p)),
          lineTouchData: const LineTouchData(enabled: false),
          lineBarsData: [
            LineChartBarData(
              spots: spots,
              isCurved: false,
              color: color,
              barWidth: 2,
              dotData: FlDotData(
                show: true,
                getDotPainter: (spot, percent, bar, index) =>
                    spot.x.round() == selected
                    ? FlDotCirclePainter(
                        radius: 4.5,
                        color: color,
                        strokeWidth: 2,
                        strokeColor: c.surface,
                      )
                    : FlDotCirclePainter(
                        radius: 2.5,
                        color: color,
                        strokeWidth: 0,
                      ),
              ),
            ),
          ],
        ),
        duration: Duration.zero,
      ),
    );
  }

  static double _atLeast(double v, double min) => v < min ? min : v;

  // ── Best Effort progression ───────────────────────────────────────────────

  List<Widget> _effortBody(AppColors c, StatsPalette p) {
    final label = _category.label;
    if (_loading.contains(_category) && !_efforts.containsKey(_category)) {
      return [
        const SizedBox(
          height: 80,
          child: Center(
            child: SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
      ];
    }

    final all = _efforts[_category] ?? const <BestEffortPoint>[];
    if (all.isEmpty) {
      return [
        _noDataKeyed(
          p,
          'No $label efforts yet. They appear after runs that cover this '
          'distance with GPS data.',
          const Key('trends-be-empty'),
        ),
      ];
    }

    final window = TrendAnalytics.windowFor(
      _range,
      now: _now,
      firstRunDate: all.first.date,
    );
    final points = TrendAnalytics.pointsInWindow(all, window);
    if (points.isEmpty) {
      return [
        _noDataKeyed(
          p,
          'No $label efforts in this period.',
          const Key('trends-be-empty'),
        ),
      ];
    }

    final best = points.map((p) => p.seconds).reduce((a, b) => a < b ? a : b);
    final prs = points.where((p) => p.isPr).length;
    final sel = (_selected ?? points.length - 1).clamp(0, points.length - 1);
    final s = points[sel];
    return [
      _headline(c, BestEffortsService.formatElapsed(best), null),
      const SizedBox(height: 4),
      Text(
        '${points.length} ${points.length == 1 ? 'effort' : 'efforts'}'
        ' · $prs ${prs == 1 ? 'PR' : 'PRs'} in this period',
        key: const Key('trends-be-summary'),
        style: TextStyle(fontSize: 12, color: p.label),
      ),
      const SizedBox(height: 12),
      _effortChart(c, p, points, sel),
      const SizedBox(height: 6),
      Row(
        children: [
          Expanded(
            child: _readout(
              p,
              '${s.date.day} ${_months[s.date.month - 1]} ${s.date.year} · '
              '${BestEffortsService.formatElapsed(s.seconds)}'
              '${s.isPr ? ' · PR' : ''}',
            ),
          ),
          Row(
            key: const Key('trends-be-legend'),
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: p.chart,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                'PR when set',
                style: TextStyle(fontSize: 11, color: p.label),
              ),
            ],
          ),
        ],
      ),
    ];
  }

  Widget _noDataKeyed(StatsPalette p, String text, Key key) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 24),
    child: Center(
      child: Text(
        text,
        key: key,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 13, color: p.label, height: 1.4),
      ),
    ),
  );

  Widget _effortChart(
    AppColors c,
    StatsPalette p,
    List<BestEffortPoint> points,
    int selected,
  ) {
    final first = TrendAnalytics.dateOnly(points.first.date);
    double x(BestEffortPoint pt) => TrendAnalytics.daysBetween(
      first,
      TrendAnalytics.dateOnly(pt.date),
    ).toDouble();

    // Faster (smaller) times plot higher.
    final spots = [
      for (final pt in points) FlSpot(x(pt), -pt.seconds.toDouble()),
    ];
    final prSpots = [
      for (final pt in points)
        if (pt.isPr) FlSpot(x(pt), -pt.seconds.toDouble()),
    ];
    final ys = spots.map((s) => s.y);
    final lo = ys.reduce((a, b) => a < b ? a : b);
    final hi = ys.reduce((a, b) => a > b ? a : b);
    final yPad = _atLeast((hi - lo) * 0.2, 5);
    final span = spots.last.x - spots.first.x;
    final xPad = span <= 0 ? 1.0 : _atLeast(span * 0.04, 1);
    final minX = spots.first.x - xPad;
    final maxX = spots.last.x + xPad;

    return _chartFrame(
      p: p,
      minY: lo - yPad,
      maxY: hi + yPad,
      labels: {
        hi: BestEffortsService.formatElapsed((-hi).round()),
        if (hi != lo) lo: BestEffortsService.formatElapsed((-lo).round()),
      },
      onTapFraction: (f) {
        final day = minX + f * (maxX - minX);
        var nearest = 0;
        for (var i = 1; i < spots.length; i++) {
          if ((spots[i].x - day).abs() < (spots[nearest].x - day).abs()) {
            nearest = i;
          }
        }
        setState(() => _selected = nearest);
      },
      chart: LineChart(
        LineChartData(
          minX: minX,
          maxX: maxX,
          minY: lo - yPad,
          maxY: hi + yPad,
          gridData: const FlGridData(show: false),
          borderData: FlBorderData(
            show: true,
            border: Border(bottom: BorderSide(color: c.divider)),
          ),
          titlesData: _titles((v) {
            final days = v.round();
            if (v < minX || v > maxX) return const SizedBox.shrink();
            final d = DateTime(first.year, first.month, first.day + days);
            return Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '${d.day} ${_months[d.month - 1]}',
                style: TextStyle(fontSize: 11, color: p.label),
              ),
            );
          }, interval: _atLeast((maxX - minX) / 3, 1)),
          lineTouchData: const LineTouchData(enabled: false),
          lineBarsData: [
            // Every effort in the period.
            LineChartBarData(
              spots: spots,
              isCurved: false,
              color: p.chartPast,
              barWidth: 1.5,
              dotData: FlDotData(
                show: true,
                getDotPainter: (spot, percent, bar, index) =>
                    FlDotCirclePainter(
                      radius: index == selected ? 4 : 2.5,
                      color: index == selected ? c.textPrimary : p.label,
                      strokeWidth: 0,
                    ),
              ),
            ),
            // PR points only, drawn on top: no line, a larger ringed dot.
            LineChartBarData(
              spots: prSpots,
              isCurved: false,
              color: Colors.transparent,
              barWidth: 0,
              dotData: FlDotData(
                show: true,
                getDotPainter: (spot, percent, bar, index) =>
                    FlDotCirclePainter(
                      radius: 5,
                      color: p.chart,
                      strokeWidth: 2,
                      strokeColor: c.surface,
                    ),
              ),
            ),
          ],
        ),
        duration: Duration.zero,
      ),
    );
  }
}
