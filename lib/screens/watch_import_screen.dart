// lib/screens/watch_import_screen.dart

import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../models/activity_telemetry.dart';
import '../services/athlete_pace_zones.dart';
import '../services/athlete_physiology.dart';
import '../services/best_efforts_service.dart';
import '../services/health_bridge_service.dart';
import '../services/health_import_service.dart';
import '../services/profile_service.dart';
import '../services/user_name_service.dart';
import '../theme/app_colors.dart';
import '../utils/database_service.dart';
import '../services/cloud_sync_service.dart';
import '../utils/unit_utils.dart';
import '../widgets/ambient_scaffold.dart';
import '../widgets/glass_header_actions.dart';
import '../widgets/tappable.dart';
import 'activity_detail_screen.dart';

/// Settings › Health Connect / Apple Health. Shows what Endura can really
/// read and every watch run from the last 30 days with its true import
/// state - imported (verified), ready, failed and why - so the athlete never
/// has to guess whether a run came through.
class WatchImportScreen extends StatefulWidget {
  const WatchImportScreen({super.key});

  @override
  State<WatchImportScreen> createState() => _WatchImportScreenState();
}

class _WatchImportScreenState extends State<WatchImportScreen>
    with WidgetsBindingObserver {
  WatchImportScan? _scan;
  bool _loading = true;
  bool _loadFailed = false;
  bool _busy = false;

  /// Id of the run being imported on its own, for its row spinner.
  String? _busyId;

  String get _platformName =>
      Platform.isIOS ? 'Apple Health' : 'Health Connect';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Back from Health Connect's settings: show the access as it is now.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    try {
      final scan = await HealthImportService.instance.scan();
      if (!mounted) return;
      setState(() {
        _scan = scan;
        _loading = false;
        _loadFailed = false;
      });
    } catch (e) {
      debugPrint('[WatchImport] scan failed: $e');
      if (!mounted) return;
      setState(() => _loading = false);
      if (_scan == null) {
        setState(() => _loadFailed = true);
      } else {
        _snack("Couldn't refresh. Try again.");
      }
    }
  }

  Future<void> _retryLoad() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    await _load();
  }

  Future<void> _connect() async {
    if (_busy) return;
    HapticFeedback.lightImpact();
    setState(() => _busy = true);
    var granted = false;
    try {
      granted = await HealthImportService.instance.enable();
      await _load();
    } catch (e) {
      debugPrint('[WatchImport] connect failed: $e');
      if (mounted) _snack("Couldn't connect. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!granted && mounted) {
      _snack(
        Platform.isIOS
            ? "Permission wasn't granted. Check Settings › Health › Data "
                  'Access & Devices › Endura.'
            : "Permission wasn't granted. Allow Exercise for Endura in "
                  '$_platformName.',
        actionLabel: Platform.isIOS ? null : 'Open',
        onAction: _openHealthSettings,
      );
    }
  }

  Future<void> _openHealthSettings() async {
    HapticFeedback.lightImpact();
    final opened = await HealthBridgeService.instance.openHealthSettings();
    if (!opened && mounted) {
      _snack("Couldn't open $_platformName. Open it from your phone's apps.");
    }
  }

  Future<void> _install() async {
    HapticFeedback.lightImpact();
    await HealthBridgeService.instance.installHealthConnect();
  }

  Future<void> _import(List<WatchRunEntry> entries, {String? busyId}) async {
    if (_busy || entries.isEmpty) return;
    HapticFeedback.lightImpact();
    setState(() {
      _busy = true;
      _busyId = busyId;
    });
    WatchImportSummary? result;
    try {
      result = await HealthImportService.instance.importWorkouts([
        for (final e in entries) e.workout,
      ]);
      await _load();
    } catch (e) {
      debugPrint('[WatchImport] import failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyId = null;
        });
      }
    }
    if (!mounted) return;
    _snack(
      result == null ? "Couldn't import. Try again." : _summaryText(result),
    );
  }

  Future<void> _skip(WatchRunEntry entry) async {
    HapticFeedback.selectionClick();
    try {
      await HealthImportService.instance.skip([entry.workout]);
      await _load();
    } catch (e) {
      debugPrint('[WatchImport] skip failed: $e');
      if (mounted) _snack("Couldn't skip that run. Try again.");
    }
  }

  Future<void> _disable() async {
    HapticFeedback.lightImpact();
    try {
      await HealthImportService.instance.disable();
      await _load();
      if (!mounted) return;
      _snack(
        'Import is off. Runs already imported stay.',
        actionLabel: 'Undo',
        onAction: () async {
          await HealthImportService.instance.restore();
          await _load();
        },
      );
    } catch (e) {
      debugPrint('[WatchImport] disable failed: $e');
      if (mounted) _snack("Couldn't turn import off. Try again.");
    }
  }

  static String _summaryText(WatchImportSummary r) {
    String runs(int n) => '$n ${n == 1 ? 'run' : 'runs'}';
    if (r.imported == 0 && r.failed == 0) return 'Nothing to import';
    if (r.imported == 0) return "${runs(r.failed)} couldn't be imported";
    final parts = ['Imported ${runs(r.imported)}'];
    if (r.withWarnings > 0) parts.add('${r.withWarnings} with missing data');
    if (r.failed > 0) parts.add('${r.failed} failed');
    return parts.join(' · ');
  }

  void _snack(String text, {String? actionLabel, VoidCallback? onAction}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          action: actionLabel == null
              ? null
              : SnackBarAction(
                  label: actionLabel,
                  onPressed: onAction ?? () {},
                ),
        ),
      );
  }

  Future<void> _openRun(RunRecord record) async {
    HapticFeedback.lightImpact();
    final id = record.id;
    final maxHr = await AthletePhysiology.instance.resolveMaxHr();
    final paceZones = await AthletePaceZones.instance.resolve();
    final efforts = id == null
        ? const <RunBestEffort>[]
        : await DatabaseService.instance.getRunBestEfforts(id.toString());
    if (!mounted) return;
    final deleted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ActivityDetailScreen(
          activity: ActivityDetail.fromRunRecord(
            record,
            runnerName: UserNameService.displayOrFallback,
            maxHr: maxHr,
            paceZoneConfig: paceZones,
            bestEfforts: efforts,
          ),
          onDelete: id == null
              ? null
              : () async {
                  await CloudSyncService.instance.deleteRun(id);
                  ProfileService.instance.refreshRunAggregates();
                },
          // The screen refreshes itself; nothing here shows the edited fields.
          onEdited: id == null ? null : () {},
        ),
      ),
    );
    if (deleted == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AmbientScaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: Text(
          _platformName,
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
        actions: [
          GlassHeaderActions(
            actions: [
              GlassHeaderAction(
                icon: PhosphorIconsRegular.arrowClockwise,
                tooltip: 'Check again',
                onPressed: _load,
              ),
            ],
          ),
        ],
      ),
      body: _loading
          ? const _ImportSkeleton()
          : _loadFailed
          ? _loadError(c)
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(24),
                children: _content(c, _scan!),
              ),
            ),
    );
  }

  Widget _loadError(AppColors c) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(PhosphorIconsRegular.wifiSlash, size: 36, color: c.textTertiary),
          const SizedBox(height: 12),
          Text(
            "Couldn't check $_platformName.",
            style: TextStyle(fontSize: 14, color: c.textSecondary),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: 160,
            child: _secondaryButton(c, 'Try again', _retryLoad),
          ),
        ],
      ),
    ),
  );

  List<Widget> _content(AppColors c, WatchImportScan scan) {
    final connected = scan.enabled && scan.access.canImport;
    return [
      _sectionHeader('CONNECTION'),
      const SizedBox(height: 12),
      _card(child: _connection(c, scan)),
      if (connected) ...[
        const SizedBox(height: 24),
        _sectionHeader('WATCH RUNS · LAST 30 DAYS'),
        const SizedBox(height: 12),
        ..._runs(c, scan),
        const SizedBox(height: 16),
        Text(
          'Imported runs also appear in You › History, marked with a watch '
          'icon. Tap an imported run here to open it.',
          style: TextStyle(fontSize: 12, color: c.textTertiary),
        ),
      ],
      if (scan.enabled) ...[
        const SizedBox(height: 24),
        Center(
          child: TextButton(
            key: const Key('stop-importing'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: _busy ? null : _disable,
            child: Text(
              'Stop importing watch runs',
              style: TextStyle(fontSize: 13, color: c.textTertiary),
            ),
          ),
        ),
      ],
    ];
  }

  // ── Connection ──────────────────────────────────────────────────────────

  Widget _connection(AppColors c, WatchImportScan scan) {
    final access = scan.access;
    switch (access.platform) {
      case HealthPlatformState.notInstalled:
        return _statusBlock(
          c,
          ok: false,
          title: "Health Connect isn't installed",
          subtitle:
              'Install it from the Play Store, then come back to import '
              'runs from your watch.',
          action: _primaryButton(c, 'Install Health Connect', _install),
        );
      case HealthPlatformState.updateRequired:
        return _statusBlock(
          c,
          ok: false,
          title: 'Health Connect needs an update',
          subtitle: 'Update it from the Play Store to import watch runs.',
          action: _primaryButton(c, 'Update Health Connect', _install),
        );
      case HealthPlatformState.available:
        break;
    }

    final exercise = access.has(HealthReadAccess.exercise);
    if (!scan.enabled) {
      return _statusBlock(
        c,
        ok: null,
        title: 'Not connected',
        subtitle:
            'Connect to import runs your watch app (Garmin Connect, Samsung '
            'Health ...) shares to $_platformName.',
        action: _primaryButton(c, 'Connect', _busy ? null : _connect),
      );
    }
    if (exercise == false) {
      return _statusBlock(
        c,
        ok: false,
        title: 'Exercise access is off',
        subtitle:
            "Endura can't see any runs. Allow Exercise for Endura in "
            'Health Connect, then come back.',
        action: _primaryButton(c, 'Open Health Connect', _openHealthSettings),
      );
    }

    final checked = DateFormat.jm().format(scan.checkedAt);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _statusBlock(
          c,
          ok: true,
          title: 'Connected to $_platformName',
          subtitle: 'Checked at $checked',
        ),
        if (access.granted != null) ...[
          const SizedBox(height: 16),
          Divider(height: 1, color: c.divider),
          const SizedBox(height: 12),
          for (final a in HealthReadAccess.values) _accessRow(c, a, access),
          if (access.missing.isNotEmpty) ...[
            const SizedBox(height: 12),
            _secondaryButton(c, 'Open Health Connect', _openHealthSettings),
          ],
        ] else ...[
          const SizedBox(height: 12),
          Text(
            "Apple Health doesn't tell apps which data they may read. If "
            'runs are missing, check Settings › Health › Data Access & '
            'Devices › Endura.',
            style: TextStyle(fontSize: 12, color: c.textTertiary),
          ),
        ],
      ],
    );
  }

  Widget _accessRow(AppColors c, HealthReadAccess a, HealthAccessStatus s) {
    final on = s.has(a) ?? false;
    final note = on
        ? null
        : switch (a) {
            HealthReadAccess.exercise => 'Required - no runs without it',
            HealthReadAccess.distance =>
              "Runs without a GPS route can't import",
            HealthReadAccess.heartRate => 'Runs import without heart rate',
            HealthReadAccess.steps => 'Runs import without cadence',
            HealthReadAccess.routes => "You'll be asked for each run's map",
          };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            on ? PhosphorIconsFill.checkCircle : PhosphorIconsRegular.xCircle,
            size: 18,
            color: on ? c.success : c.textFaint,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  a.label,
                  style: TextStyle(fontSize: 13, color: c.textPrimary),
                ),
                if (note != null)
                  Text(
                    note,
                    style: TextStyle(fontSize: 12, color: c.textTertiary),
                  ),
              ],
            ),
          ),
          Text(
            on ? 'Allowed' : 'Off',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: on ? c.textSecondary : c.textFaint,
            ),
          ),
        ],
      ),
    );
  }

  /// [ok]: true = good, false = problem, null = neutral (not set up yet).
  Widget _statusBlock(
    AppColors c, {
    required bool? ok,
    required String title,
    required String subtitle,
    Widget? action,
  }) {
    final icon = switch (ok) {
      true => PhosphorIconsFill.checkCircle,
      false => PhosphorIconsFill.warningCircle,
      null => PhosphorIconsRegular.shieldPlus,
    };
    final tone = switch (ok) {
      true => c.success,
      false => c.danger,
      null => c.textSecondary,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20, color: tone),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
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
          ],
        ),
        if (action != null) ...[const SizedBox(height: 16), action],
      ],
    );
  }

  // ── Runs ────────────────────────────────────────────────────────────────

  List<Widget> _runs(AppColors c, WatchImportScan scan) {
    if (scan.readError != null) {
      return [
        _card(
          child: _statusBlock(
            c,
            ok: false,
            title: "Couldn't read $_platformName",
            subtitle: scan.readError!,
            action: _secondaryButton(c, 'Try again', _load),
          ),
        ),
      ];
    }
    if (scan.entries.isEmpty) {
      return [
        _card(
          child: _statusBlock(
            c,
            ok: null,
            title: 'No runs found',
            subtitle:
                'Nothing in $_platformName from the last 30 days. Check that '
                'your watch app shares Exercise with $_platformName, sync '
                'your watch, then pull down to check again.',
          ),
        ),
      ];
    }

    final ready = scan.ready;
    final parts = [
      '${scan.entries.length} found',
      if (scan.count(WatchRunState.imported) > 0)
        '${scan.count(WatchRunState.imported)} imported',
      if (ready.isNotEmpty) '${ready.length} ready',
      if (scan.count(WatchRunState.failed) > 0)
        '${scan.count(WatchRunState.failed)} failed',
    ];
    return [
      Text(
        parts.join(' · '),
        style: TextStyle(fontSize: 13, color: c.textSecondary),
      ),
      const SizedBox(height: 12),
      if (ready.isNotEmpty) ...[
        _primaryButton(
          c,
          'Import ${ready.length} ${ready.length == 1 ? 'run' : 'runs'}',
          _busy ? null : () => _import(ready),
          loading: _busy && _busyId == null,
        ),
        const SizedBox(height: 12),
      ],
      for (final e in scan.entries) ...[
        _runCard(c, e),
        const SizedBox(height: 8),
      ],
    ];
  }

  Widget _runCard(AppColors c, WatchRunEntry e) {
    final w = e.workout;
    final run = e.run;
    final useMiles = UnitUtils.useMilesNotifier.value;
    final km = run?.distanceKm ?? (w.distanceM ?? 0) / 1000;
    final dist = km > 0
        ? '${(useMiles ? km / 1.609344 : km).toStringAsFixed(2)} '
              '${UnitUtils.unitLabel(useMiles)} · '
        : '';
    final subtitle =
        '$dist${_duration(w.end.difference(w.start))} · '
        '${HealthImportService.friendlySourceName(w.sourceName)}';
    final rowBusy = _busyId == w.id;

    final notes = <(IconData, String)>[
      if (e.reason != null) (PhosphorIconsRegular.info, e.reason!),
      for (final x in e.warnings) (PhosphorIconsRegular.warning, x),
      if (run != null)
        run.syncedToCloud
            ? (PhosphorIconsRegular.cloudCheck, 'Backed up to your account')
            : (PhosphorIconsRegular.cloudSlash, 'Not backed up yet'),
    ];

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${DateFormat.MMMEd().format(w.start)} · '
                    '${DateFormat.jm().format(w.start)}',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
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
            const SizedBox(width: 8),
            _stateChip(c, e.state),
            if (run != null) ...[
              const SizedBox(width: 4),
              Icon(
                PhosphorIconsRegular.caretRight,
                size: 18,
                color: c.textFaint,
              ),
            ],
          ],
        ),
        for (final (icon, text) in notes) ...[
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 14, color: c.textSecondary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(fontSize: 12, color: c.textSecondary),
                ),
              ),
            ],
          ),
        ],
        if (e.canImport) ...[
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (e.state == WatchRunState.ready)
                TextButton(
                  onPressed: _busy ? null : () => _skip(e),
                  child: Text('Skip', style: TextStyle(color: c.textTertiary)),
                ),
              TextButton(
                onPressed: _busy ? null : () => _import([e], busyId: w.id),
                child: rowBusy
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        e.state == WatchRunState.failed ? 'Retry' : 'Import',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: c.textPrimary,
                        ),
                      ),
              ),
            ],
          ),
        ],
      ],
    );

    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: run == null ? null : () => _openRun(run),
        child: Padding(padding: const EdgeInsets.all(16), child: body),
      ),
    );
  }

  Widget _stateChip(AppColors c, WatchRunState s) {
    final (label, tone) = switch (s) {
      WatchRunState.imported => ('Imported', c.success),
      WatchRunState.ready => ('Ready', c.textPrimary),
      WatchRunState.failed => ('Failed', c.danger),
      WatchRunState.skipped => ('Skipped', c.textTertiary),
      WatchRunState.removed => ('Removed', c.textTertiary),
      WatchRunState.alreadyInEndura => ('In Endura', c.textTertiary),
      WatchRunState.manualEntry => ('Manual entry', c.textTertiary),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: tone,
        ),
      ),
    );
  }

  static String _duration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  // ── Shared pieces (same look as Settings) ───────────────────────────────

  Widget _sectionHeader(String title) {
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

  Widget _card({required Widget child}) {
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

  /// Primary CTA: 28px pill on the hero gradient.
  Widget _primaryButton(
    AppColors c,
    String label,
    VoidCallback? onTap, {
    bool loading = false,
  }) {
    return Opacity(
      opacity: onTap == null && !loading ? 0.5 : 1,
      child: Tappable(
        onTap: onTap,
        semanticLabel: loading ? 'Working' : label,
        borderRadius: BorderRadius.circular(28),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: c.heroGradient,
          borderRadius: BorderRadius.circular(28),
        ),
        child: loading
            ? SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: c.onAccent,
                ),
              )
            : Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: c.onAccent,
                ),
              ),
      ),
    );
  }

  Widget _secondaryButton(AppColors c, String label, VoidCallback onTap) {
    return Tappable(
      onTap: onTap,
      semanticLabel: label,
      borderRadius: BorderRadius.circular(28),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(28),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: c.textPrimary,
        ),
      ),
    );
  }
}

/// Card-shaped placeholders while the first check runs.
class _ImportSkeleton extends StatelessWidget {
  const _ImportSkeleton();

  @override
  Widget build(BuildContext context) {
    final fill = context.colors.textPrimary.withValues(alpha: 0.07);
    Widget box(double h) => Container(
      height: h,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(12),
      ),
    );
    return Semantics(
      label: 'Checking for watch runs',
      child: ListView(
        key: const Key('import-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.all(24),
        children: [
          box(120),
          const SizedBox(height: 24),
          box(76),
          const SizedBox(height: 8),
          box(76),
        ],
      ),
    );
  }
}
