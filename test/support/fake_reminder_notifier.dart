import 'package:run_app/services/run_reminder_service.dart';

/// Stands in for the phone's notification system.
class FakeReminderNotifier implements ReminderNotifier {
  bool allow = true;
  final scheduled = <int, RunReminder>{};
  void Function(String? payload)? _onTap;

  void tap([String? payload]) => _onTap?.call(payload);

  @override
  Future<void> init(void Function(String? payload) onTap) async {
    _onTap = onTap;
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
