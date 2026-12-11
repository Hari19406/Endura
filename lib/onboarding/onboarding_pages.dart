import 'dart:async';
import 'dart:math';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'onboarding_screen.dart' show EC, ET;
import '../../engines/config/archetype_table.dart';
import '../../engines/core/vdot_calculator.dart'
    show secondsForVdot, vdotRawFromPerformance;
import '../../utils/unit_utils.dart';
import '../../engines/plan/run_faster_targets.dart' show isRunFasterGoal;
import '../../engines/plan/walk_run_program.dart' show isIntroGoal;
import 'general_fitness.dart';
import 'next_goal.dart';
import 'open_goals.dart';
import 'plan_length_warning.dart';
import 'plan_runway.dart';
import 'race_details.dart';
import 'run_capability.dart';
import 'recent_volume.dart' show kRecentVolumeWeeks;
import 'volume_guidance.dart';

// ─────────────────────────────────────────────────────────────────────────────
// SHARED WIDGETS
// ─────────────────────────────────────────────────────────────────────────────

/// A page's column. At normal text sizes it is the usual pinned header with an
/// [Expanded] list under it. At large text sizes that header alone can fill the
/// screen, so the whole page scrolls instead and the list takes its own height.
class _PageBody extends StatelessWidget {
  final List<Widget> children;
  const _PageBody({required this.children});

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.textScalerOf(context).scale(10) < 14) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      );
    }
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [for (final w in children) w is Expanded ? w.child : w],
      ),
    );
  }
}

class _Label extends StatelessWidget {
  final String text;
  const _Label(this.text);
  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    style: const TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      color: EC.teal,
      letterSpacing: 0.8,
    ),
  );
}

class _Title extends StatelessWidget {
  final String text;
  const _Title(this.text);
  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(
      fontSize: 26,
      fontWeight: FontWeight.w700,
      color: EC.textPrimary,
      height: 1.25,
      letterSpacing: -0.3,
    ),
  );
}

class _Sub extends StatelessWidget {
  final String text;
  const _Sub(this.text);
  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(fontSize: 14, color: EC.textSecondary, height: 1.55),
  );
}

class _Row extends StatelessWidget {
  final Widget leading;
  final String label;
  final String? sub;
  final bool selected;
  final VoidCallback onTap;

  /// Small tag after the label, e.g. "Suggested next" on a re-plan.
  final String? badge;
  const _Row({
    required this.leading,
    required this.label,
    this.sub,
    required this.selected,
    required this.onTap,
    this.badge,
  });

  @override
  Widget build(BuildContext context) {
    return _A11yTap(
      selected: selected,
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        decoration: BoxDecoration(
          color: selected ? EC.surface2 : EC.surface,
          borderRadius: BorderRadius.circular(ET.cardRadius),
          border: Border.all(
            color: selected ? EC.teal : EC.border,
            width: selected ? 1.5 : ET.borderWidth,
          ),
        ),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: EC.textPrimary,
                    ),
                  ),
                  if (badge != null) ...[
                    const SizedBox(height: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: EC.teal.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        badge!,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: EC.teal,
                          letterSpacing: 0.3,
                        ),
                      ),
                    ),
                  ],
                  if (sub != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      sub!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: EC.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected ? EC.teal : Colors.transparent,
                border: Border.all(
                  color: selected ? EC.teal : EC.border,
                  width: 1.5,
                ),
              ),
              child: selected
                  ? const Icon(
                      PhosphorIconsRegular.check,
                      size: 13,
                      color: EC.black,
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

Widget _iconBox(Color bg, IconData icon, Color fg) => Container(
  width: 44,
  height: 44,
  decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
  child: Icon(icon, size: 22, color: fg),
);

// ─────────────────────────────────────────────────────────────────────────────
// PAGE 1 — INTRO
// ─────────────────────────────────────────────────────────────────────────────

class OPageIntro extends StatelessWidget {
  final AnimationController loopCtrl;
  const OPageIntro({super.key, required this.loopCtrl});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: ET.pagePad,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedBuilder(
            animation: loopCtrl,
            builder: (_, __) => Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: EC.surface,
                shape: BoxShape.circle,
                border: Border.all(
                  color: EC.teal.withOpacity(
                    0.3 + 0.3 * sin(loopCtrl.value * 2 * pi),
                  ),
                  width: 1.5,
                ),
              ),
              child: const Icon(
                PhosphorIconsRegular.personSimpleRun,
                size: 36,
                color: EC.teal,
              ),
            ),
          ),
          const SizedBox(height: 32),
          const Text(
            'Endura',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: EC.teal,
              letterSpacing: 2,
            ),
          ),
          const SizedBox(height: 10),
          RichText(
            text: const TextSpan(
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w700,
                color: EC.textPrimary,
                height: 1.2,
                letterSpacing: -0.5,
              ),
              children: [
                TextSpan(text: "A plan built\naround "),
                TextSpan(
                  text: 'you',
                  style: TextStyle(color: EC.teal),
                ),
                TextSpan(text: "."),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const Text(
            "We learn how you run, adapt every week,\nand build a plan that actually fits your life.",
            style: TextStyle(
              fontSize: 15,
              color: EC.textSecondary,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Takes about 2 minutes',
            style: TextStyle(fontSize: 12, color: EC.muted),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PAGE 2 — GOAL
// ─────────────────────────────────────────────────────────────────────────────

const _raceDistanceKeys = {'5k', '10k', 'half_marathon', 'marathon'};

class OPageGoal extends StatelessWidget {
  /// Non-null once a race (or its distance) has been chosen in the funnel.
  final String? selected;

  /// True when the chosen goal is a "Train for your first …" option. Keeps the
  /// "Upcoming race" row unselected, since both share the same distance key.
  final bool isFirstTimer;

  /// Called when the user taps the (only live) "Upcoming race" row.
  final VoidCallback onOpenRaceFunnel;

  /// Called when the user picks a "Train for your first …" option. Passes the
  /// race-distance key ('5k' | '10k' | 'half_marathon' | 'marathon'); the
  /// onboarding flow marks the run as first-time / completion-focused and skips
  /// the race picker, experience, weekly-volume and race-goal questions.
  final void Function(String distanceKey) onSelectFirstTimer;

  /// Called when the user picks "General fitness" (goal key
  /// [kGeneralFitnessGoal]): no race, no race date, a chosen block length.
  /// Null renders the row as "Coming soon" (hosts that don't wire the funnel).
  final VoidCallback? onSelectGeneralFitness;

  /// Called when the user picks "Run faster" (goal key [kRunFasterGoalKey]).
  /// Null renders the row as "Coming soon".
  final VoidCallback? onSelectRunFaster;

  /// Called when the user picks "Intro to running" (goal key [kIntroGoalKey]).
  /// Null renders the row as "Coming soon".
  final VoidCallback? onSelectIntro;

  /// Re-plan only: the row to tag "Suggested next", from the plan that just
  /// finished (see [suggestedNextGoal]). Null on a first run.
  final GoalOption? suggested;

  /// First run only: opens referral code entry. Null hides the link (re-plans,
  /// or once a code has been applied).
  final VoidCallback? onHaveReferralCode;

  const OPageGoal({
    super.key,
    required this.selected,
    this.isFirstTimer = false,
    this.suggested,
    this.onHaveReferralCode,
    required this.onOpenRaceFunnel,
    required this.onSelectFirstTimer,
    this.onSelectGeneralFitness,
    this.onSelectRunFaster,
    this.onSelectIntro,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: ET.pagePad,
      child: _PageBody(
        children: [
          const SizedBox(height: 32),
          const _Label('Your goal'),
          const SizedBox(height: 8),
          const _Title('What are you\ntraining for?'),
          const SizedBox(height: 6),
          const _Sub(
            "Pick a starting point — we'll fine-tune the details with a few quick questions.",
          ),
          const SizedBox(height: 12),
          // Wraps rather than overflows on small phones and large text sizes.
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: EC.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: EC.border, width: ET.borderWidth),
                ),
                child: const Text(
                  '~1 min setup',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: EC.textSecondary,
                  ),
                ),
              ),
              if (onHaveReferralCode != null)
                TextButton(
                  key: const Key('onboarding-referral-link'),
                  onPressed: onHaveReferralCode,
                  style: TextButton.styleFrom(
                    foregroundColor: EC.teal,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text(
                    'Have a referral code?',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 20),
          Expanded(child: _buildCategoryList()),
        ],
      ),
    );
  }

  Widget _buildCategoryList() {
    return ListView(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      children: [
        const _SectionHeader(
          'Race goals',
          'Training toward a finish line — first-timer or PR.',
        ),
        const SizedBox(height: 12),
        _upcomingRaceRow(),
        const SizedBox(height: 10),
        _firstTimerRow(
          distanceKey: '5k',
          icon: PhosphorIconsRegular.flag,
          iconBg: EC.tealBg,
          iconFg: EC.teal,
          label: 'Train for your first 5K',
          sub:
              'Lower-volume plan, one steady tempo a week — built to get you '
              'to the finish.',
        ),
        const SizedBox(height: 10),
        _firstTimerRow(
          distanceKey: '10k',
          icon: PhosphorIconsRegular.compass,
          iconBg: EC.blueBg,
          iconFg: EC.teal,
          label: 'Train for your first 10K',
          sub:
              'Gentle mileage ramp — easy aerobic runs plus one controlled '
              'tempo.',
        ),
        const SizedBox(height: 10),
        _firstTimerRow(
          distanceKey: 'half_marathon',
          icon: PhosphorIconsRegular.flag,
          glyph: '21',
          iconBg: EC.violetBg,
          iconFg: EC.violet,
          label: 'Train for your first half',
          sub: 'Build to 13.1 with a gradual ramp and time-on-feet long runs.',
        ),
        const SizedBox(height: 10),
        _firstTimerRow(
          distanceKey: 'marathon',
          icon: PhosphorIconsRegular.medal,
          iconBg: EC.redBg,
          iconFg: EC.red,
          label: 'Train for your first marathon',
          sub:
              'A 16+ week buildup for first-time marathoners — easy pace, '
              'long-run focus.',
        ),
        const SizedBox(height: 26),
        const _SectionHeader(
          'General fitness',
          'Stay consistent and improve without a race target.',
        ),
        const SizedBox(height: 12),
        if (onSelectGeneralFitness != null)
          _Row(
            leading: _iconBox(
              EC.tealBgAlt,
              PhosphorIconsRegular.heartbeat,
              EC.teal,
            ),
            label: 'General fitness',
            sub:
                'No race, no deadline. Mostly easy runs, a weekly long run '
                'and one steady session — you pick the length.',
            selected: isGeneralFitnessGoal(selected),
            badge: _badgeFor(GoalOption.generalFitness),
            onTap: onSelectGeneralFitness!,
          )
        else
          const _ComingSoonRow(
            icon: PhosphorIconsRegular.heartbeat,
            iconBg: EC.tealBgAlt,
            iconFg: EC.teal,
            label: 'General fitness',
            sub: 'Stay consistent and improve between events. Pick your level.',
          ),
        const SizedBox(height: 10),
        if (onSelectRunFaster != null)
          _Row(
            leading: _iconBox(
              EC.tealBgAlt,
              PhosphorIconsRegular.lightning,
              EC.teal,
            ),
            label: 'Run faster',
            sub:
                'No race date. A tempo run and an interval session most '
                'weeks, paced from your current time.',
            selected: isRunFasterGoal(selected),
            badge: _badgeFor(GoalOption.runFaster),
            onTap: onSelectRunFaster!,
          )
        else
          const _ComingSoonRow(
            icon: PhosphorIconsRegular.lightning,
            iconBg: EC.tealBgAlt,
            iconFg: EC.teal,
            label: 'Run faster (general fitness)',
            sub:
                'No race target. Two speed workouts per week to build fitness.',
          ),
        const SizedBox(height: 26),
        const _SectionHeader(
          'Getting started',
          'New to running, coming back, or rebuilding after time off.',
        ),
        const SizedBox(height: 12),
        const _ComingSoonRow(
          icon: PhosphorIconsRegular.personSimpleWalk,
          iconBg: EC.blueBg,
          iconFg: EC.teal,
          label: 'Get back into running',
          sub:
              'Three days a week, time-based runs. Easy ramp for lapsed runners.',
        ),
        const SizedBox(height: 10),
        if (onSelectIntro != null)
          _Row(
            leading: _iconBox(
              EC.violetBg,
              PhosphorIconsRegular.sparkle,
              EC.violet,
            ),
            label: 'Intro to running',
            sub:
                'A friendly walk/run plan, three sessions a week, building to '
                '30 minutes of running.',
            selected: isIntroGoal(selected),
            badge: _badgeFor(GoalOption.intro),
            onTap: onSelectIntro!,
          )
        else
          const _ComingSoonRow(
            icon: PhosphorIconsRegular.sparkle,
            iconBg: EC.violetBg,
            iconFg: EC.violet,
            label: 'Intro to running',
            sub: 'A friendly 5-week walk/run plan to get you off the couch.',
          ),
        const SizedBox(height: 10),
        const _ComingSoonRow(
          icon: PhosphorIconsRegular.firstAidKit,
          iconBg: EC.orangeBg,
          iconFg: EC.orange,
          label: 'Return from injury',
          sub: 'Rebuild slowly with a guided ramp window after time off.',
        ),
      ],
    );
  }

  String? _badgeFor(GoalOption option) =>
      suggested == option ? 'SUGGESTED NEXT' : null;

  static GoalOption _firstTimerOption(String distanceKey) =>
      switch (distanceKey) {
        '10k' => GoalOption.first10k,
        'half_marathon' => GoalOption.firstHalf,
        'marathon' => GoalOption.firstMarathon,
        _ => GoalOption.first5k,
      };

  Widget _firstTimerRow({
    required String distanceKey,
    required IconData icon,
    required Color iconBg,
    required Color iconFg,
    required String label,
    required String sub,

    /// Short text in place of the icon, e.g. "21" (km) for the half.
    String? glyph,
  }) => _Row(
    leading: glyph == null
        ? _iconBox(iconBg, icon, iconFg)
        : Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: iconBg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              glyph,
              style: TextStyle(
                color: iconFg,
                fontSize: 17,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
              ),
            ),
          ),
    label: label,
    sub: sub,
    selected: isFirstTimer && selected == distanceKey,
    badge: _badgeFor(_firstTimerOption(distanceKey)),
    onTap: () => onSelectFirstTimer(distanceKey),
  );

  Widget _upcomingRaceRow() => _Row(
    leading: Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: EC.amberBg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: const Center(
        child: Icon(PhosphorIconsRegular.trophy, color: EC.amber, size: 22),
      ),
    ),
    label: 'Upcoming race',
    sub: 'Train toward a race day with a structured build. Pick your distance.',
    selected: !isFirstTimer && _raceDistanceKeys.contains(selected),
    badge: _badgeFor(GoalOption.upcomingRace),
    onTap: onOpenRaceFunnel,
  );
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final String subtitle;
  const _SectionHeader(this.title, this.subtitle);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title.toUpperCase(),
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: EC.textPrimary,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          subtitle,
          style: const TextStyle(fontSize: 12.5, color: EC.textSecondary),
        ),
      ],
    );
  }
}

