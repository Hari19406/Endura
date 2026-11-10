// lib/screens/settings_screen.dart

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/database_service.dart';
import '../services/cloud_sync_service.dart';
import '../services/run_photo_service.dart';
import '../services/push_notification_service.dart';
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
import 'watch_import_screen.dart';
import 'paywall_screen.dart';
import '../services/revenue_cat_service.dart';
import '../services/analytics_service.dart';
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
    _loadDeviceState();
    _loadWatchImportStatus();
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

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Settings saved'),
          backgroundColor: context.colors.success,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
    }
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
                      builder: (context, isPro, _) => _buildProCard(isPro),
                    ),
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
                      child: _buildSwitchRow(
                        label: 'Use metric (km)',
                        subtitle: 'Switch off to use miles',
                        value: _useMetric,
                        onChanged: (value) {
                          setState(() => _useMetric = value);
                          UnitUtils.setMiles(!value);
                          _saveSettings();
                        },
                      ),
                    ),
                    const SizedBox(height: 24),

                    // TRAINING
                    _buildSectionHeader('TRAINING'),
                    const SizedBox(height: 12),
                    _buildCard(
                      child: _buildSwitchRow(
                        label: 'Voice coaching',
                        subtitle: 'Spoken pace and distance every km',
                        value: _voiceCoaching,
                        onChanged: (value) {
                          setState(() => _voiceCoaching = value);
                          _saveSettings();
                        },
                      ),
                    ),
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

                    // ACCOUNT
                    _buildSectionHeader('ACCOUNT'),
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

                    const SizedBox(height: 40),

                    // App version
                    Center(
                      child: Text(
                        'Endura v1.1.0',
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

  Widget _buildProCard(bool isPro) {
    final c = context.colors;
    final gold = c.premiumGold;
    final card = Container(
      decoration: BoxDecoration(
        color: gold.withValues(alpha: 0.10),
        border: Border.all(color: gold.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        // Pro users get a status card only; managing lives in its own row.
        onTap: isPro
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
                isPro
                    ? PhosphorIconsFill.sealCheck
                    : PhosphorIconsRegular.crown,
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
                      isPro
                          ? 'Thanks for supporting Endura'
                          : 'Unlock your full training plan',
                      style: TextStyle(fontSize: 12, color: c.textTertiary),
                    ),
                  ],
                ),
              ),
              if (!isPro)
                Icon(PhosphorIconsRegular.caretRight, size: 20, color: gold),
            ],
          ),
        ),
      ),
    );
    if (!isPro) return card;
    return Column(
      children: [
        card,
        const SizedBox(height: 12),
        _buildCard(
          child: _deviceRow(
            icon: PhosphorIconsRegular.creditCard,
            title: 'Manage Subscription',
            subtitle: 'Opens Google Play subscriptions',
            onTap: () {
              HapticFeedback.lightImpact();
              launchUrl(
                Uri.parse(
                  'https://play.google.com/store/account/subscriptions',
                ),
                mode: LaunchMode.externalApplication,
              );
            },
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
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          ThemeController.instance.setMode(value);
        },
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: selected ? c.accent : Colors.transparent,
            border: Border.all(color: selected ? c.accent : c.border),
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: selected ? c.onAccent : c.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _deviceRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    return InkWell(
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
    required String label,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final c = context.colors;
    return Row(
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
                    currentUser?.email ??
                        currentUser?.userMetadata?['full_name'] as String? ??
                        '',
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
