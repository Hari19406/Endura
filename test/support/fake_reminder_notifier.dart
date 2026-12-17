import 'package:flutter/foundation.dart';
import 'package:run_app/services/run_reminder_service.dart';

/// Stands in for the phone's notification system.
class FakeReminderNotifier implements ReminderNotifier {
  bool allow = true;
  final scheduled = <int, RunReminder>{};
  VoidCallback? _onTap;

  void tap() => _onTap?.call();

  @override
  Future<bool> init(VoidCallback onTap) async {
    _onTap = onTap;
    return false;
  }

  @override
  Future<bool> requestPermission() async => allow;

  @override
  Future<bool> isAllowed() async => allow;

  @override
  Future<void> schedule(int id, RunReminder reminder) async =>
      scheduled[id] = reminder;

  @override
  Future<void> cancel(int id) async => scheduled.remove(id);
}
