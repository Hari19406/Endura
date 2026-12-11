/// RaceTimeSheet — add or edit one real race time: distance chips, a time
/// wheel, and a save button. Shared by onboarding (fixed-dark EC colors) and
/// Manage Plan (theme colors), which each pass their own [RaceTimeSheetStyle].
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../engines/core/race_times.dart';

class RaceTimeSheetStyle {
  final Color accent;
  final Color onAccent;
  final Color surface;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color muted;

  const RaceTimeSheetStyle({
    required this.accent,
    required this.onAccent,
    required this.surface,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.muted,
  });
}

class RaceTimeSheetResult {
  final String distance;
  final int seconds;

  /// The athlete tapped Remove; [seconds] is meaningless.
  final bool removed;

  const RaceTimeSheetResult({
    required this.distance,
    required this.seconds,
    this.removed = false,
  });
}

class RaceTimeSheet extends StatefulWidget {
  final RaceTimeSheetStyle style;

  /// Distances offered as chips. Ignored when [editing] (the distance is fixed).
  final List<String> distances;

  /// Chips shown greyed out: distances that already have a time.
  final Set<String> takenDistances;

  final String initialDistance;

  /// Where the wheel starts for a distance. When adding it is only a starting
  /// point: the save button stays off until the athlete moves the wheel, so a
  /// suggestion can't be saved as if it were a real result.
  final int Function(String distance) initialSecondsFor;

  /// Editing an existing time: no chips, and it can be saved or removed as is.
  final bool editing;

  /// Heading when adding a time.
  final String addTitle;

  const RaceTimeSheet({
    super.key,
    required this.style,
    required this.distances,
    required this.takenDistances,
    required this.initialDistance,
    required this.initialSecondsFor,
    this.editing = false,
    this.addTitle = 'Another distance',
  });

  @override
  State<RaceTimeSheet> createState() => _RaceTimeSheetState();
}

class _RaceTimeSheetState extends State<RaceTimeSheet> {
  static const double _wheelHeight = 132;
  static const double _itemExtent = 36;

  late String _distance = widget.initialDistance;
  late int _hours;
  late int _minutes;
  late int _seconds;
  late final FixedExtentScrollController _hoursCtrl;
  late final FixedExtentScrollController _minutesCtrl;
  late final FixedExtentScrollController _secondsCtrl;
  bool _touched = false;

  int get _total => _hours * 3600 + _minutes * 60 + _seconds;

  bool get _canSave => _total > 0 && (widget.editing || _touched);

  @override
  void initState() {
    super.initState();
    _load(widget.initialSecondsFor(_distance));
    _hoursCtrl = FixedExtentScrollController(initialItem: _hours);
    _minutesCtrl = FixedExtentScrollController(initialItem: _minutes);
    _secondsCtrl = FixedExtentScrollController(initialItem: _seconds);
  }

  void _load(int total) {
    final clamped = total.clamp(0, 6 * 3600 - 1);
    _hours = clamped ~/ 3600;
    _minutes = (clamped % 3600) ~/ 60;
    _seconds = clamped % 60;
  }

  @override
  void dispose() {
    _hoursCtrl.dispose();
    _minutesCtrl.dispose();
    _secondsCtrl.dispose();
    super.dispose();
  }

  void _selectDistance(String distance) {
    setState(() {
      _distance = distance;
      _load(widget.initialSecondsFor(distance));
      _touched = false;
    });
    // Moving the wheels ourselves reports the values just loaded, which
    // [_wheelMoved] ignores, so this doesn't count as the athlete's edit.
    _hoursCtrl.jumpToItem(_hours);
    _minutesCtrl.jumpToItem(_minutes);
    _secondsCtrl.jumpToItem(_seconds);
  }

  void _wheelMoved(int value, int current, void Function(int) assign) {
    if (value == current) return;
    setState(() {
      assign(value);
      _touched = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.style;
    final label = raceTimeDistanceLabel(_distance);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: s.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                widget.editing ? 'Your $label time' : widget.addTitle,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: s.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'A race or an all-out solo run from the last 6 months. Not sure '
                'of a time? Skip it. Your runs will fill it in later.',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.45,
                  color: s.textSecondary,
                ),
              ),
              if (!widget.editing) ...[
                const SizedBox(height: 14),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final d in widget.distances)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: _chip(d),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              _wheel(),
              const SizedBox(height: 16),
              SizedBox(
                height: 50,
                child: ElevatedButton(
                  key: const ValueKey('race-time-save'),
                  onPressed: _canSave
                      ? () => Navigator.of(context).pop(
                          RaceTimeSheetResult(
                            distance: _distance,
                            seconds: _total,
                          ),
                        )
                      : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: s.accent,
                    foregroundColor: s.onAccent,
                    disabledBackgroundColor: s.surface,
                    disabledForegroundColor: s.muted,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: Text(
                    widget.editing
                        ? 'Save time'
                        : _touched
                        ? 'Add $label time'
                        : 'Scroll to your time',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              if (widget.editing)
                TextButton(
                  key: const ValueKey('race-time-remove'),
                  onPressed: () => Navigator.of(context).pop(
                    RaceTimeSheetResult(
                      distance: _distance,
                      seconds: 0,
                      removed: true,
                    ),
                  ),
                  child: Text(
                    'Remove this time',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: s.textSecondary,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(String distance) {
    final s = widget.style;
    final taken = widget.takenDistances.contains(distance);
    final selected = _distance == distance;
    return Opacity(
      opacity: taken ? 0.35 : 1,
      child: Semantics(
        button: true,
        selected: selected,
        child: GestureDetector(
          onTap: taken || selected ? null : () => _selectDistance(distance),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: selected ? s.accent : s.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: selected ? s.accent : s.border,
                width: 0.75,
              ),
            ),
            child: Text(
              raceTimeDistanceLabel(distance),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: selected ? s.onAccent : s.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _wheel() {
    final s = widget.style;
    return Container(
      height: _wheelHeight + 26,
      decoration: BoxDecoration(
        color: s.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: s.border, width: 0.75),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          SizedBox(
            height: 26,
            child: Row(
              children: [
                for (final head in const ['HH', 'MM', 'SS'])
                  Expanded(
                    child: Center(
                      child: Text(
                        head,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 1,
                          color: s.muted,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                Center(
                  child: Container(
                    height: _itemExtent,
                    margin: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: s.accent.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                Row(
                  children: [
                    _picker(
                      _hoursCtrl,
                      6,
                      (v) => _wheelMoved(v, _hours, (x) => _hours = x),
                    ),
                    _picker(
                      _minutesCtrl,
                      60,
                      (v) => _wheelMoved(v, _minutes, (x) => _minutes = x),
                    ),
                    _picker(
                      _secondsCtrl,
                      60,
                      (v) => _wheelMoved(v, _seconds, (x) => _seconds = x),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _picker(
    FixedExtentScrollController controller,
    int count,
    ValueChanged<int> onChanged,
  ) => Expanded(
    child: CupertinoPicker(
      scrollController: controller,
      itemExtent: _itemExtent,
      onSelectedItemChanged: onChanged,
      selectionOverlay: const SizedBox.shrink(),
      backgroundColor: Colors.transparent,
      children: List.generate(
        count,
        (i) => Center(
          child: Text(
            i.toString().padLeft(2, '0'),
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w500,
              color: widget.style.textPrimary,
            ),
          ),
        ),
      ),
    ),
  );
}
