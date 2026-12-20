// lib/screens/settings_screen.dart

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/database_service.dart';
import '../services/cloud_sync_service.dart';
import '../services/run_photo_service.dart';
import '../services/push_notification_service.dart';
import '../services/consistency_service.dart';
import '../services/run_reminder_service.dart';
import 'package:permission_handler/permission_handler.dart';
import '../services/training_days_service.dart';
import '../services/profile_service.dart';
import '../services/theme_service.dart';
import '../theme/app_colors.dart';
import '../utils/unit_utils.dart';
import '../widgets/ambient_scaffold.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../main.dart';
import '../services/ble_heart_rate_service.dart';
import '../services/ble_cadence_service.dart';
import '../services/health_bridge_service.dart';
import '../services/health_import_service.dart';
import '../services/athlete_physiology.dart';
import 'device_pairing_screen.dart';
import 'feedback_screen.dart';
import 'blocked_accounts_screen.dart';
import 'watch_import_screen.dart';
import 'invite_friends_screen.dart';
import 'paywall_screen.dart';
import '../services/referral_service.dart';
import '../services/revenue_cat_service.dart';
import '../services/analytics_service.dart';
import '../services/screen_awake.dart';
import '../utils/temperature_unit.dart';
import '../utils/legal_links.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:url_launcher/url_launcher.dart';

/// Result of the max-HR dialog: [bpm] null means "use automatic".
class _MaxHrEdit {
  final int? bpm;
  const _MaxHrEdit(this.bpm);
}

/// The max-HR editor. Owns its text controller so it is disposed only after
/// the dialog's exit animation has finished — disposing it as soon as
/// `showDialog` returns crashed the closing dialog (`_dependents.isEmpty`).
class _MaxHrDialog extends StatefulWidget {
  final int? current;
  const _MaxHrDialog({required this.current});

  @override
  State<_MaxHrDialog> createState() => _MaxHrDialogState();
}

