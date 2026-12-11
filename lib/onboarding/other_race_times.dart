/// The part of the current-time page below the wheel: times at other
/// distances, the link to add one, and what we make of the gap between them.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import '../engines/core/race_times.dart';
import '../widgets/race_time_sheet.dart';
import 'onboarding_screen.dart' show EC;

const RaceTimeSheetStyle _sheetStyle = RaceTimeSheetStyle(
  accent: EC.teal,
  onAccent: EC.black,
  surface: EC.surface,
  border: EC.border,
  textPrimary: EC.textPrimary,
  textSecondary: EC.textSecondary,
  muted: EC.muted,
);

class OtherRaceTimes extends StatelessWidget {
  /// The time on the wheel, or null while the wheel holds a placeholder. Other
  /// times can only be added once the main one is real.
  final RaceTimeEntry? mainTime;

  /// Every distance this athlete may give a time for.
  final List<String> distances;

  /// Times at distances other than the wheel's, shortest first.
  final List<RaceTimeEntry> others;

  /// Widest gap among the times that count, if there are two or more.
  final RaceTimeGap? gap;

  /// Where the sheet's wheel starts for a distance.
  final int Function(String distance) suggestSeconds;

  final void Function(String distance, int seconds) onSaved;
  final ValueChanged<String> onRemoved;

  /// The athlete's answer to the big-gap question: is the weaker time real?
  final ValueChanged<bool> onGapAnswered;

  const OtherRaceTimes({
    super.key,
    required this.mainTime,
    required this.distances,
    required this.others,
    required this.gap,
    required this.suggestSeconds,
    required this.onSaved,
    required this.onRemoved,
    required this.onGapAnswered,
  });

  Set<String> get _taken => {
    ?mainTime?.distance,
    for (final t in others) t.distance,
  };

  List<String> get _open =>
      distances.where((d) => !_taken.contains(d)).toList();

