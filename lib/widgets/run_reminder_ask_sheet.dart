// lib/widgets/run_reminder_ask_sheet.dart
//
// The one-time "want a nudge on run days?" ask. The phone's own permission
// prompt only appears after "Turn on reminders", so a "Not now" never uses it up.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../services/analytics_service.dart';
import '../services/run_reminder_service.dart';
import '../theme/app_colors.dart';
import 'glass_surface.dart';

/// Shows the ask and, on yes, turns reminders on. Never shows again: swiping
/// the sheet away counts as "Not now".
Future<void> askForRunReminders(BuildContext context) async {
  final reminders = RunReminderService.instance;
  final time = await reminders.reminderTime();
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  await reminders.markAsked();
  if (!context.mounted) return;

  final accepted =
      await showGlassBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        builder: (_) => _RunReminderAskSheet(time: time),
      ) ??
      false;
  unawaited(Analytics.runReminderAsked(accepted: accepted));
  if (!accepted || await reminders.enable()) return;

  messenger.showSnackBar(
    const SnackBar(
      content: Text(
        'Notifications are off for Endura. Allow them, then turn on Run '
        'reminders in Settings.',
      ),
      action: SnackBarAction(label: 'Open settings', onPressed: openAppSettings),
      // A SnackBar with an action stays up until dismissed by default.
      persist: false,
      duration: Duration(seconds: 6),
    ),
  );
}

class _RunReminderAskSheet extends StatelessWidget {
  final TimeOfDay time;

  const _RunReminderAskSheet({required this.time});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SingleChildScrollView(
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ExcludeSemantics(
                child: Center(
                  child: ShaderMask(
                    shaderCallback: (rect) => c.heroGradient.createShader(rect),
                    child: const Icon(
                      PhosphorIconsFill.bellRinging,
                      size: 44,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Want a nudge on run days?',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                "We'll remind you at ${time.format(context)} on the days you "
                'have a run. You can change the time or turn it off in '
                'Settings.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  height: 1.5,
                  color: c.textSecondary,
                ),
              ),
              const SizedBox(height: 24),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: c.heroGradient,
                  borderRadius: BorderRadius.circular(28),
                ),
                child: TextButton(
                  key: const Key('reminder-ask-accept'),
                  onPressed: () => Navigator.pop(context, true),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(52),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text(
                    'Turn on reminders',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                key: const Key('reminder-ask-decline'),
                onPressed: () => Navigator.pop(context, false),
                style: TextButton.styleFrom(
                  foregroundColor: c.textSecondary,
                  minimumSize: const Size.fromHeight(48),
                ),
                child: const Text('Not now', style: TextStyle(fontSize: 15)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