class _MaxHrDialogState extends State<_MaxHrDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.current?.toString() ?? '',
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final v = int.tryParse(_controller.text.trim());
    if (!AthletePhysiology.isPlausibleMaxHr(v)) {
      setState(
        () => _error =
            'Enter ${AthletePhysiology.minMaxHr}–'
            '${AthletePhysiology.maxMaxHr} bpm',
      );
      return;
    }
    Navigator.pop(context, _MaxHrEdit(v));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AlertDialog(
      backgroundColor: c.surface,
      title: const Text('Max heart rate'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Used for heart-rate zones. Leave it unset to estimate it '
            'from your age or your highest recorded heart rate.',
            style: TextStyle(fontSize: 13, color: c.textSecondary),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(suffixText: 'bpm', errorText: _error),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        if (widget.current != null)
          TextButton(
            onPressed: () => Navigator.pop(context, const _MaxHrEdit(null)),
            child: const Text('Use automatic'),
          ),
        TextButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _useMetric = true;
  bool _voiceCoaching = false;
  bool _keepScreenOn = ScreenAwake.defaultOn;
  bool _useFahrenheit = TemperatureUnit.useFahrenheitNotifier.value;
  bool _socialPush = true;
  bool _runReminders = false;
  bool _weekReportOn = false;
  bool _remindersBlocked = false;
  TimeOfDay _reminderTime = RunReminderService.defaultTime;

  /// "1.0.7 (21)", read from the installed app; null until loaded.
  String? _appVersion;
  bool _restoring = false;
  bool _isLoading = true;
  int _runsPerWeek = 4;
  List<int> _trainingDays = TrainingDaysService.defaultsFor(4);
  String? _hrDeviceId;
  String? _cadenceDeviceId;

  /// Real Health Connect / Apple Health state for the row; null while
  /// checking.
  WatchImportScan? _watchScan;
  MaxHrResolution _maxHr = MaxHrResolution.fallback;

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _loadAppVersion();
    _loadDeviceState();
    _loadWatchImportStatus();
    _loadReminderState();
    CloudSyncService.instance.refreshPendingRunCount();
  }

  bool _backingUp = false;

  Future<void> _backUpNow() async {
    if (_backingUp) return;
    HapticFeedback.lightImpact();
    setState(() => _backingUp = true);
    final result = await CloudSyncService.instance.syncPendingRuns();
    if (!mounted) return;
    setState(() => _backingUp = false);
    final left = CloudSyncService.instance.pendingRunCount.value;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          left == 0
              ? 'All runs backed up'
              : result.skipped
              ? 'Sign in to back up your runs'
              : "$left ${left == 1 ? 'run' : 'runs'} couldn't upload. "
                    'Check your connection and try again.',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Widget _buildBackupRow() {
    return ValueListenableBuilder<int>(
      valueListenable: CloudSyncService.instance.pendingRunCount,
      builder: (context, pending, _) => _deviceRow(
        icon: pending == 0
            ? PhosphorIconsRegular.cloudCheck
            : PhosphorIconsRegular.cloudWarning,
        title: pending == 0
            ? 'All runs backed up'
            : "$pending ${pending == 1 ? 'run' : 'runs'} not backed up",
        subtitle: _backingUp
            ? 'Backing up…'
            : pending == 0
            ? 'Your runs are saved to your account'
            : 'Tap to back up now',
        onTap: _backUpNow,
      ),
    );
  }

  Future<void> _loadDeviceState() async {
    final hrId = await BleHeartRateService.instance.lastDeviceId();
    final cadenceId = await BleCadenceService.instance.lastDeviceId();
    final maxHr = await AthletePhysiology.instance.resolveMaxHr();
    if (!mounted) return;
    setState(() {
      _maxHr = maxHr;
      _hrDeviceId = hrId;
      _cadenceDeviceId = cadenceId;
    });
  }

  Future<void> _loadWatchImportStatus() async {
    final scan = await HealthImportService.instance.scan();
    if (mounted) setState(() => _watchScan = scan);
  }

  /// What the Health Connect row says - always what was actually checked.
  String _watchImportSubtitle() {
    final s = _watchScan;
    if (s == null) return 'Checking…';
    switch (s.access.platform) {
      case HealthPlatformState.notInstalled:
        return "Health Connect isn't installed";
      case HealthPlatformState.updateRequired:
        return 'Health Connect needs an update';
      case HealthPlatformState.available:
        break;
    }
    if (!s.enabled) return 'Not connected · import runs from your watch';
    if (!s.access.canImport) return 'Exercise access is off · tap to fix';
    if (s.readError != null) return "Couldn't read runs · tap for details";
    if (s.entries.isEmpty) return 'Connected · no watch runs in 30 days';
    final imported = s.count(WatchRunState.imported);
    final ready = s.ready.length;
    final failed = s.count(WatchRunState.failed);
    return [
      '$imported imported',
      if (ready > 0) '$ready ready',
      if (failed > 0) '$failed failed',
    ].join(' · ');
  }

  Future<void> _editMaxHr() async {
    HapticFeedback.lightImpact();
    final physiology = AthletePhysiology.instance;
    final current = await physiology.loadUserMaxHr();
    if (!mounted) return;
    final result = await showDialog<_MaxHrEdit>(
      context: context,
      builder: (_) => _MaxHrDialog(current: current),
    );
    if (result == null) return;
    await physiology.setUserMaxHr(result.bpm);
    final resolved = await physiology.resolveMaxHr();
    if (!mounted) return;
    setState(() => _maxHr = resolved);
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final storedValue = prefs.getInt('runs_per_week');
    final storedRunsPerWeek = (storedValue ?? 4).clamp(1, 7);
    final storedDays = await TrainingDaysService.loadOrDefault(
      storedRunsPerWeek,
    );
    if (mounted) {
      setState(() {
        _useMetric = prefs.getString('distance_unit') != 'miles';
        _voiceCoaching = prefs.getBool('voice_coaching') ?? false;
        _keepScreenOn =
            prefs.getBool(ScreenAwake.prefKey) ?? ScreenAwake.defaultOn;
        _socialPush =
            prefs.getBool(PushNotificationService.socialEnabledKey) ?? true;
        _runsPerWeek = storedRunsPerWeek;
        _trainingDays = storedDays;
        _isLoading = false;
      });
    }
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('distance_unit', _useMetric ? 'km' : 'miles');
    await prefs.setBool('voice_coaching', _voiceCoaching);
    await prefs.setBool(ScreenAwake.prefKey, _keepScreenOn);
    // No "Settings saved" toast: the control's own change is the feedback.
  }

  Future<void> _loadAppVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() => _appVersion = '${info.version} (${info.buildNumber})');
      }
    } catch (e) {
      debugPrint('[Settings] version lookup failed: $e');
    }
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
      );
  }

  bool get _isIos => defaultTargetPlatform == TargetPlatform.iOS;

  /// The store page for this subscription — RevenueCat's own link when it
  /// has one, else the right store for this phone.
  Future<void> _manageSubscription() async {
    HapticFeedback.lightImpact();
    final url =
        await RevenueCatService.managementUrl() ??
        (_isIos
            ? 'https://apps.apple.com/account/subscriptions'
            : 'https://play.google.com/store/account/subscriptions');
    final ok = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
    if (!ok && mounted) _snack("Couldn't open your subscriptions page.");
  }

  Future<void> _restorePurchases() async {
    if (_restoring) return;
    HapticFeedback.lightImpact();
    setState(() => _restoring = true);
    String message;
    try {
      final isPro = await RevenueCatService.restorePurchases();
      message = isPro
          ? 'Purchases restored. Endura Pro is active.'
          : 'No purchases found for this ${_isIos ? 'Apple ID' : 'Google account'}.';
    } catch (e) {
      debugPrint('[Settings] restore failed: $e');
      message =
          "Couldn't restore purchases. Check your connection and try again.";
    }
    if (!mounted) return;
    setState(() => _restoring = false);
    _snack(message);
  }

  Future<void> _setSocialPush(bool on) async {
    setState(() => _socialPush = on);
    await PushNotificationService.instance.setSocialEnabled(on);
    if (!on || !mounted) return;
    if (!await PushNotificationService.instance.isPermitted() && mounted) {
      _snack(
        "Notifications are off for Endura on this phone. Turn them on in "
        "your phone's settings.",
      );
    }
  }

  Future<void> _loadReminderState() async {
    final reminders = RunReminderService.instance;
    final on = await reminders.isEnabled();
    final time = await reminders.reminderTime();
    final weekReport = await reminders.isWeekReportEnabled();
    final blocked = (on || weekReport) && !await reminders.isAllowed();
    if (!mounted) return;
    setState(() {
      _weekReportOn = weekReport;
      _runReminders = on;
      _reminderTime = time;
      _remindersBlocked = blocked;
    });
  }

  Future<void> _setRunReminders(bool on) async {
    HapticFeedback.lightImpact();
    setState(() {
      _runReminders = on;
      _remindersBlocked = false;
    });
    final granted = on
        ? await RunReminderService.instance.enable()
        : await RunReminderService.instance.disable().then((_) => true);
    // The Sunday report follows this switch until it has been set itself.
    final weekReport = await RunReminderService.instance.isWeekReportEnabled();
    if (!mounted) return;
    setState(() => _weekReportOn = weekReport);
    if (granted) return;
    setState(() => _runReminders = false);
    _showNotificationsBlocked();
  }

  Future<void> _setWeekReport(bool on) async {
    HapticFeedback.lightImpact();
    setState(() => _weekReportOn = on);
    if (await RunReminderService.instance.setWeekReport(on) || !mounted) return;
    setState(() => _weekReportOn = false);
    _showNotificationsBlocked();
  }

  void _showNotificationsBlocked() {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text(
            'Notifications are off for Endura on this phone.',
          ),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: 'Open settings',
            onPressed: openAppSettings,
          ),
        ),
      );
  }

  Future<void> _pickReminderTime() async {
    HapticFeedback.lightImpact();
    final picked = await showTimePicker(
      context: context,
      initialTime: _reminderTime,
      helpText: 'Remind me at',
    );
    if (picked == null || !mounted) return;
    setState(() => _reminderTime = picked);
    await RunReminderService.instance.setTime(picked);
  }

  Widget _buildNotificationsCard() {
    final c = context.colors;
    return _buildCard(
      child: Column(
        children: [
          _buildSwitchRow(
            key: const Key('settings-run-reminders'),
            label: 'Run reminders',
            subtitle: _remindersBlocked
                ? "Turned off in your phone's settings"
                : 'A nudge on your run days',
            value: _runReminders,
            onChanged: _setRunReminders,
          ),
          if (_runReminders) ...[
            Divider(height: 24, color: c.divider),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: _deviceRow(
                key: const Key('settings-reminder-time'),
                icon: PhosphorIconsRegular.clock,
                title: 'Reminder time',
                subtitle: _reminderTime.format(context),
                onTap: _pickReminderTime,
              ),
            ),
          ],
          Divider(height: 24, color: c.divider),
          _buildSwitchRow(
            key: const Key('settings-week-report'),
            label: 'Sunday report',
            subtitle:
                'Your week, Sundays at '
                '${const TimeOfDay(hour: kWeekReportHour, minute: 0).format(context)}',
            value: _weekReportOn,
            onChanged: _setWeekReport,
          ),
          Divider(height: 24, color: c.divider),
          _buildSwitchRow(
            key: const Key('settings-social-push'),
            label: 'Social notifications',
            subtitle: 'New followers, cheers and comments',
            value: _socialPush,
            onChanged: _setSocialPush,
          ),
        ],
      ),
    );
  }

  Future<void> _openLink(String url) async {
    HapticFeedback.lightImpact();
    final ok = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
    if (!ok && mounted) _snack("Couldn't open the page.");
  }

  Future<void> _signOut() async {
    HapticFeedback.lightImpact();
    final c = context.colors;
    // Signing out wipes this phone's runs, so upload first and warn about
    // anything that still only exists here.
    await CloudSyncService.instance.syncPendingRuns();
    if (!mounted) return;
    final pending = CloudSyncService.instance.pendingRunCount.value;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: c.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Text(
          'Sign out?',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: c.textPrimary,
          ),
        ),
        content: Text(
          pending == 0
              ? 'Your runs are safely backed up to the cloud. Sign back in anytime to restore them.'
              : "$pending ${pending == 1 ? 'run has' : 'runs have'} not been "
                    'backed up yet and will be permanently deleted from this '
                    'phone if you sign out. Connect to the internet and back '
                    'up first.',
          style: TextStyle(
            fontSize: 14,
            color: pending == 0 ? c.textSecondary : c.danger,
            height: 1.5,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              HapticFeedback.lightImpact();
              Navigator.pop(context, false);
            },
            child: Text('Cancel', style: TextStyle(color: c.textSecondary)),
          ),
          TextButton(
            onPressed: () {
              HapticFeedback.mediumImpact();
              Navigator.pop(context, true);
            },
            style: TextButton.styleFrom(foregroundColor: c.textPrimary),
            child: Text(
              pending == 0 ? 'Sign out' : 'Sign out anyway',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await CloudSyncService.instance.syncPendingRuns();
      await PushNotificationService.instance.clearOnSignOut();
      await RunReminderService.instance.clear();
      await ConsistencyService.forgetEarnedWeeks();
      await Supabase.instance.client.auth.signOut();
      await DatabaseService.instance.deleteAllRuns();
      await RunPhotoService.instance.deleteAllLocalFiles();
      await DatabaseService.instance.deleteAllSnapshots();
      if (mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const AppInitializer()),
          (route) => false,
        );
      }
    }
  }

  Future<void> _confirmDeleteAccount() async {
    HapticFeedback.lightImpact();
    final c = context.colors;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: c.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Text(
          'Delete account?',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: c.textPrimary,
          ),
        ),
        content: Text(
          'This permanently deletes all your runs, training history, and account. This cannot be undone.',
          style: TextStyle(fontSize: 14, color: c.textSecondary, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () {
              HapticFeedback.lightImpact();
              Navigator.pop(context, false);
            },
            child: Text('Cancel', style: TextStyle(color: c.textSecondary)),
          ),
          TextButton(
            onPressed: () {
              HapticFeedback.heavyImpact();
              Navigator.pop(context, true);
            },
            style: TextButton.styleFrom(foregroundColor: c.danger),
            child: const Text(
              'Delete everything',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    if (mounted) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => AlertDialog(
          backgroundColor: c.surface,
          content: Row(
            children: [
              const CircularProgressIndicator(),
              const SizedBox(width: 16),
              Text(
                'Deleting your account...',
                style: TextStyle(color: c.textPrimary),
              ),
            ],
          ),
        ),
      );
    }

    try {
      final cloudDeleted = await CloudSyncService.instance.deleteAllCloudRuns();

      if (!cloudDeleted) {
        if (mounted) Navigator.pop(context);
        if (mounted) {
          showDialog(
            context: context,
            builder: (_) => AlertDialog(
              backgroundColor: c.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              title: Text(
                'Delete failed',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: c.textPrimary,
                ),
              ),
              content: Text(
                'Could not delete your cloud data. Check your connection and try again.',
                style: TextStyle(
                  fontSize: 14,
                  color: c.textSecondary,
                  height: 1.5,
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    Navigator.pop(context);
                  },
                  child: const Text('OK'),
                ),
              ],
            ),
          );
        }
        return;
      }

      await ProfileService.instance.deleteProfile();
      // Needs the user's JWT, so it runs before the Supabase user is gone.
      await Analytics.deleteRemotePerson();
      await Supabase.instance.client.rpc('delete_current_user');
      // Deleting the user doesn't emit signedOut, so the auth listener's
      // reset never runs — do both here or the next account on this device
      // inherits the deleted user's analytics identity.
      await Analytics.reset();
      try {
        await Supabase.instance.client.auth.signOut(scope: SignOutScope.local);
      } catch (e) {
        debugPrint('[Settings] local signOut after delete failed: $e');
      }
      await DatabaseService.instance.deleteAllRuns();
      await RunPhotoService.instance.deleteAllLocalFiles();
      await DatabaseService.instance.clearPendingCloudDeletes();
      await DatabaseService.instance.deleteAllSnapshots();
      await RunReminderService.instance.clear();
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();

      if (mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const AppInitializer()),
          (route) => false,
        );
      }
    } catch (e) {
      if (mounted) Navigator.pop(context);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error deleting account: $e'),
            backgroundColor: context.colors.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AmbientScaffold(
      // Glow runs behind the transparent header; the default SafeArea still
      // keeps content below it (Scaffold adds the bar height to the inset).
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: Text(
          'Settings',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: c.textPrimary,
            fontSize: 18,
            letterSpacing: -0.5,
          ),
        ),
        centerTitle: false,
        elevation: 0,
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          tooltip: 'Back',
          icon: Icon(PhosphorIconsRegular.arrowLeft, color: c.textPrimary),
          onPressed: () {
            HapticFeedback.lightImpact();
            Navigator.pop(context);
          },
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // SUBSCRIPTION
                    _buildSectionHeader('SUBSCRIPTION'),
                    const SizedBox(height: 12),
                    ValueListenableBuilder<bool>(
                      valueListenable: RevenueCatService.isProNotifier,
                      builder: (context, isPro, _) =>
                          ValueListenableBuilder<ProDetails?>(
                            valueListenable:
                                RevenueCatService.proDetailsNotifier,
                            builder: (context, details, _) =>
                                _buildProCard(isPro, details),
                          ),
                    ),
                    if (referralsAvailableOnThisPlatform) ...[
                      const SizedBox(height: 12),
                      _buildCard(
                        child: _deviceRow(
                          icon: PhosphorIconsRegular.gift,
                          title: 'Invite friends',
                          subtitle:
                              "Give free Endura Pro, or enter a friend's code",
                          onTap: () {
                            HapticFeedback.lightImpact();
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const InviteFriendsScreen(),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),

                    // APPEARANCE
                    _buildSectionHeader('APPEARANCE'),
                    const SizedBox(height: 12),
                    _buildCard(child: _buildThemeSelector()),
                    const SizedBox(height: 24),

                    // UNITS
                    _buildSectionHeader('UNITS'),
                    const SizedBox(height: 12),
                    _buildCard(
                      child: Column(
                        children: [
                          _buildChoiceRow(
                            key: const Key('settings-distance-unit'),
                            label: 'Distance',
                            options: const ['km', 'mi'],
                            spoken: const ['Kilometres', 'Miles'],
                            selected: _useMetric ? 0 : 1,
                            onSelect: (i) {
                              final metric = i == 0;
                              setState(() => _useMetric = metric);
                              UnitUtils.setMiles(!metric);
                              _saveSettings();
                            },
                          ),
                          Divider(height: 24, color: context.colors.divider),
                          _buildChoiceRow(
                            key: const Key('settings-fahrenheit'),
                            label: 'Temperature',
                            options: const ['°C', '°F'],
                            spoken: const ['Celsius', 'Fahrenheit'],
                            selected: _useFahrenheit ? 1 : 0,
                            onSelect: (i) {
                              final f = i == 1;
                              setState(() => _useFahrenheit = f);
                              TemperatureUnit.set(fahrenheit: f);
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),

                    // TRAINING
                    _buildSectionHeader('TRAINING'),
                    const SizedBox(height: 12),
                    _buildCard(
                      child: Column(
                        children: [
                          _buildSwitchRow(
                            label: 'Voice coaching',
                            subtitle:
                                'Spoken pace and distance every '
                                '${_useMetric ? 'km' : 'mile'}',
                            value: _voiceCoaching,
                            onChanged: (value) {
                              setState(() => _voiceCoaching = value);
                              _saveSettings();
                            },
                          ),
                          Divider(height: 24, color: context.colors.divider),
                          _buildSwitchRow(
                            key: const Key('settings-keep-screen-on'),
                            label: 'Keep screen on during runs',
                            subtitle:
                                'Your stats stay visible. Uses more battery.',
                            value: _keepScreenOn,
                            onChanged: (value) {
                              setState(() => _keepScreenOn = value);
                              _saveSettings();
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),

                    // NOTIFICATIONS
                    _buildSectionHeader('NOTIFICATIONS'),
                    const SizedBox(height: 12),
                    _buildNotificationsCard(),
                    const SizedBox(height: 24),

                    // DEVICES
                    _buildSectionHeader('DEVICES'),
                    const SizedBox(height: 12),
                    _buildCard(
                      child: Column(
                        children: [
                          _deviceRow(
                            icon: PhosphorIconsRegular.heart,
                            title: 'Heart rate monitor',
                            subtitle: _hrDeviceId != null
                                ? 'Paired'
                                : 'Not connected',
                            onTap: () async {
                              HapticFeedback.lightImpact();
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const DevicePairingScreen(
                                    deviceType: DeviceType.heartRate,
                                  ),
                                ),
                              );
                              _loadDeviceState();
                            },
                          ),
                          Divider(height: 24, color: context.colors.divider),
                          _deviceRow(
                            icon: PhosphorIconsRegular.personSimpleRun,
                            title: 'Running cadence sensor',
                            subtitle: _cadenceDeviceId != null
                                ? 'Paired'
                                : 'Not connected',
                            onTap: () async {
                              HapticFeedback.lightImpact();
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const DevicePairingScreen(
                                    deviceType: DeviceType.cadence,
                                  ),
                                ),
                              );
                              _loadDeviceState();
                            },
                          ),
                          Divider(height: 24, color: context.colors.divider),
                          _deviceRow(
                            icon: PhosphorIconsRegular.shieldPlus,
                            title: 'Health Connect / Apple Health',
                            subtitle: _watchImportSubtitle(),
                            onTap: () async {
                              HapticFeedback.lightImpact();
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const WatchImportScreen(),
                                ),
                              );
                              _loadWatchImportStatus();
                            },
                          ),
                          Divider(height: 24, color: context.colors.divider),
                          _deviceRow(
                            icon: PhosphorIconsRegular.heart,
                            title: 'Max heart rate',
                            subtitle:
                                '${_maxHr.bpm} bpm · ${_maxHr.sourceLabel}',
                            onTap: _editMaxHr,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),

                    // SUPPORT — also linked at the bottom of You → Stats
                    _buildSectionHeader('SUPPORT'),
                    const SizedBox(height: 12),
                    _buildCard(
                      child: _deviceRow(
                        icon: PhosphorIconsRegular.chatCircleText,
                        title: 'Feedback & Support',
                        subtitle: 'Report a problem or send us an idea',
                        onTap: () {
                          HapticFeedback.lightImpact();
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const FeedbackScreen(),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 24),

                    // PRIVACY
                    _buildSectionHeader('PRIVACY'),
                    const SizedBox(height: 12),
                    _buildCard(
                      child: _deviceRow(
                        icon: PhosphorIconsRegular.prohibit,
                        title: 'Blocked accounts',
                        subtitle: "People you've blocked",
                        onTap: () {
                          HapticFeedback.lightImpact();
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const BlockedAccountsScreen(),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 24),

                    // ACCOUNT
                    _buildSectionHeader('ACCOUNT'),
                    const SizedBox(height: 12),
                    _buildCard(child: _buildAccountRow()),
                    const SizedBox(height: 12),
                    _buildCard(child: _buildBackupRow()),
                    const SizedBox(height: 12),
                    _buildCard(child: _buildSignOutRow()),
                    const SizedBox(height: 24),

                    // DATA
                    _buildSectionHeader('DATA'),
                    const SizedBox(height: 12),
                    _buildCard(
                      child: _buildDangerRow(
                        label: 'Delete account',
                        subtitle: 'Permanently removes all your data',
                        onPressed: _confirmDeleteAccount,
                      ),
                    ),

                    const SizedBox(height: 24),

                    // ABOUT — legal pages must be reachable at any time.
                    _buildSectionHeader('ABOUT'),
                    const SizedBox(height: 12),
                    _buildCard(
                      child: Column(
                        children: [
                          _deviceRow(
                            key: const Key('settings-privacy'),
                            icon: PhosphorIconsRegular.shieldCheck,
                            title: 'Privacy Policy',
                            subtitle: 'How we handle your data',
                            onTap: () => _openLink(kPrivacyPolicyUrl),
                          ),
                          Divider(height: 24, color: context.colors.divider),
                          _deviceRow(
                            key: const Key('settings-terms'),
                            icon: PhosphorIconsRegular.fileText,
                            title: 'Terms of Service',
                            subtitle: 'The rules for using Endura',
                            onTap: () => _openLink(kTermsOfServiceUrl),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 32),

                    // App version — read from the installed app.
                    if (_appVersion != null)
                      Center(
                        child: Text(
                          'Endura $_appVersion',
                          key: const Key('settings-version'),
                          style: TextStyle(
                            fontSize: 12,
                            color: c.textFaint,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Text(
      title,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: context.colors.textTertiary,
        letterSpacing: 1.2,
      ),
    );
  }

  Widget _buildProCard(bool isPro, ProDetails? details) {
    final c = context.colors;
    final gold = c.premiumGold;
    // Free Pro from a referral: nothing to manage in the store, and subscribing
    // has to stay possible, or the reward would block the paywall.
    final promoOnly = isPro && (details?.isPromoOnly ?? false);
    final promoUntil = details?.expiresAt;
    final card = Container(
      decoration: BoxDecoration(
        color: gold.withValues(alpha: 0.10),
        border: Border.all(color: gold.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        // Pro users get a status card only; managing lives in its own row.
        onTap: isPro && !promoOnly
            ? null
            : () {
                HapticFeedback.lightImpact();
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        const PaywallScreen(source: 'settings_pro_card'),
                  ),
                );
              },
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Icon(
                isPro ? PhosphorIconsFill.sealCheck : PhosphorIconsFill.sparkle,
                size: 24,
                color: gold,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isPro ? 'Endura Pro Active' : 'Upgrade to Endura Pro',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      promoOnly
                          ? promoUntil == null
                                ? 'Free from a referral. Subscribe to keep it.'
                                : 'Free from a referral until '
                                      '${DateFormat('d MMM y').format(promoUntil)}. '
                                      'Subscribe to keep it.'
                          : isPro
                          ? 'Thanks for supporting Endura'
                          : 'Unlock your full training plan',
                      style: TextStyle(fontSize: 12, color: c.textTertiary),
                    ),
                  ],
                ),
              ),
              if (!isPro || promoOnly)
                Icon(PhosphorIconsRegular.caretRight, size: 20, color: gold),
            ],
          ),
        ),
      ),
    );
    final restoreRow = _deviceRow(
      key: const Key('settings-restore'),
      icon: PhosphorIconsRegular.arrowCounterClockwise,
      title: 'Restore Purchases',
      subtitle: _restoring
          ? 'Restoring…'
          : 'Bought Pro before? Get it back on this phone',
      onTap: _restorePurchases,
    );
    if (!isPro || promoOnly) {
      return Column(
        children: [
          card,
          const SizedBox(height: 12),
          _buildCard(child: restoreRow),
        ],
      );
    }
    return Column(
      children: [
        card,
        const SizedBox(height: 12),
        _buildCard(
          child: Column(
            children: [
              _deviceRow(
                key: const Key('settings-manage-subscription'),
                icon: PhosphorIconsRegular.creditCard,
                title: 'Manage Subscription',
                subtitle: _isIos
                    ? 'Opens App Store subscriptions'
                    : 'Opens Google Play subscriptions',
                onTap: _manageSubscription,
              ),
              Divider(height: 24, color: context.colors.divider),
              restoreRow,
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCard({required Widget child}) {
    return Container(
      decoration: BoxDecoration(
        color: context.colors.surface,
        border: Border.all(color: context.colors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.all(20),
      child: child,
    );
  }

  Widget _buildThemeSelector() {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: ThemeController.instance,
      builder: (context, mode, _) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Theme',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: context.colors.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Choose how Endura looks',
              style: TextStyle(
                fontSize: 12,
                color: context.colors.textTertiary,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                _buildThemeOption('Light', ThemeMode.light, mode),
                const SizedBox(width: 8),
                _buildThemeOption('Dark', ThemeMode.dark, mode),
                const SizedBox(width: 8),
                _buildThemeOption('System', ThemeMode.system, mode),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildThemeOption(String label, ThemeMode value, ThemeMode current) {
    final c = context.colors;
    final selected = value == current;
    return Expanded(
      child: _segment(
        key: Key('settings-theme-${label.toLowerCase()}'),
        label: label,
        spoken: '$label theme',
        selected: selected,
        onTap: () => ThemeController.instance.setMode(value),
        c: c,
      ),
    );
  }

  /// One option in a segmented choice: 48px, ripple, and announced as a
  /// selected/unselected button.
  Widget _segment({
    Key? key,
    required String label,
    required String spoken,
    required bool selected,
    required VoidCallback onTap,
    required AppColors c,
  }) {
    return Semantics(
      button: true,
      inMutuallyExclusiveGroup: true,
      selected: selected,
      label: spoken,
      excludeSemantics: true,
      child: Material(
        color: selected ? c.accent : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: selected ? c.accent : c.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: key,
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: selected ? c.onAccent : c.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// "Distance   [ km | mi ]" — a choice, not an on/off switch.
  Widget _buildChoiceRow({
    Key? key,
    required String label,
    required List<String> options,
    required List<String> spoken,
    required int selected,
    required ValueChanged<int> onSelect,
  }) {
    final c = context.colors;
    return Row(
      key: key,
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: c.textPrimary,
            ),
          ),
        ),
        SizedBox(
          width: 140,
          child: Row(
            children: [
              for (var i = 0; i < options.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: _segment(
                    key: Key('${(key as ValueKey?)?.value ?? label}-$i'),
                    label: options[i],
                    spoken: '$label, ${spoken[i]}',
                    selected: i == selected,
                    onTap: () => onSelect(i),
                    c: c,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// "Signed in as …" — so you know which account Sign out / Delete act on.
  Widget _buildAccountRow() {
    final c = context.colors;
    String? email;
    try {
      email = Supabase.instance.client.auth.currentUser?.email;
    } catch (_) {}
    return Semantics(
      label: email == null ? 'Not signed in' : 'Signed in as $email',
      excludeSemantics: true,
      child: Row(
        key: const Key('settings-account'),
        children: [
          Icon(
            PhosphorIconsRegular.userCircle,
            size: 20,
            color: c.textSecondary,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  email == null ? 'Not signed in' : 'Signed in as',
                  style: TextStyle(fontSize: 12, color: c.textTertiary),
                ),
                if (email != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    email,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: c.textPrimary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _deviceRow({
    Key? key,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Row(
        children: [
          Icon(icon, size: 20, color: c.textSecondary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: c.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 12, color: c.textTertiary),
                ),
              ],
            ),
          ),
          Icon(PhosphorIconsRegular.caretRight, size: 20, color: c.textFaint),
        ],
      ),
    );
  }

  Widget _buildSwitchRow({
    Key? key,
    required String label,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final c = context.colors;
    return Row(
      key: key,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: c.textPrimary,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 12, color: c.textTertiary),
                ),
              ],
            ],
          ),
        ),
        Switch(value: value, onChanged: onChanged),
      ],
    );
  }

  Widget _buildSignOutRow() {
    final c = context.colors;
    final currentUser = Supabase.instance.client.auth.currentUser;

    return InkWell(
      onTap: _signOut,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Sign out',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    currentUser == null
                        ? ''
                        : 'Your runs stay backed up to this account',
                    style: TextStyle(fontSize: 12, color: c.textTertiary),
                  ),
                ],
              ),
            ),
            Icon(PhosphorIconsRegular.signOut, color: c.textTertiary, size: 20),
          ],
        ),
      ),
    );
  }

  Widget _buildDangerRow({
    required String label,
    required String subtitle,
    required VoidCallback onPressed,
  }) {
    final c = context.colors;
    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: c.danger,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12, color: c.textTertiary),
                  ),
                ],
              ),
            ),
            Icon(
              PhosphorIconsRegular.caretRight,
              color: c.textTertiary,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}