  Future<void> _openSheet(
    BuildContext context, {
    RaceTimeEntry? editing,
  }) async {
    HapticFeedback.selectionClick();
    final result = await showModalBottomSheet<RaceTimeSheetResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF141414),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => RaceTimeSheet(
        style: _sheetStyle,
        distances: distances,
        takenDistances: _taken,
        initialDistance: editing?.distance ?? _open.first,
        initialSecondsFor: (d) => editing?.seconds ?? suggestSeconds(d),
        editing: editing != null,
      ),
    );
    if (result == null) return;
    if (result.removed) {
      onRemoved(result.distance);
    } else {
      onSaved(result.distance, result.seconds);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canAdd = mainTime != null && _open.isNotEmpty;
    final main = mainTime;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (others.isNotEmpty) ...[
          const SizedBox(height: 18),
          const Text(
            'OTHER TIMES',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: EC.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          for (final t in others) ...[
            _Row(
              entry: t,
              onTap: () => _openSheet(context, editing: t),
              onRemove: () => onRemoved(t.distance),
            ),
            const SizedBox(height: 8),
          ],
        ],
        if (canAdd) ...[
          SizedBox(height: others.isEmpty ? 12 : 4),
          Center(
            child: Semantics(
              button: true,
              child: GestureDetector(
                key: const ValueKey('add-race-time'),
                behavior: HitTestBehavior.opaque,
                onTap: () => _openSheet(context),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 8,
                    horizontal: 8,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        PhosphorIconsRegular.plusCircle,
                        size: 18,
                        color: EC.teal,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          others.isEmpty
                              ? 'Add a time for another distance'
                              : 'Add another distance',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: EC.teal,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (others.isEmpty)
            const Center(
              child: Text(
                'Optional · makes your paces more accurate',
                style: TextStyle(fontSize: 12, color: EC.muted),
              ),
            ),
        ],
        if (main != null && main.excluded) ...[
          const SizedBox(height: 12),
          Text(
            "We're leaving your ${raceTimeDistanceLabel(main.distance)} time "
            'out of your paces. Move the wheel to use a new one.',
            style: const TextStyle(
              fontSize: 12.5,
              height: 1.45,
              color: EC.textSecondary,
            ),
          ),
        ],
        if (gap != null) ...[
          const SizedBox(height: 14),
          _GapNote(gap: gap!, onAnswered: onGapAnswered),
        ],
      ],
    );
  }
}

class _Row extends StatelessWidget {
  final RaceTimeEntry entry;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  const _Row({
    required this.entry,
    required this.onTap,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.only(left: 14),
        decoration: BoxDecoration(
          color: EC.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: EC.border, width: 0.75),
        ),
        child: Row(
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 74, maxWidth: 110),
              child: Text(
                raceTimeDistanceLabel(entry.distance),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: EC.textPrimary,
                ),
              ),
            ),
            Expanded(
              child: Text(
                formatRaceTime(entry.seconds),
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: EC.textPrimary,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            if (entry.excluded)
              const Text(
                'NOT USED',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                  color: EC.muted,
                ),
              ),
            IconButton(
              tooltip: 'Remove ${raceTimeDistanceLabel(entry.distance)} time',
              onPressed: onRemove,
              icon: const Icon(
                PhosphorIconsRegular.x,
                size: 15,
                color: EC.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GapNote extends StatelessWidget {
  final RaceTimeGap gap;
  final ValueChanged<bool> onAnswered;

  const _GapNote({required this.gap, required this.onAnswered});

  @override
  Widget build(BuildContext context) {
    final shorter = gap.shorter;
    final longer = gap.longer;
    final shortLabel = raceTimeDistanceLabel(shorter.distance);
    final longLabel = raceTimeDistanceLabel(longer.distance);
    final prediction =
        'A ${formatRaceTime(shorter.seconds)} $shortLabel usually means about '
        'a ${formatRaceTime(gap.predictedLongerSeconds)} $longLabel.';
    final needsCheck = gap.needsCheck;

    final String title;
    final String body;
    if (needsCheck) {
      final weaker = raceTimeDistanceLabel(gap.weaker.distance);
      title = "That's a big gap. Was your $weaker a normal day?";
      body =
          '$prediction You ran ${formatRaceTime(longer.seconds)}, which is '
          '${gap.percent}% ${gap.longerIsSlower ? 'slower' : 'faster'}.';
    } else if (gap.isAligned) {
      title = 'Your times line up';
      body = '$prediction One fitness level sets every pace.';
    } else if (gap.longerIsSlower) {
      title = 'Your $shortLabel is ahead of your $longLabel';
      body =
          "$prediction You're closer to ${formatRaceTime(longer.seconds)}, so "
          "we'll keep easy and long runs at your $longLabel level.";
    } else {
      title = 'Your $longLabel is ahead of your $shortLabel';
      body =
          "$prediction You're closer to ${formatRaceTime(longer.seconds)}, so "
          "we'll set easy and long runs from your $longLabel and keep "
          'intervals on your $shortLabel.';
    }

    final accent = needsCheck ? EC.amber : EC.teal;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: needsCheck ? EC.amberBg : EC.tealBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.38), width: 0.75),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: EC.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            body,
            style: const TextStyle(
              fontSize: 12.5,
              height: 1.5,
              color: EC.textSecondary,
            ),
          ),
          if (needsCheck) ...[
            const SizedBox(height: 10),
            _AnswerButton(
              key: const ValueKey('gap-real'),
              label:
                  "Yes, that's my real ${raceTimeDistanceLabel(gap.weaker.distance)}",
              highlighted: true,
              onTap: () => onAnswered(true),
            ),
            const SizedBox(height: 6),
            _AnswerButton(
              key: const ValueKey('gap-tough'),
              label: 'It was a tough day',
              onTap: () => onAnswered(false),
            ),
          ],
        ],
      ),
    );
  }
}

class _AnswerButton extends StatelessWidget {
  final String label;
  final bool highlighted;
  final VoidCallback onTap;

  const _AnswerButton({
    super.key,
    required this.label,
    required this.onTap,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: EC.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: highlighted ? EC.amber : EC.border,
            width: 0.75,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: highlighted ? EC.amber : EC.textPrimary,
          ),
        ),
      ),
    );
  }
}