class _ComingSoonRow extends StatelessWidget {
  final IconData icon;
  final Color iconBg;
  final Color iconFg;
  final String label;
  final String sub;
  const _ComingSoonRow({
    required this.icon,
    required this.iconBg,
    required this.iconFg,
    required this.label,
    required this.sub,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: GestureDetector(
        onTap: () {
          HapticFeedback.lightImpact();
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                behavior: SnackBarBehavior.floating,
                backgroundColor: EC.surface2,
                content: Text(
                  '“$label” is coming soon — we\'re still building it.',
                  style: const TextStyle(color: EC.textPrimary, fontSize: 13),
                ),
                duration: const Duration(seconds: 2),
              ),
            );
        },
        child: Opacity(
          opacity: 0.5,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
            decoration: BoxDecoration(
              color: EC.surface,
              borderRadius: BorderRadius.circular(ET.cardRadius),
              border: Border.all(color: EC.border, width: ET.borderWidth),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: iconBg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, color: iconFg, size: 20),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: EC.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        sub,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: EC.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: EC.surface2,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: EC.border,
                        width: ET.borderWidth,
                      ),
                    ),
                    child: const Text(
                      'Coming soon',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: EC.muted,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PAGE 3 — EXPERIENCE
// ─────────────────────────────────────────────────────────────────────────────

class OPageExperience extends StatelessWidget {
  final String? selected;
  final String goal;
  final ValueChanged<String> onSelect;
  const OPageExperience({
    super.key,
    required this.selected,
    required this.goal,
    required this.onSelect,
  });

  static const _opts = [
    (
      'just_starting',
      PhosphorIconsRegular.flowerLotus,
      EC.blueBg,
      EC.teal,
      'Just getting started',
      'New to running — building the habit',
    ),
    (
      'early',
      PhosphorIconsRegular.trendUp,
      EC.tealBgAlt,
      EC.teal,
      'Early stages',
      'Running a few months, still finding my feet',
    ),
    (
      'regular',
      PhosphorIconsRegular.personSimpleRun,
      EC.violetBg,
      EC.violet,
      'Regular runner',
      'Out 2–3× a week, comfortable with distance',
    ),
    (
      'seasoned',
      PhosphorIconsRegular.medal,
      EC.orangeBg,
      EC.orange,
      'Seasoned runner',
      'Consistent for years, raced before',
    ),
    (
      'competitive',
      PhosphorIconsRegular.trophy,
      EC.redBg,
      EC.red,
      'Competitive athlete',
      'Structured training, chasing results',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: ET.pagePad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 32),
          const _Label('Your experience'),
          const SizedBox(height: 8),
          _Title(
            isOpenGoal(goal)
                ? "What's your\nrunning experience?"
                : "What's your\n${_goalLabelFor(goal)} experience?",
          ),
          const SizedBox(height: 6),
          const _Sub(
            'Be honest — this sets the right starting intensity for your plan.',
          ),
          const SizedBox(height: 24),
          Expanded(
            child: ListView.separated(
              padding: EdgeInsets.zero,
              itemCount: _opts.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (_, i) {
                final (key, icon, bg, fg, label, sub) = _opts[i];
                return _Row(
                  leading: _iconBox(bg, icon, fg),
                  label: label,
                  sub: sub,
                  selected: selected == key,
                  onTap: () => onSelect(key),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PAGE 4 — BEST TIME
// ─────────────────────────────────────────────────────────────────────────────

class OPageBestTime extends StatefulWidget {
  final String distance;
  final int hours, minutes, seconds;
  final ValueChanged<String> onDistChanged;
  final ValueChanged<int> onHoursChanged;
  final ValueChanged<int> onMinsChanged;
  final ValueChanged<int> onSecsChanged;

  /// Distance chips offered. First-timers only get distances shorter than
  /// their goal (see [firstTimerTimeDistances]).
  final List<String> distances;

  /// First-timer mode: the athlete opened the time wheel from the run-time
  /// question. Shows first-timer copy and a link back to that question.
  final VoidCallback? onNoTime;

  /// General-fitness copy: no race to aim at, and leaving the time alone is a
  /// valid answer (Max starts from a provisional estimate).
  final bool generalFitness;

  /// Run-faster copy: the time is mandatory (every session pace scales from
  /// it). [timeEntered] says whether the athlete has moved a wheel for the
  /// current distance yet; until then a hint asks them to.
  final bool requireTime;
  final bool timeEntered;

  /// Optional extra line under the subtitle (e.g. a re-plan that already has an
  /// earned VDOT).
  final String? note;

  /// Distances that already hold a time below the wheel: greyed out here so
  /// one distance can't be entered twice.
  final Set<String> takenDistances;

  /// Times at other distances, the add link and the gap note.
  final Widget? otherTimes;

  /// Space to leave under the content for the floating Continue button.
  final double bottomInset;

  const OPageBestTime({
    super.key,
    required this.distance,
    required this.hours,
    required this.minutes,
    required this.seconds,
    required this.onDistChanged,
    required this.onHoursChanged,
    required this.onMinsChanged,
    required this.onSecsChanged,
    this.distances = const ['5k', '10k', 'half', 'marathon'],
    this.onNoTime,
    this.generalFitness = false,
    this.requireTime = false,
    this.timeEntered = false,
    this.note,
    this.takenDistances = const {},
    this.otherTimes,
    this.bottomInset = 0,
  });

  @override
  State<OPageBestTime> createState() => _OPageBestTimeState();
}

class _OPageBestTimeState extends State<OPageBestTime> {
  // The wheels are driven by controllers that live as long as the page. A
  // controller re-created in build() only honours `initialItem` the first time,
  // so a later change to the values (a new distance's default time) never
  // reached the drums — the label moved but the wheels stayed put.
  late final FixedExtentScrollController _hoursCtrl;
  late final FixedExtentScrollController _minsCtrl;
  late final FixedExtentScrollController _secsCtrl;

  @override
  void initState() {
    super.initState();
    _hoursCtrl = FixedExtentScrollController(initialItem: widget.hours);
    _minsCtrl = FixedExtentScrollController(initialItem: widget.minutes);
    _secsCtrl = FixedExtentScrollController(initialItem: widget.seconds);
  }

  @override
  void didUpdateWidget(OPageBestTime old) {
    super.didUpdateWidget(old);
    _syncWheel(_hoursCtrl, widget.hours);
    _syncWheel(_minsCtrl, widget.minutes);
    _syncWheel(_secsCtrl, widget.seconds);
  }

  /// Moves a wheel to [item] when the value changed from outside (not from the
  /// athlete scrolling it, which already leaves the wheel on [item]).
  void _syncWheel(FixedExtentScrollController c, int item) {
    if (!c.hasClients || c.selectedItem == item) return;
    c.jumpToItem(item);
  }

  /// A wheel we moved ourselves (see [_syncWheel]) reports the item it landed
  /// on, which equals the value already held by the parent. That is not an
  /// athlete edit and must not reach the parent, or the untouched-placeholder
  /// time would look like a real one.
  void _onWheel(int item, int current, ValueChanged<int> onChanged) {
    if (item == current) return;
    onChanged(item);
  }

  @override
  void dispose() {
    _hoursCtrl.dispose();
    _minsCtrl.dispose();
    _secsCtrl.dispose();
    super.dispose();
  }

  String get _distLabel => switch (widget.distance) {
    '10k' => '10K',
    'half' => 'Half Marathon',
    'marathon' => 'Marathon',
    _ => '5K',
  };

  String _pad(int v) => v.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    // Scrolls under the floating Continue button: the other times and the gap
    // note can run longer than the screen.
    return SingleChildScrollView(
      padding: ET.pagePad.copyWith(bottom: widget.bottomInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 32),
          const _Label('Your fitness'),
          const SizedBox(height: 8),
          if (widget.requireTime) ...[
            const _Title('Your current\nbest time'),
            const SizedBox(height: 6),
            const _Sub(
              'A race or hard effort from the last few months. We scale '
              'your tempo and interval paces from it, so this one is '
              'required.',
            ),
          ] else if (widget.generalFitness) ...[
            const _Title('Got a recent\nrun time?'),
            const SizedBox(height: 6),
            const _Sub(
              'Any distance, run hard or close to it in the last few months. '
              "No time? Leave it — we start conservatively and learn from "
              'your first runs.',
            ),
          ] else if (widget.onNoTime == null) ...[
            const _Title("What's your\ncurrent race time?"),
            const SizedBox(height: 6),
            const _Sub(
              'Use your most recent time, not your goal. We set your paces from where you are today.',
            ),
          ] else ...[
            const _Title('Your recent\nshorter-race time'),
            const SizedBox(height: 6),
            const _Sub(
              'A time from the last few months, run hard or close to it. We set your paces from it.',
            ),
          ],
          if (widget.note != null) ...[
            const SizedBox(height: 8),
            Text(
              widget.note!,
              style: const TextStyle(
                fontSize: 12.5,
                color: EC.teal,
                height: 1.45,
              ),
            ),
          ],
          const SizedBox(height: 20),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: widget.distances.map((d) {
                final lbl = switch (d) {
                  '10k' => '10K',
                  'half' => 'Half',
                  'marathon' => 'Marathon',
                  _ => '5K',
                };
                final sel = widget.distance == d;
                final taken = widget.takenDistances.contains(d);
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Opacity(
                    opacity: taken ? 0.35 : 1,
                    child: _A11yTap(
                      selected: sel,
                      onTap: taken ? null : () => widget.onDistChanged(d),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: sel ? EC.teal : EC.surface,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: sel ? EC.teal : EC.border,
                            width: ET.borderWidth,
                          ),
                        ),
                        child: Text(
                          lbl,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: sel ? EC.black : EC.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 20),
          Center(
            child: RichText(
              text: TextSpan(
                style: const TextStyle(
                  fontSize: 14,
                  color: EC.textSecondary,
                  height: 1.5,
                ),
                children: [
                  const TextSpan(text: 'I can currently run a '),
                  TextSpan(
                    text: _distLabel,
                    style: const TextStyle(
                      color: EC.teal,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const TextSpan(text: ' in '),
                  TextSpan(
                    text:
                        '${_pad(widget.hours)}h ${_pad(widget.minutes)}m ${_pad(widget.seconds)}s',
                    style: const TextStyle(
                      color: EC.textPrimary,
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          _WheelCard(
            columns: [
              _WheelColumn(
                label: 'HH',
                count: 6,
                controller: _hoursCtrl,
                onChanged: (v) =>
                    _onWheel(v, widget.hours, widget.onHoursChanged),
              ),
              _WheelColumn(
                label: 'MM',
                count: 60,
                controller: _minsCtrl,
                onChanged: (v) =>
                    _onWheel(v, widget.minutes, widget.onMinsChanged),
              ),
              _WheelColumn(
                label: 'SS',
                count: 60,
                controller: _secsCtrl,
                onChanged: (v) =>
                    _onWheel(v, widget.seconds, widget.onSecsChanged),
              ),
            ],
          ),
          if (widget.onNoTime != null) ...[
            const SizedBox(height: 12),
            Center(
              child: _TextLink("I don't have a time", onTap: widget.onNoTime!),
            ),
          ],
          if (widget.requireTime && !widget.timeEntered) ...[
            const SizedBox(height: 12),
            const Center(
              child: Text(
                'Scroll the wheels to your time to continue.',
                style: TextStyle(fontSize: 12.5, color: EC.amber),
              ),
            ),
          ],
          ?widget.otherTimes,
        ],
      ),
    );
  }
}

class _TextLink extends StatelessWidget {
  final String text;
  final VoidCallback onTap;
  const _TextLink(this.text, {required this.onTap});

  @override
  Widget build(BuildContext context) {
    return _A11yTap(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        child: Text(
          text,
          style: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: EC.teal,
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// FIRST-TIMER FITNESS — "How long can you run without stopping?"
// Replaces the race-time wheel for "Train for your first …" goals: someone
// who has never run the distance has no time for it.
// ─────────────────────────────────────────────────────────────────────────────

class OPageRunCapability extends StatelessWidget {
  final RunCapability? selected;
  final ValueChanged<RunCapability> onSelect;

  /// Opens the time wheel for a recent shorter-race time.
  final VoidCallback onHaveTime;

  /// Distances that link offers, for its label ("5K or 10K").
  final List<String> timeDistances;

  const OPageRunCapability({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.onHaveTime,
    required this.timeDistances,
  });

  String get _haveTimeLabel {
    final names = [
      for (final d in timeDistances)
        switch (d) {
          '10k' => '10K',
          'half' => 'half',
          'marathon' => 'marathon',
          _ => '5K',
        },
    ];
    final joined = names.length <= 1
        ? names.join()
        : '${names.sublist(0, names.length - 1).join(', ')} or ${names.last}';
    return 'I have a recent $joined time';
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: ET.pagePad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 32),
          const _Label('Your fitness'),
          const SizedBox(height: 8),
          const _Title('How long can you run\nwithout stopping?'),
          const SizedBox(height: 6),
          const _Sub(
            'Right now, at an easy pace. We start gently and adjust your paces from your first runs.',
          ),
          const SizedBox(height: 20),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                for (final c in RunCapability.values) ...[
                  _Row(
                    leading: _iconBox(
                      EC.tealBgAlt,
                      PhosphorIconsRegular.timer,
                      EC.teal,
                    ),
                    label: c.label,
                    sub: c.sub,
                    selected: selected == c,
                    onTap: () => onSelect(c),
                  ),
                  const SizedBox(height: 10),
                ],
                Center(child: _TextLink(_haveTimeLabel, onTap: onHaveTime)),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PAGE 5 — DAYS COUNT
// ─────────────────────────────────────────────────────────────────────────────

class OPageDaysCount extends StatelessWidget {
  final int runsPerWeek;
  final ValueChanged<int> onChanged;
  const OPageDaysCount({
    super.key,
    required this.runsPerWeek,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: ET.pagePad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 32),
          const _Label('Your schedule'),
          const SizedBox(height: 8),
          const _Title('How many days a\nweek can you run?'),
          const SizedBox(height: 6),
          const _Sub(
            'Keep it realistic. We\'ll push you within what you can commit to.',
          ),
          const SizedBox(height: 28),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [3, 4, 5, 6].map((n) {
                final sel = runsPerWeek == n;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _A11yTap(
                    selected: sel,
                    onTap: () {
                      HapticFeedback.lightImpact();
                      onChanged(n);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 16,
                      ),
                      decoration: BoxDecoration(
                        color: sel ? EC.surface2 : EC.surface,
                        borderRadius: BorderRadius.circular(ET.cardRadius),
                        border: Border.all(
                          color: sel ? EC.teal : EC.border,
                          width: sel ? 1.5 : ET.borderWidth,
                        ),
                      ),
                      child: Row(
                        children: [
                          Text(
                            '$n ${n == 1 ? 'Day' : 'Days'}',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: EC.textPrimary,
                            ),
                          ),
                          const Spacer(),
                          if (sel)
                            const Icon(
                              PhosphorIconsFill.checkCircle,
                              size: 20,
                              color: EC.teal,
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PAGE 6 — DAY PICKER
// ─────────────────────────────────────────────────────────────────────────────

class OPageDayPicker extends StatelessWidget {
  final int runsPerWeek;
  final List<int> selectedDays;
  final ValueChanged<List<int>> onChanged;

  static const _days = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  const OPageDayPicker({
    super.key,
    required this.runsPerWeek,
    required this.selectedDays,
    required this.onChanged,
  });

  void _toggle(int idx) {
    final updated = List<int>.from(selectedDays);
    if (updated.contains(idx)) {
      if (updated.length <= 1) return;
      updated.remove(idx);
    } else {
      updated.add(idx);
    }
    updated.sort();
    onChanged(updated);
  }

  @override
  Widget build(BuildContext context) {
    final remaining = runsPerWeek - selectedDays.length;
    return Padding(
      padding: ET.pagePad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 32),
          const _Label('Your days'),
          const SizedBox(height: 8),
          const _Title('Which days\nwork for you?'),
          const SizedBox(height: 6),
          const _Sub(
            'Select every day you\'re free to run. We\'ll pick the best ones.',
          ),
          const SizedBox(height: 8),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: remaining > 0
                ? Text(
                    'Select $remaining more day${remaining == 1 ? '' : 's'} to continue',
                    key: ValueKey(remaining),
                    style: const TextStyle(
                      fontSize: 13,
                      color: EC.teal,
                      fontWeight: FontWeight.w500,
                    ),
                  )
                : remaining < 0
                ? Text(
                    'Deselect ${-remaining} day${-remaining == 1 ? '' : 's'}',
                    key: ValueKey(remaining),
                    style: const TextStyle(fontSize: 13, color: EC.amber),
                  )
                : const Text('', key: ValueKey(0)),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: ListView.separated(
              padding: EdgeInsets.zero,
              itemCount: 7,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, i) {
                final sel = selectedDays.contains(i);
                return _A11yTap(
                  selected: sel,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    _toggle(i);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 15,
                    ),
                    decoration: BoxDecoration(
                      color: sel ? EC.surface2 : EC.surface,
                      borderRadius: BorderRadius.circular(ET.cardRadius),
                      border: Border.all(
                        color: sel ? EC.teal : EC.border,
                        width: sel ? 1.5 : ET.borderWidth,
                      ),
                    ),
                    child: Row(
                      children: [
                        Text(
                          _days[i],
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: EC.textPrimary,
                          ),
                        ),
                        const Spacer(),
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: sel ? EC.teal : Colors.transparent,
                            border: Border.all(
                              color: sel ? EC.teal : EC.border,
                              width: 1.5,
                            ),
                          ),
                          child: sel
                              ? const Icon(
                                  PhosphorIconsRegular.check,
                                  size: 14,
                                  color: EC.black,
                                )
                              : null,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PAGE 7 — LONG RUN DAY
// ─────────────────────────────────────────────────────────────────────────────

class OPageLongRunDay extends StatelessWidget {
  final List<int> availableDays;
  final int? selectedDayIndex;
  final ValueChanged<int> onSelect;

  static const _days = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  const OPageLongRunDay({
    super.key,
    required this.availableDays,
    required this.selectedDayIndex,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: ET.pagePad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 32),
          const _Label('Long run'),
          const SizedBox(height: 8),
          const _Title('Which day for\nyour long run?'),
          const SizedBox(height: 6),
          const _Sub(
            'The long run is the cornerstone of your week. Pick a day when you have the most time.',
          ),
          const SizedBox(height: 28),
          Expanded(
            child: ListView.separated(
              padding: EdgeInsets.zero,
              itemCount: availableDays.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (_, i) {
                final dayIdx = availableDays[i];
                final sel = selectedDayIndex == dayIdx;
                return _A11yTap(
                  selected: sel,
                  onTap: () {
                    HapticFeedback.lightImpact();
                    onSelect(dayIdx);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 16,
                    ),
                    decoration: BoxDecoration(
                      color: sel ? EC.surface2 : EC.surface,
                      borderRadius: BorderRadius.circular(ET.cardRadius),
                      border: Border.all(
                        color: sel ? EC.teal : EC.border,
                        width: sel ? 1.5 : ET.borderWidth,
                      ),
                    ),
                    child: Row(
                      children: [
                        Text(
                          _days[dayIdx],
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            color: EC.textPrimary,
                          ),
                        ),
                        const Spacer(),
                        if (sel)
                          const Icon(
                            PhosphorIconsFill.checkCircle,
                            size: 20,
                            color: EC.teal,
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PAGE 8 — INTENSITY
// ─────────────────────────────────────────────────────────────────────────────

class OPageIntensity extends StatelessWidget {
  final String? selected;
  final ValueChanged<String> onSelect;
  const OPageIntensity({
    super.key,
    required this.selected,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: ET.pagePad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 32),
          const _Label('Training style'),
          const SizedBox(height: 8),
          const _Title('How hard do you\nwant to push?'),
          const SizedBox(height: 6),
          const _Sub(
            'We build your plan around this. You can adjust it anytime.',
          ),
          const SizedBox(height: 28),
          _Row(
            leading: _iconBox(EC.tealBg, PhosphorIconsRegular.smiley, EC.teal),
            label: 'Finish comfortably',
            sub: 'Cross the line feeling strong',
            selected: selected == 'steady',
            onTap: () => onSelect('steady'),
          ),
          const SizedBox(height: 10),
          _Row(
            leading: _iconBox(
              EC.violetBg,
              PhosphorIconsRegular.trendUp,
              EC.violet,
            ),
            label: 'Improve steadily',
            sub: 'Get faster week over week',
            selected: selected == 'structured',
            onTap: () => onSelect('structured'),
          ),
          const SizedBox(height: 10),
          _Row(
            leading: _iconBox(
              EC.orangeBg,
              PhosphorIconsRegular.lightning,
              EC.orange,
            ),
            label: 'Peak performance',
            sub: 'Push limits and hit a PR',
            selected: selected == 'performance',
            onTap: () => onSelect('performance'),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PAGE 9 — PLAN TIMELINE
// ─────────────────────────────────────────────────────────────────────────────

class OPagePlanTimeline extends StatefulWidget {
  final DateTime startDate;
  final int? planWeeks;
  final DateTime? raceDate;
  final ValueChanged<DateTime> onStartChanged;
  final ValueChanged<int> onWeeksChanged;
  final ValueChanged<DateTime> onRaceDate;

  const OPagePlanTimeline({
    super.key,
    required this.startDate,
    required this.planWeeks,
    required this.raceDate,
    required this.onStartChanged,
    required this.onWeeksChanged,
    required this.onRaceDate,
  });

  @override
  State<OPagePlanTimeline> createState() => _OPagePlanTimelineState();
}

class _OPagePlanTimelineState extends State<OPagePlanTimeline> {
  static const _weekOptions = [8, 10, 12];

  String _startLabel(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(d.year, d.month, d.day);
    final diff = target.difference(today).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Tomorrow';
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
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
    return '${days[d.weekday - 1]}, ${d.day} ${months[d.month - 1]}';
  }

  Future<void> _pickRaceDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: now.add(const Duration(days: 84)),
      firstDate: now.add(const Duration(days: 14)),
      lastDate: now.add(const Duration(days: 730)),
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
          colorScheme: const ColorScheme.dark(
            primary: EC.teal,
            onPrimary: EC.black,
            surface: EC.surface,
            onSurface: EC.textPrimary,
          ),
        ),
        child: child!,
      ),
    );
    if (picked != null) widget.onRaceDate(picked);
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));

    return SingleChildScrollView(
      padding: ET.pagePad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 32),
          const _Label('Your timeline'),
          const SizedBox(height: 8),
          const _Title('When do you want\nto start?'),
          const SizedBox(height: 6),
          const _Sub('Pick a start date and how long you want to train.'),
          const SizedBox(height: 24),
          _sectionHead('START DATE'),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: EC.surface,
              borderRadius: BorderRadius.circular(ET.cardRadius),
              border: Border.all(color: EC.teal, width: 1.5),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _startLabel(widget.startDate),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: EC.textPrimary,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    _startChip('Today', today),
                    const SizedBox(width: 8),
                    _startChip('Tomorrow', tomorrow),
                    const SizedBox(width: 8),
                    _A11yTap(
                      label: 'Pick a start date',
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: widget.startDate,
                          firstDate: today,
                          lastDate: today.add(const Duration(days: 60)),
                          builder: (ctx, child) => Theme(
                            data: Theme.of(ctx).copyWith(
                              colorScheme: const ColorScheme.dark(
                                primary: EC.teal,
                                onPrimary: EC.black,
                                surface: EC.surface,
                                onSurface: EC.textPrimary,
                              ),
                            ),
                            child: child!,
                          ),
                        );
                        if (picked != null) widget.onStartChanged(picked);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color:
                              (!_sameDay(widget.startDate, today) &&
                                  !_sameDay(widget.startDate, tomorrow))
                              ? EC.teal
                              : EC.surface2,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          (!_sameDay(widget.startDate, today) &&
                                  !_sameDay(widget.startDate, tomorrow))
                              ? _startLabel(widget.startDate)
                              : 'Custom',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color:
                                (!_sameDay(widget.startDate, today) &&
                                    !_sameDay(widget.startDate, tomorrow))
                                ? EC.black
                                : EC.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          _sectionHead('PLAN LENGTH'),
          const SizedBox(height: 10),
          ..._weekOptions.map((w) {
            final endDate = widget.startDate.add(Duration(days: w * 7));
            const months = [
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
            final endLabel =
                '${endDate.day} ${months[endDate.month - 1]} ${endDate.year}';
            final sel = widget.planWeeks == w && widget.raceDate == null;
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _A11yTap(
                selected: sel,
                onTap: () {
                  HapticFeedback.lightImpact();
                  widget.onWeeksChanged(w);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: sel ? EC.surface2 : EC.surface,
                    borderRadius: BorderRadius.circular(ET.cardRadius),
                    border: Border.all(
                      color: sel ? EC.teal : EC.border,
                      width: sel ? 1.5 : ET.borderWidth,
                    ),
                  ),
                  child: Row(
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$w Weeks',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: EC.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            endLabel,
                            style: const TextStyle(
                              fontSize: 12,
                              color: EC.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                      if (sel)
                        const Icon(
                          PhosphorIconsFill.checkCircle,
                          size: 20,
                          color: EC.teal,
                        ),
                    ],
                  ),
                ),
              ),
            );
          }),
          _A11yTap(
            onTap: () {
              HapticFeedback.lightImpact();
              _pickRaceDate();
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              decoration: BoxDecoration(
                color: widget.raceDate != null ? EC.surface2 : EC.surface,
                borderRadius: BorderRadius.circular(ET.cardRadius),
                border: Border.all(
                  color: widget.raceDate != null ? EC.teal : EC.border,
                  width: widget.raceDate != null ? 1.5 : ET.borderWidth,
                ),
              ),
              child: Row(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'I have a race date',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: EC.textPrimary,
                        ),
                      ),
                      if (widget.raceDate != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          _raceLabel(widget.raceDate!),
                          style: const TextStyle(fontSize: 12, color: EC.teal),
                        ),
                      ] else
                        const Text(
                          'Tap to pick your race date',
                          style: TextStyle(
                            fontSize: 12,
                            color: EC.textSecondary,
                          ),
                        ),
                    ],
                  ),
                  const Spacer(),
                  Icon(
                    widget.raceDate != null
                        ? PhosphorIconsFill.checkCircle
                        : PhosphorIconsRegular.caretRight,
                    size: 20,
                    color: widget.raceDate != null ? EC.teal : EC.muted,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _sectionHead(String t) => Text(
    t,
    style: const TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w700,
      color: EC.muted,
      letterSpacing: 1.2,
    ),
  );

  Widget _startChip(String label, DateTime date) {
    final sel = _sameDay(widget.startDate, date);
    return _A11yTap(
      selected: sel,
      onTap: () => widget.onStartChanged(date),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: sel ? EC.teal : EC.surface2,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: sel ? EC.black : EC.textSecondary,
          ),
        ),
      ),
    );
  }

  bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  String _raceLabel(DateTime d) {
    const months = [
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
    final weeks = d.difference(DateTime.now()).inDays ~/ 7;
    return '${d.day} ${months[d.month - 1]} ${d.year} · $weeks weeks away';
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PAGE 10 — DATE OF BIRTH
// ─────────────────────────────────────────────────────────────────────────────

class OPageDob extends StatefulWidget {
  final DateTime? dob;
  final ValueChanged<DateTime> onChanged;
  const OPageDob({super.key, required this.dob, required this.onChanged});

  @override
  State<OPageDob> createState() => _OPageDobState();
}

class _OPageDobState extends State<OPageDob> {
  final _day = TextEditingController();
  final _month = TextEditingController();
  final _year = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (widget.dob != null) {
      _day.text = widget.dob!.day.toString().padLeft(2, '0');
      _month.text = widget.dob!.month.toString().padLeft(2, '0');
      _year.text = widget.dob!.year.toString();
    }
  }

  @override
  void dispose() {
    _day.dispose();
    _month.dispose();
    _year.dispose();
    super.dispose();
  }

  void _tryParse() {
    final d = int.tryParse(_day.text);
    final m = int.tryParse(_month.text);
    final y = int.tryParse(_year.text);
    if (d != null &&
        m != null &&
        y != null &&
        y > 1900 &&
        y < DateTime.now().year) {
      try {
        widget.onChanged(DateTime(y, m, d));
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: ET.pagePad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 32),
          const _Label('About you'),
          const SizedBox(height: 8),
          const _Title('When were\nyou born?'),
          const SizedBox(height: 6),
          const _Sub(
            'We use your age to personalise recovery, load, and intensity. Nothing else.',
          ),
          const SizedBox(height: 40),
          Stack(
            alignment: Alignment.center,
            children: [
              Text(
                '14 / 08 / 1993',
                style: TextStyle(
                  fontSize: 38,
                  fontWeight: FontWeight.w700,
                  color: EC.muted.withValues(alpha: 0.15),
                  letterSpacing: 2,
                ),
              ),
              Row(
                children: [
                  _dobField('DD', _day, 2),
                  _sep(),
                  _dobField('MM', _month, 2),
                  _sep(),
                  _dobField('YYYY', _year, 4),
                ],
              ),
            ],
          ),
          if (widget.dob != null) ...[
            const SizedBox(height: 16),
            Builder(
              builder: (_) {
                final now = DateTime.now();
                final dob = widget.dob!;
                int age = now.year - dob.year;
                if (now.month < dob.month ||
                    (now.month == dob.month && now.day < dob.day)) {
                  age--;
                }
                return Text(
                  'Age: $age',
                  style: const TextStyle(fontSize: 13, color: EC.teal),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _sep() => const Padding(
    padding: EdgeInsets.symmetric(horizontal: 10),
    child: Text(
      '/',
      style: TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.w200,
        color: EC.muted,
      ),
    ),
  );

  Widget _dobField(String hint, TextEditingController ctrl, int max) =>
      Expanded(
        child: Container(
          height: 60,
          decoration: BoxDecoration(
            color: EC.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: widget.dob != null ? EC.teal : EC.border,
              width: widget.dob != null ? 1.5 : ET.borderWidth,
            ),
          ),
          child: TextField(
            controller: ctrl,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w600,
              color: EC.textPrimary,
            ),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: const TextStyle(
                fontSize: 14,
                color: EC.muted,
                fontWeight: FontWeight.w400,
              ),
              border: InputBorder.none,
              contentPadding: EdgeInsets.zero,
            ),
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(max),
            ],
            onChanged: (_) => _tryParse(),
          ),
        ),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// PAGE 11 — GENDER
// ─────────────────────────────────────────────────────────────────────────────

class OPageGender extends StatelessWidget {
  final String? selected;
  final ValueChanged<String> onSelect;
  const OPageGender({
    super.key,
    required this.selected,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: ET.pagePad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 32),
          const _Label('About you'),
          const SizedBox(height: 8),
          const _Title('How do you\nidentify?'),
          const SizedBox(height: 6),
          const _Sub(
            'Used only to personalise your training load calculations.',
          ),
          const SizedBox(height: 32),
          _Row(
            leading: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: EC.surface2,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Center(
                child: Text(
                  'M',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: EC.teal,
                  ),
                ),
              ),
            ),
            label: 'Male',
            selected: selected == 'male',
            onTap: () => onSelect('male'),
          ),
          const SizedBox(height: 10),
          _Row(
            leading: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: EC.surface2,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Center(
                child: Text(
                  'F',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: EC.violet,
                  ),
                ),
              ),
            ),
            label: 'Female',
            selected: selected == 'female',
            onTap: () => onSelect('female'),
          ),
          const SizedBox(height: 10),
          _Row(
            leading: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: EC.surface2,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Center(
                child: Text(
                  'O',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: EC.textSecondary,
                  ),
                ),
              ),
            ),
            label: 'Prefer not to say',
            selected: selected == 'other',
            onTap: () => onSelect('other'),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PAGE 12 — NAME
// ─────────────────────────────────────────────────────────────────────────────

class OPageName extends StatelessWidget {
  final String firstName;
  final ValueChanged<String> onFirstChanged;

  const OPageName({
    super.key,
    required this.firstName,
    required this.onFirstChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: ET.pagePad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 32),
          const _Label('Almost there'),
          const SizedBox(height: 8),
          const _Title("What should\nMax call you?"),
          const SizedBox(height: 6),
          const _Sub(
            "We'll use your name to make every interaction feel personal.",
          ),
          const SizedBox(height: 40),
          _field('First name', firstName, onFirstChanged, TextInputAction.done),
          const Spacer(),
          if (firstName.trim().isNotEmpty)
            Center(
              child: RichText(
                text: TextSpan(
                  style: const TextStyle(fontSize: 14, color: EC.textSecondary),
                  children: [
                    const TextSpan(text: "We'll call you "),
                    TextSpan(
                      text: firstName.trim(),
                      style: const TextStyle(
                        color: EC.teal,
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _field(
    String hint,
    String value,
    ValueChanged<String> onChanged,
    TextInputAction action,
  ) {
    return Container(
      decoration: BoxDecoration(
        color: EC.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: value.trim().isNotEmpty ? EC.teal : EC.border,
          width: value.trim().isNotEmpty ? 1.5 : ET.borderWidth,
        ),
      ),
      child: TextField(
        textInputAction: action,
        textCapitalization: TextCapitalization.words,
        style: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w500,
          color: EC.textPrimary,
        ),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(fontSize: 15, color: EC.muted),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 18,
            vertical: 16,
          ),
        ),
        onChanged: onChanged,
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PAGE — RACE DAY
// ─────────────────────────────────────────────────────────────────────────────

class OPageRaceDay extends StatelessWidget {
  final DateTime startDate;
  final int planWeeks;
  final int selectedDayIndex;
  final ValueChanged<int> onSelect;

  static const _dayLabels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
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

  const OPageRaceDay({
    super.key,
    required this.startDate,
    required this.planWeeks,
    required this.selectedDayIndex,
    required this.onSelect,
  });

  DateTime get _lastWeekMonday {
    final endOfPlan = startDate.add(Duration(days: planWeeks * 7));
    return endOfPlan.subtract(Duration(days: endOfPlan.weekday - 1));
  }

  @override
  Widget build(BuildContext context) {
    final monday = _lastWeekMonday;
    return Padding(
      padding: ET.pagePad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 32),
          const _Label('Race week'),
          const SizedBox(height: 8),
          const _Title('Which day is\nyour race?'),
          const SizedBox(height: 6),
          const _Sub(
            'Pick the day in your final training week. Sunday is the most common race day.',
          ),
          const SizedBox(height: 24),
          Expanded(
            child: ListView.separated(
              padding: EdgeInsets.zero,
              itemCount: 7,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (_, i) {
                final date = monday.add(Duration(days: i));
                final sel = selectedDayIndex == i;
                final dateLabel = '${date.day} ${_months[date.month - 1]}';
                return _A11yTap(
                  selected: sel,
                  onTap: () {
                    HapticFeedback.lightImpact();
                    onSelect(i);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 15,
                    ),
                    decoration: BoxDecoration(
                      color: sel ? EC.surface2 : EC.surface,
                      borderRadius: BorderRadius.circular(ET.cardRadius),
                      border: Border.all(
                        color: sel ? EC.teal : EC.border,
                        width: sel ? 1.5 : ET.borderWidth,
                      ),
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 36,
                          child: Text(
                            _dayLabels[i],
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: EC.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          dateLabel,
                          style: const TextStyle(
                            fontSize: 13,
                            color: EC.textSecondary,
                          ),
                        ),
                        const Spacer(),
                        if (i == 6)
                          Padding(
                            padding: const EdgeInsets.only(right: 10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: EC.teal.withOpacity(0.12),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text(
                                'Most common',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: EC.teal,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        if (sel)
                          const Icon(
                            PhosphorIconsFill.checkCircle,
                            size: 20,
                            color: EC.teal,
                          )
                        else
                          const SizedBox(width: 20),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PAGE 14 — BUILD PLAN
// ─────────────────────────────────────────────────────────────────────────────

class OPageBuildPlan extends StatefulWidget {
  /// "Building your March Half Marathon plan" — see [buildPlanHeadline].
  final String headline;

  /// The lines to check off, built from the athlete's answers by
  /// [buildPlanSteps]. The last one is the save: it stays active until
  /// [onComplete] resolves.
  final List<String> steps;

  /// Runs the save + materialise + persist. Returns `true` once the plan is
  /// safely stored (in the cloud, or locally when there's no account to sync
  /// to); `false` when only the on-device copy landed and a retry is worth
  /// offering. The parent handles navigation on `true`.
  final Future<bool> Function() onComplete;

  /// "Continue anyway" from the retry state — the local plan is already saved,
  /// so the parent just advances into the app.
  final VoidCallback onContinueAnyway;

  const OPageBuildPlan({
    super.key,
    required this.headline,
    required this.steps,
    required this.onComplete,
    required this.onContinueAnyway,
  });

  @override
  State<OPageBuildPlan> createState() => _OPageBuildPlanState();
}

class _OPageBuildPlanState extends State<OPageBuildPlan> {
  static const _stepGap = Duration(milliseconds: 750);

  /// While the real save runs, the ring creeps from the last step's share
  /// toward (never reaching) this — 100% only once the plan is stored.
  static const _saveCeiling = 0.96;
  Timer? _creepTimer;
  double _creep = 0;

  /// Number of steps checked off. The step at this index is the active one.
  int _done = 0;
  Timer? _timer;

  /// The cloud write failed — show the retry affordance instead of hanging on
  /// the save step.
  bool _failed = false;
  bool _saving = false;

  int get _saveIndex => widget.steps.length - 1;

  @override
  void initState() {
    super.initState();
    // Check off every step before the save one; the save step is checked by
    // the real save finishing, never by a timer.
    _timer = Timer.periodic(_stepGap, (t) {
      if (!mounted) return t.cancel();
      if (_done >= _saveIndex) {
        t.cancel();
        _runSave();
        return;
      }
      setState(() => _done++);
    });
  }

  Future<void> _runSave() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _failed = false;
      _creep = 0;
    });
    _creepTimer?.cancel();
    _creepTimer = Timer.periodic(const Duration(milliseconds: 120), (t) {
      if (!mounted || !_saving) return t.cancel();
      // Eases toward the ceiling: fast at first, slower the longer it takes.
      setState(() => _creep += (1 - _creep) * 0.06);
    });
    bool ok = false;
    try {
      ok = await widget.onComplete();
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    // ok == true means the parent has already navigated away from this screen.
    if (ok) {
      setState(() => _done = widget.steps.length);
      return;
    }
    setState(() {
      _saving = false;
      _failed = true;
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: EC.surface2,
          content: const Text(
            "Couldn't sync your plan — check your connection.",
            style: TextStyle(color: EC.textPrimary),
          ),
          action: SnackBarAction(
            label: 'Retry',
            textColor: EC.teal,
            onPressed: _runSave,
          ),
        ),
      );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _creepTimer?.cancel();
    super.dispose();
  }

  /// 0–1. Each checked step is an equal share; during the save the last share
  /// fills gradually up to [_saveCeiling]; 1.0 only when the save succeeded.
  double get _progress {
    final n = widget.steps.length;
    if (n == 0) return 0;
    if (_done >= n) return 1;
    final base = _done / n;
    if (_done < _saveIndex || !_saving) return base;
    return base + (_saveCeiling - base) * _creep;
  }

  String get _activeLabel {
    if (_failed) return 'Saved on this device';
    if (_done >= widget.steps.length) return 'Your plan is ready';
    return widget.steps[_done.clamp(0, widget.steps.length - 1)];
  }

  @override
  Widget build(BuildContext context) {
    // Shrink the hero gap once the retry block is showing so the extra content
    // still fits on shorter screens.
    final topPad = MediaQuery.of(context).size.height * (_failed ? 0.04 : 0.08);
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    return SingleChildScrollView(
      padding: ET.pagePad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(height: topPad),
          Center(
            child: Text(
              widget.headline,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                color: EC.textPrimary,
                height: 1.2,
                letterSpacing: -0.3,
              ),
            ),
          ),
          const SizedBox(height: 6),
          const Center(
            child: Text(
              'Using everything you told us.',
              style: TextStyle(fontSize: 14, color: EC.textSecondary),
            ),
          ),
          const SizedBox(height: 28),
          Center(
            child: _BuildProgressRing(
              progress: _progress,
              done: _done >= widget.steps.length,
              failed: _failed,
              animate: !reduceMotion,
            ),
          ),
          const SizedBox(height: 18),
          // The step being worked on, under the ring. A live region, so a
          // screen reader hears each step as it starts.
          Center(
            child: Semantics(
              liveRegion: true,
              child: AnimatedSwitcher(
                duration: Duration(milliseconds: reduceMotion ? 0 : 250),
                child: Text(
                  _activeLabel,
                  key: ValueKey(_activeLabel),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  style: const TextStyle(
                    fontSize: 15,
                    height: 1.35,
                    fontWeight: FontWeight.w600,
                    color: EC.textPrimary,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 28),
          for (var i = 0; i < widget.steps.length; i++)
            _BuildStepRow(
              text: widget.steps[i],
              // Future steps keep their space so nothing jumps as they appear.
              visible: i <= _done,
              done: i < _done,
              working: i == _done && !_failed,
            ),
          if (_failed) ...[
            const SizedBox(height: 24),
            Row(
              children: const [
                Icon(
                  PhosphorIconsRegular.cloudSlash,
                  size: 18,
                  color: EC.textSecondary,
                ),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Your plan is saved on this device but we couldn’t '
                    'sync it to the cloud yet.',
                    style: TextStyle(fontSize: 13, color: EC.textSecondary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                onPressed: _saving ? null : _runSave,
                style: ElevatedButton.styleFrom(
                  backgroundColor: EC.teal,
                  foregroundColor: EC.black,
                  disabledBackgroundColor: EC.surface2,
                  disabledForegroundColor: EC.muted,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(ET.radius),
                  ),
                ),
                child: _saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation(EC.black),
                        ),
                      )
                    : const Text(
                        'Try again',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 6),
            TextButton(
              onPressed: _saving ? null : widget.onContinueAnyway,
              child: const Text(
                'Continue anyway',
                style: TextStyle(fontSize: 14, color: EC.textSecondary),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// One line on the build screen: a spinner while it's the active step, a
/// check once it's done.
class _BuildStepRow extends StatelessWidget {
  final String text;
  final bool visible, done, working;

  const _BuildStepRow({
    required this.text,
    required this.visible,
    required this.done,
    required this.working,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedSlide(
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOut,
      offset: visible ? Offset.zero : const Offset(0, 0.3),
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 350),
        opacity: visible ? 1.0 : 0.0,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: done ? EC.teal : EC.surface2,
                  border: Border.all(
                    color: done ? EC.teal : EC.teal.withOpacity(0.5),
                    width: 1.5,
                  ),
                ),
                child: done
                    ? const Icon(
                        PhosphorIconsRegular.check,
                        size: 13,
                        color: EC.black,
                      )
                    : working
                    ? const Padding(
                        padding: EdgeInsets.all(5),
                        child: CircularProgressIndicator(
                          strokeWidth: 1.5,
                          valueColor: AlwaysStoppedAnimation(EC.teal),
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    text,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.35,
                      color: done ? EC.textPrimary : EC.textSecondary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PAGE — WEEKLY MILEAGE
// ─────────────────────────────────────────────────────────────────────────────

class OPageWeeklyMileage extends StatefulWidget {
  final double weeklyKm;
  final String? goalRace;
  final int runsPerWeek; // ← NEW: used to gate slider bounds
  final ValueChanged<double> onChanged;

  const OPageWeeklyMileage({
    super.key,
    required this.weeklyKm,
    required this.onChanged,
    required this.runsPerWeek, // ← NEW: required
    this.goalRace,
  });

  @override
  State<OPageWeeklyMileage> createState() => _OPageWeeklyMileageState();
}

class _OPageWeeklyMileageState extends State<OPageWeeklyMileage> {
  late TextEditingController _ctrl;
  static const double _step = 5;

  /// Get range from ArchetypeTable based on race + days.
  WeeklyKmRange get _range => WeeklyKmRange.forRaceAndDays(
    race: widget.goalRace ?? '10k',
    days: widget.runsPerWeek,
  );

  @override
  void initState() {
    super.initState();
    // Prefill with default from table if user hasn't set a value yet.
    final initial = widget.weeklyKm > 0 ? widget.weeklyKm : _range.defaultKm;
    _ctrl = TextEditingController(text: initial.round().toString());
    if (widget.weeklyKm == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.onChanged(initial);
      });
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _increment() {
    final next = (widget.weeklyKm + _step).clamp(_range.min, _range.max);
    _update(next);
  }

  void _decrement() {
    final next = (widget.weeklyKm - _step).clamp(_range.min, _range.max);
    _update(next);
  }

  void _update(double value) {
    HapticFeedback.selectionClick();
    widget.onChanged(value);
    _ctrl.text = value.round().toString();
    _ctrl.selection = TextSelection.collapsed(offset: _ctrl.text.length);
  }

  void _onTyped(String raw) {
    final parsed = double.tryParse(raw);
    if (parsed != null && parsed >= _range.min && parsed <= _range.max) {
      widget.onChanged(parsed);
    }
  }

  String _hint(double km) {
    if (km < _range.min) {
      final raceName = switch (widget.goalRace) {
        '10k' => '10K',
        'half_marathon' => 'half marathon',
        'marathon' => 'marathon',
        _ => '5K',
      };
      return 'Below the recommended base for a $raceName with ${widget.runsPerWeek} days';
    }
    if (km > _range.max * 0.9)
      return 'High volume — we\'ll manage load carefully';
    if (km <= 25) return 'Just getting started — we\'ll build you up gradually';
    if (km <= 40) return 'Building a base — good foundation to work from';
    if (km <= 60) return 'Solid volume — we can push with real structure';
    return 'High mileage — we\'ll train you seriously';
  }

  bool get _isBelowMin => widget.weeklyKm > 0 && widget.weeklyKm < _range.min;

  @override
  Widget build(BuildContext context) {
    final km = widget.weeklyKm;
    final hasValue = km > 0;
    final belowMin = _isBelowMin;

    return Padding(
      padding: ET.pagePad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 32),
          const _Label('Training volume'),
          const SizedBox(height: 8),
          const _Title('How far do you\nrun each week?'),
          const SizedBox(height: 6),
          const _Sub(
            'Average over the last 2–4 weeks. Be honest — not your best week.',
          ),
          const SizedBox(height: 8),
          // Range hint
          Text(
            '${_range.min.round()}–${_range.max.round()} km for ${widget.runsPerWeek} days',
            style: const TextStyle(fontSize: 12, color: EC.muted),
          ),
          const SizedBox(height: 32),
          Row(
            children: [
              _StepButton(
                icon: PhosphorIconsRegular.minus,
                onTap: km > _range.min ? _decrement : null,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Container(
                  height: 80,
                  decoration: BoxDecoration(
                    color: EC.surface,
                    borderRadius: BorderRadius.circular(ET.cardRadius),
                    border: Border.all(
                      color: belowMin
                          ? EC.amber
                          : hasValue
                          ? EC.teal
                          : EC.border,
                      width: hasValue ? 1.5 : ET.borderWidth,
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      IntrinsicWidth(
                        child: TextField(
                          controller: _ctrl,
                          keyboardType: TextInputType.number,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 40,
                            fontWeight: FontWeight.w700,
                            color: EC.textPrimary,
                            letterSpacing: -1,
                          ),
                          decoration: const InputDecoration(
                            hintText: '0',
                            hintStyle: TextStyle(
                              fontSize: 40,
                              fontWeight: FontWeight.w700,
                              color: EC.muted,
                            ),
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.zero,
                            isDense: true,
                          ),
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(3),
                          ],
                          onChanged: _onTyped,
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'km',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w500,
                            color: EC.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 16),
              _StepButton(
                icon: PhosphorIconsRegular.plus,
                onTap: km < _range.max ? _increment : null,
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Center(
            child: Text(
              'per week',
              style: TextStyle(fontSize: 12, color: EC.muted),
            ),
          ),
          const SizedBox(height: 32),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: hasValue
                ? Container(
                    key: ValueKey(_hint(km)),
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      color: belowMin
                          ? EC.amber.withOpacity(0.07)
                          : EC.teal.withOpacity(0.07),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: belowMin
                            ? EC.amber.withOpacity(0.3)
                            : EC.teal.withOpacity(0.2),
                        width: ET.borderWidth,
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          belowMin
                              ? PhosphorIconsRegular.warning
                              : PhosphorIconsRegular.lightning,
                          size: 16,
                          color: belowMin ? EC.amber : EC.teal,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _hint(km),
                            style: TextStyle(
                              fontSize: 13,
                              color: belowMin ? EC.amber : EC.teal,
                              height: 1.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                : const SizedBox(key: ValueKey('empty')),
          ),
        ],
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;

  const _StepButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return _A11yTap(
      label: icon == PhosphorIconsRegular.minus ? 'Decrease' : 'Increase',
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: enabled ? EC.surface2 : EC.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: enabled ? EC.border : EC.surface,
            width: ET.borderWidth,
          ),
        ),
        child: Icon(icon, size: 24, color: enabled ? EC.textPrimary : EC.muted),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// RACE TIME PROJECTION ENGINE
// ─────────────────────────────────────────────────────────────────────────────

class _RaceProjection {
  final int currentTimeSec;
  final double paceDistanceKm;
  final int planWeeks;
  final String experienceLevel;

  static const _distances = {
    '5k': 5.0,
    '10k': 10.0,
    'half_marathon': 21.0975,
    'marathon': 42.195,
  };

  const _RaceProjection({
    required this.currentTimeSec,
    required this.paceDistanceKm,
    required this.planWeeks,
    required this.experienceLevel,
  });

  /// Riegel race equivalence.
  double _riegel(double fromSec, double fromKm, double toKm) =>
      fromSec * pow(toKm / fromKm, 1.06);

  bool get _hasTime => currentTimeSec > 0 && paceDistanceKm > 0;

  /// VDOT of the time the athlete gave (or the provisional placeholder).
  double get _startVdot =>
      (vdotRawFromPerformance(
                timeSeconds: currentTimeSec.toDouble(),
                distanceKm: paceDistanceKm,
              ) ??
              40)
          .clamp(30.0, 85.0);

  /// Where the plan is expected to take that VDOT: the experience-scaled gain
  /// for a 12-week block, stretched or shortened to the plan's length.
  double get projectedVdot {
    // Same table the plan-start "ambitious target" warning uses.
    final gainPer12 = kVdotGainPer12Weeks[experienceLevel] ?? 2.0;
    return (_startVdot + gainPer12 * planWeeks / 12).clamp(30.0, 85.0);
  }

  /// The time at the intake distance after the plan, from the projected VDOT.
  double get _projectedAtIntakeSec =>
      secondsForVdot(projectedVdot, paceDistanceKm).toDouble();

  int currentSec(String distKey) {
    if (!_hasTime) return 0;
    return _riegel(
      currentTimeSec.toDouble(),
      paceDistanceKm,
      _distances[distKey]!,
    ).round();
  }

  /// Projected finish at [distKey]: the projected intake-distance time carried
  /// to that distance with Riegel.
  int projectedSec(String distKey) {
    if (!_hasTime) return 0;
    return _riegel(
      _projectedAtIntakeSec,
      paceDistanceKm,
      _distances[distKey]!,
    ).round();
  }

  /// Negative when the plan is expected to make the athlete faster.
  int deltaSec(String distKey) =>
      _hasTime ? projectedSec(distKey) - currentSec(distKey) : 0;
}

// ─────────────────────────────────────────────────────────────────────────────
// PAGE 15 — WELCOME
// ─────────────────────────────────────────────────────────────────────────────

class OPageWelcome extends StatelessWidget {
  final String firstName;
  final String goal;
  final int vdot;
  final int planWeeks;
  final String experienceLevel;
  final int currentTimeSec;

  /// True when [currentTimeSec] is only the distance's placeholder (the
  /// athlete never entered a time) — the summary says so.
  final bool timeIsEstimate;
  final double paceDistanceKm;
  final int runsPerWeek;
  final double baselineWeeklyKm;
  final DateTime? raceDate;
  final VoidCallback onContinue;

  /// "Train for your first …" goal. The summary leads with finishing the
  /// distance instead of a projected time — a first-timer has no real time to
  /// project from, and the plan's finish target is completion.
  final bool isFirstTimer;

  /// First-timer's fitness answer for the summary, e.g. "Runs 10–20 min
  /// nonstop" or "From your 28:30 5K".
  final String? fitnessSummary;

  /// General fitness plan: no race, so no projected finish, no race-time
  /// projections and no race date — the summary leads with the training goal.
  final bool isGeneralFitness;

  /// Open-ended goal (General fitness, Run faster, Intro to running): its own
  /// head and "locked in" line, no projected finish, no race projections and
  /// no race date. [isGeneralFitness] alone implies [OpenGoal.fitness].
  final OpenGoal? openGoal;

  OpenGoal? get _openGoal =>
      openGoal ?? (isGeneralFitness ? OpenGoal.fitness : null);

  /// First run only: a last chance to enter a referral code before the app
  /// opens. Null hides the link (re-plans, or once a code has been applied).
  final VoidCallback? onHaveReferralCode;

  static const _distanceKeys = ['5k', '10k', 'half_marathon', 'marathon'];
  static const _distanceLabels = ['5K', '10K', 'Half', 'Marathon'];
  static const _distanceColors = [EC.teal, EC.violet, EC.orange, EC.red];

  const OPageWelcome({
    super.key,
    required this.firstName,
    required this.goal,
    required this.vdot,
    required this.planWeeks,
    required this.experienceLevel,
    required this.currentTimeSec,
    this.timeIsEstimate = false,
    required this.paceDistanceKm,
    required this.runsPerWeek,
    required this.baselineWeeklyKm,
    required this.raceDate,
    required this.onContinue,
    this.isFirstTimer = false,
    this.fitnessSummary,
    this.isGeneralFitness = false,
    this.openGoal,
    this.onHaveReferralCode,
  });

  String get _goalLabel => switch (goal) {
    '10k' => '10K',
    'half_marathon' => 'Half Marathon',
    'marathon' => 'Marathon',
    _ => '5K',
  };

  String get _goalDistKey => switch (goal) {
    '10k' => '10k',
    'half_marathon' => 'half_marathon',
    'marathon' => 'marathon',
    _ => '5k',
  };

  String _fmt(int totalSec) {
    if (totalSec <= 0) return '--:--';
    if (totalSec >= 3600) {
      final h = totalSec ~/ 3600;
      final m = (totalSec % 3600) ~/ 60;
      final s = totalSec % 60;
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    final m = totalSec ~/ 60;
    final s = totalSec % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  String _fmtDelta(int deltaSec) {
    final abs = deltaSec.abs();
    final sign = deltaSec < 0 ? '-' : '+';
    if (abs >= 3600) {
      final h = abs ~/ 3600;
      final m = (abs % 3600) ~/ 60;
      return '$sign${h}h ${m}m';
    }
    final m = abs ~/ 60;
    final s = abs % 60;
    if (m == 0) return '$sign${s}s';
    if (s == 0) return '$sign${m}m';
    return '$sign${m}m ${s}s';
  }

  Widget _infoChip(IconData icon, String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: EC.surface2,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: EC.border, width: ET.borderWidth),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: EC.textSecondary),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: EC.textPrimary,
            ),
          ),
        ),
      ],
    ),
  );

  List<Widget> _firstTimerHead() => [
    const Text(
      'YOUR GOAL',
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: EC.muted,
        letterSpacing: 1.1,
      ),
    ),
    const SizedBox(height: 12),
    Text(
      'Finish your\nfirst $_goalLabel',
      style: const TextStyle(
        fontSize: 30,
        fontWeight: FontWeight.w800,
        color: EC.teal,
        height: 1.1,
        letterSpacing: -0.8,
      ),
    ),
    if (fitnessSummary != null) ...[
      const SizedBox(height: 10),
      Text(
        'Starting point · $fitnessSummary',
        style: const TextStyle(fontSize: 13, color: EC.textSecondary),
      ),
    ],
  ];

  List<Widget> _openGoalHead(OpenGoal g) => [
    const Text(
      'YOUR GOAL',
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: EC.muted,
        letterSpacing: 1.1,
      ),
    ),
    const SizedBox(height: 12),
    Text(
      g.welcomeTitle,
      style: const TextStyle(
        fontSize: 30,
        fontWeight: FontWeight.w800,
        color: EC.teal,
        height: 1.1,
        letterSpacing: -0.8,
      ),
    ),
    const SizedBox(height: 10),
    Text(
      g.welcomeSub,
      style: const TextStyle(fontSize: 13, color: EC.textSecondary),
    ),
  ];

  Widget _distChip(String label, Color color, String time) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: color.withOpacity(0.10),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            time,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: EC.textPrimary,
            ),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final proj = _RaceProjection(
      currentTimeSec: currentTimeSec,
      paceDistanceKm: paceDistanceKm,
      planWeeks: planWeeks,
      experienceLevel: experienceLevel,
    );

    final goalCurrent = proj.currentSec(_goalDistKey);
    final goalProjected = proj.projectedSec(_goalDistKey);
    final goalDelta = proj.deltaSec(_goalDistKey);

    final vg = VolumeGuidance.resolve(
      goal: goal,
      experienceBridged: experienceLevel,
      baselineWeeklyKm: baselineWeeklyKm,
      selectedRuns: runsPerWeek,
    );

    return SingleChildScrollView(
      padding: ET.pagePad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 48),
          RichText(
            text: TextSpan(
              style: const TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w700,
                color: EC.textPrimary,
                height: 1.2,
                letterSpacing: -0.5,
              ),
              children: [
                const TextSpan(text: "Welcome,\n"),
                TextSpan(
                  text: '$firstName.',
                  style: const TextStyle(color: EC.teal),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            _openGoal?.lockedInLine ??
                "Your $_goalLabel plan is locked in.\nMax is ready when you are.",
            style: const TextStyle(
              fontSize: 15,
              color: EC.textSecondary,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 28),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: EC.surface,
              borderRadius: BorderRadius.circular(ET.cardRadius),
              border: Border.all(color: EC.teal.withOpacity(0.4), width: 1.5),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_openGoal != null)
                  ..._openGoalHead(_openGoal!)
                else if (isFirstTimer)
                  ..._firstTimerHead()
                else ...[
                  Row(
                    children: [
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: EC.teal.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            _goalLabel,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: EC.teal,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Flexible(
                        child: Text(
                          'PROJECTED FINISH',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: EC.muted,
                            letterSpacing: 1.1,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    _fmt(goalProjected),
                    style: const TextStyle(
                      fontSize: 40,
                      fontWeight: FontWeight.w800,
                      color: EC.teal,
                      height: 1.0,
                      letterSpacing: -1,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          timeIsEstimate
                              ? 'from ~${_fmt(goalCurrent)} today (estimate)'
                              : 'from ${_fmt(goalCurrent)} today',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            color: EC.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: EC.teal.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          _fmtDelta(goalDelta),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: EC.teal,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                const Divider(color: EC.border, height: 1),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (raceDate != null)
                      _infoChip(
                        PhosphorIconsRegular.calendarBlank,
                        _dLabel(raceDate!),
                      ),
                    _infoChip(
                      PhosphorIconsRegular.calendar,
                      '$planWeeks weeks',
                    ),
                    // Intro to running is time based: sessions, not km.
                    if (isIntroGoal(goal))
                      _infoChip(
                        PhosphorIconsRegular.personSimpleWalk,
                        '$runsPerWeek walk/runs a week',
                      )
                    else ...[
                      _infoChip(
                        PhosphorIconsRegular.personSimpleRun,
                        '$runsPerWeek runs/week',
                      ),
                      _infoChip(
                        PhosphorIconsRegular.path,
                        '~${vg.loKm}–${vg.hiKm} km/wk',
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          // Other-distance projections need a real starting time; a
          // first-timer's is only an estimate, so the card is left out. A
          // General-fitness plan has no race to project at all.
          if (!isFirstTimer && _openGoal == null) ...[
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: EC.surface,
                borderRadius: BorderRadius.circular(ET.cardRadius),
                border: Border.all(color: EC.border, width: ET.borderWidth),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'ALSO WITHIN REACH',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: EC.muted,
                      letterSpacing: 1.1,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var i = 0; i < _distanceKeys.length; i++)
                        if (_distanceKeys[i] != _goalDistKey)
                          _distChip(
                            _distanceLabels[i],
                            _distanceColors[i],
                            _fmt(proj.projectedSec(_distanceKeys[i])),
                          ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Projected after consistent plan completion — vDOT $vdot, '
                    'Riegel race equivalence.',
                    style: const TextStyle(
                      fontSize: 11,
                      color: EC.muted,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 32),
          SizedBox(
            width: double.infinity,
            height: 56,
            child: ElevatedButton(
              onPressed: onContinue,
              style: ElevatedButton.styleFrom(
                backgroundColor: EC.teal,
                foregroundColor: EC.black,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(ET.radius),
                ),
              ),
              child: const Text(
                "Let's get to work",
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ),
          if (onHaveReferralCode != null) ...[
            const SizedBox(height: 8),
            Center(
              child: TextButton(
                key: const Key('welcome-referral-link'),
                onPressed: onHaveReferralCode,
                style: TextButton.styleFrom(foregroundColor: EC.teal),
                child: const Text(
                  'Have a referral code?',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
// NEW RACE-FIRST FUNNEL PAGES
// ═════════════════════════════════════════════════════════════════════════════

const _months3 = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];
const _wkd3 = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String _dLabel(DateTime d) =>
    '${_wkd3[d.weekday - 1]} ${d.day} ${_months3[d.month - 1]}';

String _fmtHMS(int s) {
  if (s <= 0) return '--:--';
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  final mm = m.toString().padLeft(2, '0');
  final ss = sec.toString().padLeft(2, '0');
  return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
}

String _goalLabelFor(String goal) => switch (goal) {
  '10k' => '10K',
  'half_marathon' => 'Half Marathon',
  'marathon' => 'Marathon',
  _ => '5K',
};

// ── Data holders shared with OnboardingScreen ────────────────────────────────

class PlanStartOption {
  final DateTime startDate;
  final int weeks;
  final bool isToday;
  const PlanStartOption({
    required this.startDate,
    required this.weeks,
    required this.isToday,
  });
}

enum TargetTimeMode { beat, finish }

// ─────────────────────────────────────────────────────────────────────────────
// RACE DETAILS — first question of the "Upcoming race" funnel
// ─────────────────────────────────────────────────────────────────────────────

/// Distance, race date and an optional name. The athlete states their race;
/// the app no longer browses or guesses from a race list (the old picker's
/// presets carried guessed dates, and one label per event put half-marathon
/// runners on marathon plans). Date limits come from [earliestRaceDate] /
/// [latestRaceDate], so every date on offer gives a real plan.
class OPageRaceDetails extends StatefulWidget {
  /// Race-distance key, or null until picked.
  final String? distance;
  final DateTime? raceDate;

  /// What the athlete typed; null/blank means "use the default name".
  final String? raceName;

  /// Shown under the date when a distance change cleared an earlier date.
  final String? dateNotice;

  final ValueChanged<String> onDistance;
  final ValueChanged<DateTime> onDate;
  final ValueChanged<String> onName;

  /// "Today" for the date window; injectable for tests.
  final DateTime? today;

  const OPageRaceDetails({
    super.key,
    required this.distance,
    required this.raceDate,
    required this.raceName,
    required this.onDistance,
    required this.onDate,
    required this.onName,
    this.dateNotice,
    this.today,
  });

  @override
  State<OPageRaceDetails> createState() => _OPageRaceDetailsState();
}

class _OPageRaceDetailsState extends State<OPageRaceDetails> {
  late final TextEditingController _nameCtrl = TextEditingController(
    text: widget.raceName ?? '',
  );

  DateTime get _today {
    final n = widget.today ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  @override
  void didUpdateWidget(OPageRaceDetails old) {
    super.didUpdateWidget(old);
    // Only sync from outside (e.g. a re-plan prefill), never mid-typing.
    final incoming = widget.raceName ?? '';
    if (incoming != _nameCtrl.text && incoming != (old.raceName ?? '')) {
      _nameCtrl.text = incoming;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final goal = widget.distance;
    if (goal == null) return;
    final first = earliestRaceDate(goal, _today);
    final last = latestRaceDate(_today);
    final current = widget.raceDate;
    final initial = current != null && raceDateInWindow(goal, current, _today)
        ? current
        : first;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
      helpText: 'RACE DATE',
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
          colorScheme: const ColorScheme.dark(
            primary: EC.teal,
            onPrimary: EC.black,
            surface: EC.surface,
            onSurface: EC.textPrimary,
          ),
        ),
        child: child!,
      ),
    );
    if (picked != null) widget.onDate(picked);
  }

  String _fmtDate(DateTime d) =>
      '${_wkd3[d.weekday - 1]} ${d.day} ${_months3[d.month - 1]} ${d.year}';

  Widget _fieldLabel(String t) => Text(
    t,
    style: const TextStyle(
      color: EC.muted,
      fontSize: 11,
      fontWeight: FontWeight.w700,
      letterSpacing: 1,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final goal = widget.distance;
    final date = widget.raceDate;
    final hintName = goal != null && date != null
        ? defaultRaceName(goal, date)
        : 'e.g. Bengaluru Marathon';

    return ListView(
      padding: ET.pagePad,
      children: [
        const SizedBox(height: 32),
        const _Label('Your race'),
        const SizedBox(height: 8),
        const _Title('Tell us about\nyour race'),
        const SizedBox(height: 6),
        const _Sub(
          'We build the whole plan around your race day, so pick the distance '
          "you're running and the date.",
        ),
        const SizedBox(height: 24),

        // ── Distance ──────────────────────────────────────────────────────
        _fieldLabel('DISTANCE'),
        const SizedBox(height: 10),
        Row(
          children: [
            for (final d in kRaceDistances) ...[
              Expanded(
                child: _DistanceChip(
                  label: switch (d) {
                    'half_marathon' => 'Half',
                    _ => raceDistanceLabel(d),
                  },
                  selected: goal == d,
                  onTap: () => widget.onDistance(d),
                ),
              ),
              if (d != kRaceDistances.last) const SizedBox(width: 8),
            ],
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'Different distance? Pick the closest one.',
          style: TextStyle(color: EC.muted, fontSize: 12),
        ),
        const SizedBox(height: 22),

        // ── Date ──────────────────────────────────────────────────────────
        _fieldLabel('RACE DATE'),
        const SizedBox(height: 10),
        _A11yTap(
          onTap: goal == null
              ? null
              : () {
                  HapticFeedback.selectionClick();
                  _pickDate();
                },
          child: Opacity(
            opacity: goal == null ? 0.5 : 1,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
              decoration: BoxDecoration(
                color: EC.surface,
                borderRadius: BorderRadius.circular(ET.cardRadius),
                border: Border.all(
                  color: date != null ? EC.teal : EC.border,
                  width: date != null ? 1.5 : ET.borderWidth,
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    PhosphorIconsRegular.calendar,
                    color: EC.teal,
                    size: 17,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      date != null
                          ? _fmtDate(date)
                          : goal == null
                          ? 'Pick a distance first'
                          : 'Pick a date',
                      style: TextStyle(
                        color: date != null ? EC.textPrimary : EC.muted,
                        fontSize: 14,
                        fontWeight: date != null
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (widget.dateNotice != null)
          Text(
            widget.dateNotice!,
            style: const TextStyle(color: EC.amber, fontSize: 12, height: 1.4),
          )
        else if (date != null)
          Text(
            raceDateSummary(date, _today),
            style: const TextStyle(
              color: EC.teal,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              height: 1.4,
            ),
          )
        else if (goal != null)
          Text(
            'From ${_fmtDate(earliestRaceDate(goal, _today))} to '
            '${_fmtDate(latestRaceDate(_today))}. Not sure of the exact '
            'date? Pick your best guess. You can change it later.',
            style: const TextStyle(
              color: EC.textSecondary,
              fontSize: 12,
              height: 1.4,
            ),
          ),
        const SizedBox(height: 6),
        const Text(
          "Racing more than 20 weeks from now? Set it up closer to the time "
          "and we'll build the full block then.",
          style: TextStyle(color: EC.muted, fontSize: 11.5, height: 1.4),
        ),
        const SizedBox(height: 22),

        // ── Name (optional) ───────────────────────────────────────────────
        _fieldLabel('RACE NAME (OPTIONAL)'),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(
            color: EC.surface,
            borderRadius: BorderRadius.circular(ET.cardRadius),
            border: Border.all(color: EC.border, width: ET.borderWidth),
          ),
          child: TextField(
            controller: _nameCtrl,
            textCapitalization: TextCapitalization.words,
            maxLength: 60,
            style: const TextStyle(color: EC.textPrimary, fontSize: 14),
            onChanged: widget.onName,
            decoration: InputDecoration(
              hintText: hintName,
              hintStyle: const TextStyle(color: EC.muted, fontSize: 14),
              border: InputBorder.none,
              counterText: '',
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 14,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (goal != null && date != null)
          Text(
            'Leave it blank and we\'ll call it "$hintName".',
            style: const TextStyle(color: EC.muted, fontSize: 12),
          ),
        const SizedBox(height: 32),
      ],
    );
  }
}

class _DistanceChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _DistanceChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return _A11yTap(
      selected: selected,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(vertical: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? EC.teal : EC.surface,
          borderRadius: BorderRadius.circular(ET.cardRadius),
          border: Border.all(
            color: selected ? EC.teal : EC.border,
            width: ET.borderWidth,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: selected ? EC.black : EC.textSecondary,
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PAST-MONTH VOLUME
// ─────────────────────────────────────────────────────────────────────────────

/// Weekly-volume intake. Replaces the old "past month" total — clean, rounded
/// km/week tiers, each mapping straight to a baseline weekly km (no ÷4.3
/// month-to-week conversion anywhere downstream).
class OPageWeeklyVolume extends StatelessWidget {
  final String? selectedKey;
  final void Function(String tierKey, double baselineWeeklyKm) onSelect;

  /// Tiers above this baseline are hidden (first-time runners are capped at
  /// [firstTimerMaxBaselineKm]). Null shows every tier.
  final double? maxBaselineKm;

  /// Tiers below this baseline are hidden (half marathon 15, marathon 25).
  final double minBaselineKm;

  /// Race distance this page is asked for; drives the coaching note.
  final String? goal;

  /// Lowest weekly baseline (km) a runner may start a [goal] plan from.
  /// 5K and 10K allow 0; the longer races need an existing running base.
  static double minBaselineFor(String? goal) => switch (goal) {
    'half_marathon' => 15,
    'marathon' => 25,
    _ => 0,
  };

  /// The tier whose baseline is nearest [km] (the lower one on a tie), kept
  /// inside the tiers this athlete is offered — as (key, baselineKm).
  static (String, double) tierForKm(
    double km, {
    double minBaselineKm = 0,
    double? maxBaselineKm,
  }) {
    final offered = [
      for (final t in tiers)
        if (t.$4 >= minBaselineKm &&
            (maxBaselineKm == null || t.$4 <= maxBaselineKm))
          t,
    ];
    var best = offered.first;
    for (final t in offered) {
      if ((t.$4 - km).abs() < (best.$4 - km).abs()) best = t;
    }
    return (best.$1, best.$4);
  }

  /// The lowest tier offered for [goal] as (key, baselineKm).
  static (String, double) lowestTierFor(String? goal) {
    final min = minBaselineFor(goal);
    final t = tiers.firstWhere((t) => t.$4 >= min);
    return (t.$1, t.$4);
  }

  /// Highest weekly-volume tier offered to a first-time runner.
  static const double firstTimerMaxBaselineKm = 25;

  const OPageWeeklyVolume({
    super.key,
    required this.selectedKey,
    required this.onSelect,
    this.maxBaselineKm,
    this.minBaselineKm = 0,
    this.goal,
    this.recentWeeklyKm,
  });

  /// Re-plan only: weekly km measured from the athlete's recent runs; the
  /// matching tier is pre-selected and this says where it came from.
  final double? recentWeeklyKm;

  List<(String, String, String, double)> get _visibleTiers => [
    for (final t in tiers)
      if (t.$4 >= minBaselineKm &&
          (maxBaselineKm == null || t.$4 <= maxBaselineKm!))
        t,
  ];

  // (tierKey, range label, weekly persona, baseline weekly km)
  static const tiers = <(String, String, String, double)>[
    ('none', '0 km/week', "I haven't been running", 0),
    ('low', '10–20 km/week', 'A few runs here and there', 15),
    ('moderate', '20–35 km/week', 'Consistent weekly runner', 25),
    ('base', '35–50 km/week', 'Solid training base', 40),
    ('high', '50–70 km/week', 'High mileage training', 60),
    ('veryHigh', '70+ km/week', 'Very high volume', 75),
  ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: ET.pagePad,
      child: _PageBody(
        children: [
          const SizedBox(height: 32),
          const _Label('Recent training'),
          const SizedBox(height: 8),
          const _Title('How much do you run\nin a typical week?'),
          const SizedBox(height: 6),
          const _Sub(
            'This helps us start your plan at the right level for you.',
          ),
          if (recentWeeklyKm != null) ...[
            const SizedBox(height: 14),
            _GuidanceNote(
              icon: PhosphorIconsRegular.chartLineUp,
              tone: EC.teal,
              text:
                  'From your last $kRecentVolumeWeeks weeks: '
                  '~${recentWeeklyKm!.round()} km/week. Change it if that '
                  'does not look right.',
            ),
          ],
          const SizedBox(height: 24),
          Expanded(
            child: ListView.separated(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: _visibleTiers.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (_, i) {
                final (key, label, persona, km) = _visibleTiers[i];
                final sel = selectedKey == key;
                return _A11yTap(
                  selected: sel,
                  onTap: () {
                    HapticFeedback.lightImpact();
                    onSelect(key, km);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 170),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 15,
                    ),
                    decoration: BoxDecoration(
                      color: sel ? EC.surface2 : EC.surface,
                      borderRadius: BorderRadius.circular(ET.cardRadius),
                      border: Border.all(
                        color: sel ? EC.teal : EC.border,
                        width: sel ? 1.5 : ET.borderWidth,
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                label,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: EC.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                persona,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: EC.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        if (sel)
                          const Icon(
                            PhosphorIconsFill.checkCircle,
                            size: 20,
                            color: EC.teal,
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          if (goal == 'half_marathon' || goal == 'marathon')
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    PhosphorIconsRegular.info,
                    size: 16,
                    color: EC.textSecondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      goal == 'marathon'
                          ? 'A running base of at least 25 km/week ensures '
                                'you can safely build up to 42.2 km without '
                                'injury.'
                          : 'A running base of at least 15 km/week ensures '
                                'you can safely build up to 21.1 km without '
                                'injury.',
                      style: const TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: EC.textSecondary,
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
}

// ─────────────────────────────────────────────────────────────────────────────
// RACE GOAL
// ─────────────────────────────────────────────────────────────────────────────

class OPageRaceGoal extends StatelessWidget {
  final String? selected;
  final String goal;
  final ValueChanged<String> onSelect;
  const OPageRaceGoal({
    super.key,
    required this.selected,
    required this.goal,
    required this.onSelect,
  });

  static const _opts = [
    (
      'pr',
      PhosphorIconsRegular.trendUp,
      EC.redBg,
      EC.red,
      'Set a PR',
      'Beat a time I\'ve already run',
    ),
    (
      'target_time',
      PhosphorIconsRegular.timer,
      EC.orangeBg,
      EC.orange,
      'Run a specific time',
      'I have a finish time in mind',
    ),
    (
      'finish',
      PhosphorIconsRegular.flag,
      EC.tealBg,
      EC.teal,
      'Just complete it',
      'Cross the line feeling strong',
    ),
    (
      'enjoy',
      PhosphorIconsRegular.confetti,
      EC.violetBg,
      EC.violet,
      'Enjoy the experience',
      'Have fun, no pressure on the clock',
    ),
    (
      'undecided',
      PhosphorIconsRegular.question,
      EC.blueBg,
      EC.teal,
      'Not sure yet',
      'Decide as training goes on',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: ET.pagePad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 32),
          _Label('Your ${_goalLabelFor(goal)} goal'),
          const SizedBox(height: 8),
          const _Title("What do you want\nfrom race day?"),
          const SizedBox(height: 6),
          const _Sub('This shapes how hard the plan pushes you.'),
          const SizedBox(height: 24),
          Expanded(
            child: ListView.separated(
              padding: EdgeInsets.zero,
              itemCount: _opts.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (_, i) {
                final (key, icon, bg, fg, label, sub) = _opts[i];
                return _Row(
                  leading: _iconBox(bg, icon, fg),
                  label: label,
                  sub: sub,
                  selected: selected == key,
                  onTap: () => onSelect(key),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// TARGET TIME  (shown only for pr / target_time)
// ─────────────────────────────────────────────────────────────────────────────

class OPageTargetTime extends StatefulWidget {
  final TargetTimeMode mode;
  final String goal;
  final int? seconds;
  final ValueChanged<int> onChanged;

  const OPageTargetTime({
    super.key,
    required this.mode,
    required this.goal,
    required this.seconds,
    required this.onChanged,
  });

  @override
  State<OPageTargetTime> createState() => _OPageTargetTimeState();
}

class _OPageTargetTimeState extends State<OPageTargetTime> {
  // Long-lived wheel controllers (see _OPageBestTimeState): a controller made
  // in build() only honours initialItem once, so when the value shown here
  // changes from outside — e.g. the goal flips between "time to beat" and
  // "target finish" — the wheels would stay on the old time.
  late final FixedExtentScrollController _hCtrl;
  late final FixedExtentScrollController _mCtrl;
  late final FixedExtentScrollController _sCtrl;

  int get _h => (widget.seconds ?? 0) ~/ 3600;
  int get _m => ((widget.seconds ?? 0) % 3600) ~/ 60;
  int get _s => (widget.seconds ?? 0) % 60;

  @override
  void initState() {
    super.initState();
    _hCtrl = FixedExtentScrollController(initialItem: _h);
    _mCtrl = FixedExtentScrollController(initialItem: _m);
    _sCtrl = FixedExtentScrollController(initialItem: _s);
  }

  @override
  void didUpdateWidget(OPageTargetTime old) {
    super.didUpdateWidget(old);
    _syncWheel(_hCtrl, _h);
    _syncWheel(_mCtrl, _m);
    _syncWheel(_sCtrl, _s);
  }

  void _syncWheel(FixedExtentScrollController c, int item) {
    if (!c.hasClients || c.selectedItem == item) return;
    c.jumpToItem(item);
  }

  @override
  void dispose() {
    _hCtrl.dispose();
    _mCtrl.dispose();
    _sCtrl.dispose();
    super.dispose();
  }

  /// A wheel we moved ourselves reports the item it landed on, which equals
  /// the value the parent already holds — that is not an athlete edit.
  void _emit({int? h, int? m, int? s}) {
    final nh = h ?? _h, nm = m ?? _m, ns = s ?? _s;
    if (h != null && h == _h) return;
    if (m != null && m == _m) return;
    if (s != null && s == _s) return;
    widget.onChanged(nh * 3600 + nm * 60 + ns);
  }

  @override
  Widget build(BuildContext context) {
    final mode = widget.mode;
    final goal = widget.goal;
    final seconds = widget.seconds;
    final title = mode == TargetTimeMode.beat
        ? 'What time do you\nwant to beat?'
        : "What's your target\nfinish time?";
    final sub = mode == TargetTimeMode.beat
        ? 'Your current best for the ${_goalLabelFor(goal)} — the plan will aim to take you under it.'
        : 'Your goal ${_goalLabelFor(goal)} time. Be ambitious but realistic.';

    return Padding(
      padding: ET.pagePad,
      child: _PageBody(
        children: [
          const SizedBox(height: 32),
          _Label(mode == TargetTimeMode.beat ? 'Time to beat' : 'Target time'),
          const SizedBox(height: 8),
          _Title(title),
          const SizedBox(height: 6),
          _Sub(sub),
          const SizedBox(height: 16),
          Center(
            child: Text(
              _fmtHMS(seconds ?? 0),
              style: const TextStyle(
                color: EC.teal,
                fontSize: 30,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 12),
          _WheelCard(
            columns: [
              _WheelColumn(
                label: 'HH',
                count: 8,
                controller: _hCtrl,
                onChanged: (v) => _emit(h: v),
              ),
              _WheelColumn(
                label: 'MM',
                count: 60,
                controller: _mCtrl,
                onChanged: (v) => _emit(m: v),
              ),
              _WheelColumn(
                label: 'SS',
                count: 60,
                controller: _sCtrl,
                onChanged: (v) => _emit(s: v),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// SHARED H:M:S WHEEL CARD
// ─────────────────────────────────────────────────────────────────────────────

/// One column of an H:M:S wheel: a label and a [CupertinoPicker] of zero-padded
/// numbers driven by a caller-owned [controller].
class _WheelColumn {
  final String label;
  final int count;
  final FixedExtentScrollController controller;
  final ValueChanged<int> onChanged;
  const _WheelColumn({
    required this.label,
    required this.count,
    required this.controller,
    required this.onChanged,
  });
}

/// A single compact card holding the wheels side by side, split by hairline
/// dividers, with one selection band running across all of them. ~170 px tall
/// with a 40 px item extent, so the centred value is flanked by a faint value
/// above and below rather than a tall stack of harsh rectangles.
class _WheelCard extends StatelessWidget {
  static const double height = 170;
  static const double itemExtent = 40;
  final List<_WheelColumn> columns;
  const _WheelCard({required this.columns});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height + 28,
      decoration: BoxDecoration(
        color: EC.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: EC.border, width: ET.borderWidth),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          SizedBox(
            height: 28,
            child: Row(
              children: [
                for (final c in columns)
                  Expanded(
                    child: Center(
                      child: Text(
                        c.label,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: EC.muted,
                          letterSpacing: 1,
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
                // One selection band across every wheel.
                Center(
                  child: Container(
                    height: itemExtent,
                    margin: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: EC.teal.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (var i = 0; i < columns.length; i++) ...[
                      if (i > 0)
                        Container(
                          width: ET.borderWidth,
                          margin: const EdgeInsets.symmetric(vertical: 18),
                          color: EC.border,
                        ),
                      Expanded(child: _picker(columns[i])),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _picker(_WheelColumn c) => CupertinoPicker(
    scrollController: c.controller,
    itemExtent: itemExtent,
    onSelectedItemChanged: c.onChanged,
    selectionOverlay: const SizedBox.shrink(),
    backgroundColor: Colors.transparent,
    children: List.generate(
      c.count,
      (i) => Center(
        child: Text(
          i.toString().padLeft(2, '0'),
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w500,
            color: EC.textPrimary,
          ),
        ),
      ),
    ),
  );
}

// ─────────────────────────────────────────────────────────────────────────────
// RUNS PER WEEK  (coach recommendation + segmented picker)
// ─────────────────────────────────────────────────────────────────────────────

class OPageRunsPerWeek extends StatelessWidget {
  final int runsPerWeek;
  final double baselineWeeklyKm;
  final String goal;
  final String experienceBridged;
  final bool isFirstTimer;
  final ValueChanged<int> onChanged;

  const OPageRunsPerWeek({
    super.key,
    required this.runsPerWeek,
    required this.baselineWeeklyKm,
    required this.goal,
    required this.experienceBridged,
    this.isFirstTimer = false,
    this.previousRunsPerWeek,
    required this.onChanged,
  });

  /// Re-plan only: the last plan's runs per week. Caps how far the
  /// recommendation climbs and is shown next to it.
  final int? previousRunsPerWeek;

  /// How this recommendation compares with the last plan's frequency.
  static String lastPlanLine({
    required int previous,
    required int recommended,
  }) => previous == recommended
      ? 'Same as your last plan: $previous days.'
      : 'Last plan: $previous days · Now recommended: $recommended.';

  /// Why the recommended frequency suits this goal. First-timers get their
  /// own line whatever the distance: adaptation, not performance.
  static String rationaleFor(
    String goal,
    int days, {
    bool isFirstTimer = false,
  }) {
    if (isFirstTimer) {
      return '$days days gives your body time to adapt between runs — the '
          'safest way to build up to your first race.';
    }
    return switch (goal) {
      'fitness' =>
        '$days days keeps you consistent without making every day a training '
            'day — fitness comes from steady, repeatable weeks.',
      'run_faster' =>
        '$days days fits your speed sessions with easy runs between them, so '
            'you arrive fresh for the hard days.',
      'marathon' =>
        '$days days leaves room for a weekly long run and enough easy '
            'mileage, with recovery days to absorb it.',
      'half_marathon' =>
        '$days days fits a long run and a quality session each week without '
            'overloading your legs.',
      '10k' =>
        '$days days builds your aerobic base and speed while keeping rest '
            'days to recover.',
      _ =>
        '$days days is enough to build fitness steadily, with rest between '
            'runs so you improve without burning out.',
    };
  }

  /// What the recommendation is based on — the athlete's own weekly volume
  /// when we have it, so the number never feels arbitrary. Off-recommendation
  /// it keeps the coach's pick visible.
  static String basisFor({
    required double baselineWeeklyKm,
    required bool useMiles,
    required int recommended,
    required bool isRecommended,
  }) {
    if (baselineWeeklyKm <= 0) {
      return isRecommended
          ? 'Based on your goal and experience — a gentle place to start.'
          : 'We recommend $recommended days for your goal and experience.';
    }
    final base =
        '~${UnitUtils.displayDistance(baselineWeeklyKm, useMiles).round()} '
        '${UnitUtils.unitLabel(useMiles)} a week';
    return isRecommended
        ? 'Based on your $base now, $recommended days steps you up gently.'
        : 'We recommend $recommended days for your $base.';
  }

  /// Coaching feedback for the frequency the athlete has currently picked.
  static String feedbackFor({
    required int selected,
    required int recommended,
    required String goal,
    bool isFirstTimer = false,
  }) {
    if (selected == recommended) {
      return rationaleFor(goal, selected, isFirstTimer: isFirstTimer);
    }
    if (selected < recommended) {
      return selected <= 3
          ? '$selected days works, but each run gets longer to reach the same '
                'weekly volume — recovery between sessions matters more.'
          : '$selected days means slightly longer individual runs than the '
                'recommended $recommended.';
    }
    return '$selected days spreads the load, but leaves less recovery time. '
        'We will ramp you into it gradually.';
  }

  @override
  Widget build(BuildContext context) {
    final g = VolumeGuidance.resolve(
      goal: goal,
      experienceBridged: experienceBridged,
      baselineWeeklyKm: baselineWeeklyKm,
      selectedRuns: runsPerWeek,
      isFirstTimer: isFirstTimer,
      previousRuns: previousRunsPerWeek,
    );
    final rec = g.recommendedRuns;
    final isRecommended = runsPerWeek == rec;
    final options = [for (var d = kMinRunsPerWeek; d <= g.maxRuns; d++) d];

    return ValueListenableBuilder<bool>(
      valueListenable: UnitUtils.useMilesNotifier,
      builder: (context, useMiles, _) {
        final unit = UnitUtils.unitLabel(useMiles);
        final lo = UnitUtils.displayDistance(
          g.loKm.toDouble(),
          useMiles,
        ).round();
        final hi = UnitUtils.displayDistance(
          g.hiKm.toDouble(),
          useMiles,
        ).round();

        return SingleChildScrollView(
          padding: ET.pagePad,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 32),
              const _Label('Your week'),
              const SizedBox(height: 8),
              const _Title('How often do you\nwant to run?'),
              const SizedBox(height: 6),
              const _Sub(
                'We recommend what balances progress and recovery for your '
                'goal.',
              ),
              const SizedBox(height: 26),

              // ── Hero: the coach's recommendation ──────────────────────────
              // Follows the selected day count; the recommendation stays
              // visible (badge when selected, "Use N" shortcut when not).
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: EC.teal.withOpacity(isRecommended ? 0.14 : 0.06),
                  borderRadius: BorderRadius.circular(ET.cardRadius),
                  border: Border.all(
                    color: isRecommended ? EC.teal : EC.border,
                    width: isRecommended ? 1.5 : ET.borderWidth,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: isRecommended
                            ? EC.teal.withOpacity(0.22)
                            : EC.border,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isRecommended
                                ? PhosphorIconsFill.star
                                : PhosphorIconsRegular.slidersHorizontal,
                            size: 13,
                            color: isRecommended ? EC.teal : EC.textSecondary,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              isRecommended ? 'RECOMMENDED' : 'YOUR PICK',
                              style: TextStyle(
                                color: isRecommended
                                    ? EC.teal
                                    : EC.textSecondary,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.9,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '$runsPerWeek days per week',
                      style: const TextStyle(
                        color: EC.textPrimary,
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      feedbackFor(
                        selected: runsPerWeek,
                        recommended: rec,
                        goal: goal,
                        isFirstTimer: isFirstTimer,
                      ),
                      style: const TextStyle(
                        color: EC.textSecondary,
                        fontSize: 13,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(
                            PhosphorIconsRegular.info,
                            size: 14,
                            color: isRecommended ? EC.teal : EC.muted,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            basisFor(
                              baselineWeeklyKm: baselineWeeklyKm,
                              useMiles: useMiles,
                              recommended: rec,
                              isRecommended: isRecommended,
                            ),
                            style: TextStyle(
                              color: isRecommended ? EC.teal : EC.muted,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (previousRunsPerWeek != null) ...[
                      const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 1),
                            child: Icon(
                              PhosphorIconsRegular.clockCounterClockwise,
                              size: 14,
                              color: EC.muted,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              lastPlanLine(
                                previous: previousRunsPerWeek!,
                                recommended: rec,
                              ),
                              style: const TextStyle(
                                color: EC.muted,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),

              // ── Manual adjustment ─────────────────────────────────────────
              const SizedBox(height: 22),
              const Text(
                'OR CHOOSE WHAT FITS YOUR WEEK',
                style: TextStyle(
                  color: EC.muted,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: EC.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: EC.border, width: ET.borderWidth),
                ),
                child: Row(
                  children: [
                    for (final d in options)
                      Expanded(
                        child: _A11yTap(
                          selected: d == runsPerWeek,
                          label: '$d runs a week',
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            onChanged(d);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            height: 42,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: d == runsPerWeek
                                  ? EC.teal
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '$d',
                              style: TextStyle(
                                color: d == runsPerWeek
                                    ? EC.white
                                    : (d == rec ? EC.teal : EC.textSecondary),
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const Padding(
                padding: EdgeInsets.only(left: 4, top: 8),
                child: Text(
                  'days per week',
                  style: TextStyle(color: EC.muted, fontSize: 11),
                ),
              ),
              if (g.maxRuns < kMaxRunsPerWeek) ...[
                const SizedBox(height: 12),
                _GuidanceNote(
                  icon: PhosphorIconsRegular.shield,
                  tone: EC.textSecondary,
                  text:
                      'Capped at ${g.maxRuns} days for now — that is what your '
                      'current ${UnitUtils.displayDistance(baselineWeeklyKm, useMiles).round()} '
                      '$unit a week safely supports. It opens up as you build.',
                ),
              ],

              const SizedBox(height: 24),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: EC.surface,
                  borderRadius: BorderRadius.circular(ET.cardRadius),
                  border: Border.all(color: EC.border, width: ET.borderWidth),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'YOUR PLAN AT A GLANCE',
                      style: TextStyle(
                        color: EC.muted,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 14),
                    _planRow(
                      PhosphorIconsRegular.path,
                      'Weekly distance',
                      '$lo–$hi $unit',
                    ),
                    const SizedBox(height: 10),
                    _planRow(
                      PhosphorIconsRegular.calendar,
                      'Runs per week',
                      '$runsPerWeek',
                    ),
                    const SizedBox(height: 10),
                    _planRow(
                      PhosphorIconsRegular.lightning,
                      'Session mix',
                      // Week 1 / Base structure: 1 quality, 1 long, rest easy —
                      // keeps the 80/20 aerobic ratio at every frequency.
                      '1 quality · 1 long · ${(runsPerWeek - 2).clamp(0, 7)} easy',
                    ),
                  ],
                ),
              ),

              if (g.isStretch) ...[
                const SizedBox(height: 14),
                _GuidanceNote(
                  icon: PhosphorIconsRegular.trendUp,
                  tone: EC.amber,
                  text:
                      'That is a big step up from your recent '
                      '${UnitUtils.displayDistance(baselineWeeklyKm, useMiles).round()} '
                      '$unit a week. We will ramp you into it gradually.',
                ),
              ],
              const SizedBox(height: 32),
            ],
          ),
        );
      },
    );
  }

  Widget _planRow(IconData icon, String label, String value) => Row(
    children: [
      Icon(icon, size: 16, color: EC.teal),
      const SizedBox(width: 10),
      Flexible(
        child: Text(
          label,
          style: const TextStyle(color: EC.textSecondary, fontSize: 13),
        ),
      ),
      const Spacer(),
      Flexible(
        child: Text(
          value,
          textAlign: TextAlign.right,
          style: const TextStyle(
            color: EC.textPrimary,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ],
  );
}

/// Small inline note used for the safety cap and the stretch warning.
class _GuidanceNote extends StatelessWidget {
  final IconData icon;
  final Color tone;
  final String text;

  const _GuidanceNote({
    required this.icon,
    required this.tone,
    required this.text,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 15, color: tone),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: tone, fontSize: 12, height: 1.45),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PLAN START
// ─────────────────────────────────────────────────────────────────────────────

/// Amber short-plan warning: a title, the reason, and the recommended minimum.
class _PlanWarningCard extends StatelessWidget {
  final PlanLengthWarning warning;
  const _PlanWarningCard(this.warning);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: EC.amber.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(ET.cardRadius),
        border: Border.all(color: EC.amber.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(PhosphorIconsRegular.warning, size: 16, color: EC.amber),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  warning.title,
                  style: const TextStyle(
                    color: EC.amber,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  warning.body,
                  style: const TextStyle(
                    color: EC.amber,
                    fontSize: 12.5,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class OPagePlanStart extends StatelessWidget {
  final List<PlanStartOption> options;
  final DateTime? selectedStart;

  /// When set, an option is only selected if its length matches too (needed
  /// when several options share a start date, e.g. 16/18/20-week marathons).
  final int? selectedWeeks;
  final ValueChanged<PlanStartOption> onSelect;
  final PlanRunway runway;
  final String goal;

  /// The race this plan is actually being built for — shown so the athlete
  /// can confirm the right race carried through before picking a start date.
  final String? raceName;
  final DateTime? raceDate;

  /// Warnings the host computes from answers this page doesn't see (e.g. an
  /// over-ambitious target time). Shown after the page's own runway/block
  /// warning.
  final List<PlanLengthWarning> extraWarnings;

  const OPagePlanStart({
    super.key,
    required this.options,
    required this.selectedStart,
    this.selectedWeeks,
    required this.onSelect,
    required this.runway,
    required this.goal,
    this.raceName,
    this.raceDate,
    this.extraWarnings = const [],
  });

  /// General fitness, Run faster or Intro to running: no race runway, the
  /// options are block lengths, all starting today.
  OpenGoal? get _openGoal => openGoalFor(goal);

  bool get _isFitness => _openGoal != null;

  /// One component, three verdicts — see PlanRunway.
  String get _subtitle => _openGoal?.planStartSubtitle ?? _raceSubtitle;

  String get _raceSubtitle => switch (runway.regime) {
    RunwayRegime.short =>
      // A close race can leave only the "Start today" option, so not "both".
      'Your plan lands on race day. With ${runway.weeksAvailable} weeks we '
          'will compress the build.',
    RunwayRegime.matched =>
      'You have the runway to do this properly. Starting sooner gives the '
          'plan more room.',
    RunwayRegime.surplus =>
      'You have more time than a ${PlanRunway.labelFor(goal)} build needs, so '
          'we will open with a base phase rather than make you wait.',
  };

  /// Short-plan warnings, explained, shown before the reveal and plan build.
  /// Race goals: the runway. Open goals: the picked block length.
  List<PlanLengthWarning> get warnings => [
    ?(_isFitness
        ? openBlockWarning(_openGoal!, selectedWeeks)
        : raceRunwayWarning(runway, goal)),
    ...extraWarnings,
  ];

  @override
  Widget build(BuildContext context) {
    final warnings = this.warnings;

    return SingleChildScrollView(
      padding: ET.pagePad,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 32),
          _Label(_isFitness ? 'Plan length' : 'Start date'),
          const SizedBox(height: 8),
          _Title(
            _isFitness
                ? 'How long do you\nwant to train?'
                : 'When do you want\nto start?',
          ),
          const SizedBox(height: 6),
          _Sub(_subtitle),
          if (raceDate != null) ...[
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: EC.surface,
                borderRadius: BorderRadius.circular(ET.cardRadius),
                border: Border.all(color: EC.border, width: ET.borderWidth),
              ),
              child: Row(
                children: [
                  const Icon(
                    PhosphorIconsRegular.trophy,
                    size: 16,
                    color: EC.teal,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          raceName ?? 'Your race',
                          style: const TextStyle(
                            color: EC.textPrimary,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${_dLabel(raceDate!)} ${raceDate!.year}',
                          style: const TextStyle(
                            color: EC.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 28),
          ...options.map((o) {
            final sel =
                selectedStart != null &&
                selectedStart!.year == o.startDate.year &&
                selectedStart!.month == o.startDate.month &&
                selectedStart!.day == o.startDate.day &&
                (selectedWeeks == null || selectedWeeks == o.weeks);
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _A11yTap(
                selected: sel,
                onTap: () {
                  HapticFeedback.lightImpact();
                  onSelect(o);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 170),
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: sel ? EC.surface2 : EC.surface,
                    borderRadius: BorderRadius.circular(ET.cardRadius),
                    border: Border.all(
                      color: sel ? EC.teal : EC.border,
                      width: sel ? 1.5 : ET.borderWidth,
                    ),
                  ),
                  child: Row(
                    children: [
                      // Expanded so a long verdict line ("Recommended: ends
                      // with 30 minutes of running") wraps instead of pushing
                      // the weeks chip off a small phone.
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              o.isToday
                                  ? 'Start today'
                                  : 'Start ${_wkd3[o.startDate.weekday - 1]}',
                              style: const TextStyle(
                                color: EC.textPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${_dLabel(o.startDate)} ${o.startDate.year}',
                              style: const TextStyle(
                                color: EC.textSecondary,
                                fontSize: 12.5,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              _openGoal?.lengthVerdict(o.weeks) ??
                                  runway.verdict,
                              style: TextStyle(
                                color:
                                    (_isFitness
                                        ? o.weeks == _openGoal!.recommendedWeeks
                                        : runway.regime == RunwayRegime.matched)
                                    ? EC.teal
                                    : EC.muted,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: sel ? EC.teal.withOpacity(0.15) : EC.surface2,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '${o.weeks} wk',
                          style: TextStyle(
                            color: sel ? EC.teal : EC.textSecondary,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),

          for (final w in warnings) ...[
            const SizedBox(height: 8),
            _PlanWarningCard(w),
          ],
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}

/// The build screen's hero: a ring that fills as steps check off, with the
/// percentage counting up in the middle. Reaches 100% only once the plan is
/// actually saved, and stays on 100% when done.
class _BuildProgressRing extends StatelessWidget {
  final double progress;
  final bool done;
  final bool failed;
  final bool animate;

  const _BuildProgressRing({
    required this.progress,
    required this.done,
    required this.failed,
    required this.animate,
  });

  static const double _size = 168;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: progress.clamp(0.0, 1.0)),
      duration: Duration(milliseconds: animate ? 600 : 0),
      curve: Curves.easeOutCubic,
      builder: (context, value, _) {
        final pct = (value * 100).round();
        return Semantics(
          label: 'Building your plan',
          value: '$pct percent',
          excludeSemantics: true,
          child: SizedBox(
            key: const Key('build-plan-ring'),
            width: _size,
            height: _size,
            child: CustomPaint(
              painter: _RingPainter(value: value, failed: failed),
              // Ends on 100% (no check mark), per the design.
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        '$pct',
                        style: const TextStyle(
                          fontSize: 46,
                          fontWeight: FontWeight.w800,
                          color: EC.textPrimary,
                          letterSpacing: -1.5,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const Text(
                        '%',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: EC.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _RingPainter extends CustomPainter {
  final double value;
  final bool failed;
  const _RingPainter({required this.value, required this.failed});

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 10.0;
    final rect = Offset.zero & size;
    final arcRect = rect.deflate(stroke / 2);
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = EC.surface2;
    canvas.drawArc(arcRect, 0, 6.283185307179586, false, track);
    if (value <= 0) return;
    final sweep = 6.283185307179586 * value;
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..shader = failed
          ? null
          : SweepGradient(
              startAngle: -1.5707963267948966,
              endAngle: -1.5707963267948966 + 6.283185307179586,
              colors: const [EC.violet, EC.teal, EC.teal],
              stops: const [0.0, 0.6, 1.0],
              transform: const GradientRotation(-1.5707963267948966),
            ).createShader(rect);
    if (failed) arc.color = EC.amber;
    canvas.drawArc(arcRect, -1.5707963267948966, sweep, false, arc);
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.value != value || old.failed != failed;
}

/// Answer rows, chips and steppers: a real button for screen readers
/// (announced with its text and whether it's picked), at least 44px tall.
class _A11yTap extends StatelessWidget {
  final VoidCallback? onTap;
  final Widget child;
  final bool? selected;
  final String? label;
  final HitTestBehavior? behavior;

  const _A11yTap({
    this.onTap,
    required this.child,
    this.selected,
    this.label,
    this.behavior,
  });

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Semantics(
        button: true,
        enabled: onTap != null,
        selected: selected,
        label: label,
        child: GestureDetector(
          behavior: behavior ?? HitTestBehavior.opaque,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: child,
          ),
        ),
      ),
    );
  }
}
