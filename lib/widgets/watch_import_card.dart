// lib/widgets/watch_import_card.dart

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../services/health_bridge_service.dart';
import '../services/health_import_service.dart';
import '../screens/watch_import_screen.dart';
import '../theme/app_colors.dart';
import '../utils/unit_utils.dart';
import 'tappable.dart';

/// "2 new runs from Garmin Connect — Import". Shows only while there are watch
/// runs in Health Connect / Apple Health that aren't in Endura yet, and only
/// after the athlete turned import on in Settings. Renders nothing otherwise.
class WatchImportCard extends StatefulWidget {
  /// Called after at least one run was imported, to reload the run list.
  final Future<void> Function() onImported;

  /// Space around the card, applied only while it is showing.
  final EdgeInsetsGeometry padding;

  const WatchImportCard({
    super.key,
    required this.onImported,
    this.padding = EdgeInsets.zero,
  });

  @override
  State<WatchImportCard> createState() => _WatchImportCardState();
}

class _WatchImportCardState extends State<WatchImportCard>
    with WidgetsBindingObserver {
  List<HealthRunWorkout> _pending = const [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HealthImportService.instance.changes.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HealthImportService.instance.changes.removeListener(_load);
    super.dispose();
  }

  // The watch app may have synced new runs while Endura was in the
  // background.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final pending = await HealthImportService.instance.pendingWorkouts();
    if (!mounted) return;
    setState(() => _pending = pending);
  }

  Future<void> _import() async {
    if (_busy) return;
    HapticFeedback.lightImpact();
    setState(() => _busy = true);
    final WatchImportSummary r;
    try {
      r = await HealthImportService.instance.importWorkouts(_pending);
    } catch (e) {
      debugPrint('[WatchImportCard] import failed: $e');
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Couldn't import. Try again.")),
        );
      }
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.imported > 0) await widget.onImported();
    if (!mounted) return;
    String runs(int n) => '$n ${n == 1 ? 'run' : 'runs'}';
    final text = r.imported == 0
        ? "${runs(r.failed)} couldn't be imported"
        : [
            'Imported ${runs(r.imported)}',
            if (r.withWarnings > 0) '${r.withWarnings} with missing data',
            if (r.failed > 0) '${r.failed} failed',
          ].join(' · ');
    final needsDetail = r.failed > 0 || r.withWarnings > 0;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        action: needsDetail
            ? SnackBarAction(
                label: 'Details',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const WatchImportScreen()),
                ),
              )
            : null,
      ),
    );
  }

  Future<void> _skip() async {
    HapticFeedback.selectionClick();
    await HealthImportService.instance.skip(_pending);
  }

  String _title() {
    final n = _pending.length;
    final apps = {
      for (final w in _pending)
        HealthImportService.friendlySourceName(w.sourceName),
    };
    final from = apps.length == 1 ? apps.first : 'your watch';
    return '$n new ${n == 1 ? 'run' : 'runs'} from $from';
  }

  String _subtitle() {
    final useMiles = UnitUtils.useMilesNotifier.value;
    final unit = UnitUtils.unitLabel(useMiles);
    final fmt = DateFormat('EEE d MMM');
    final shown = _pending.take(2).map((w) {
      final m = w.distanceM;
      final dist = m == null
          ? ''
          : ' · ${(useMiles ? m / 1609.344 : m / 1000).toStringAsFixed(1)} $unit';
      return '${fmt.format(w.start)}$dist';
    });
    final more = _pending.length > 2 ? ' · +${_pending.length - 2} more' : '';
    return shown.join('  ·  ') + more;
  }

  @override
  Widget build(BuildContext context) {
    if (_pending.isEmpty) return const SizedBox.shrink();
    final c = context.colors;
    return Padding(
      padding: widget.padding,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: c.border, width: 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  PhosphorIconsRegular.watch,
                  size: 20,
                  color: c.textPrimary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _title(),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: c.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _subtitle(),
              style: TextStyle(fontSize: 12, color: c.textTertiary),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Tappable(
                    key: const Key('watch-import-button'),
                    onTap: _busy ? null : _import,
                    minHeight: 48,
                    alignment: Alignment.center,
                    semanticLabel: 'Import',
                    borderRadius: BorderRadius.circular(28),
                    decoration: BoxDecoration(
                      gradient: c.heroGradient,
                      borderRadius: BorderRadius.circular(28),
                    ),
                    child: Container(
                      child: _busy
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: c.onAccent,
                              ),
                            )
                          : Text(
                              'Import',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: c.onAccent,
                              ),
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                TextButton(
                  onPressed: _busy ? null : _skip,
                  child: Text(
                    'Skip',
                    style: TextStyle(fontSize: 14, color: c.textSecondary),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
