// lib/screens/edit_activity_screen.dart
//
// Edit Activity — every change an athlete can make to a saved run, in one
// place: title, description, photos, how it felt (RPE), private notes, shoes,
// race mark, who can see it, and muting it from feeds. Opened from the
// Activity screen's edit button (own local runs only).
//
// Text and settings are saved together by the Save button (SQLite first, then
// the cloud row in the background). Photos and nothing else save the moment
// they're added or removed, like on the post-run summary.
//
// Pops true when something was saved.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../models/run_details.dart';
import '../models/run_visibility.dart';
import '../models/shoe.dart';
import '../services/analytics_service.dart';
import '../services/cloud_sync_service.dart';
import '../services/shoe_service.dart';
import '../theme/app_colors.dart';
import '../utils/database_service.dart';
import '../utils/run_title.dart';
import '../utils/unit_utils.dart';
import '../widgets/ambient_scaffold.dart';
import '../widgets/glass_card.dart';
import '../widgets/glass_surface.dart';
import '../widgets/run_photos_section.dart';

/// How a 1–10 RPE reads, shared by the picker and its row.
const List<(String, String)> kRpeLevels = [
  ('Very easy', 'Almost no effort'),
  ('Easy', 'Light and comfortable'),
  ('Light', 'Easy conversation'),
  ('Somewhat easy', 'Breathing a little harder'),
  ('Moderate', 'Steady, short sentences'),
  ('Somewhat hard', 'Noticeably harder'),
  ('Hard', 'Pushing it, a few words'),
  ('Very hard', 'Focused on form and breathing'),
  ('Extremely hard', 'Near your limit'),
  ('Max effort', 'All out'),
];

class EditActivityScreen extends StatefulWidget {
  /// The SQLite id of the athlete's own run.
  final int runId;

  /// Resolves the run's Supabase id, so the photos card can pull cloud photos
  /// onto a fresh phone (the Activity screen's cached lookup).
  final Future<int?> Function()? cloudRunId;

  /// Test seams.
  final DatabaseService? database;
  final ShoeService? shoes;
  final Future<bool> Function(int runId, RunDetails details, bool notesChanged)?
  pushToCloud;

  /// Test seam: hides the photos card, which needs the photo store.
  final bool showPhotos;

  const EditActivityScreen({
    super.key,
    required this.runId,
    this.cloudRunId,
    this.database,
    this.shoes,
    this.pushToCloud,
    this.showPhotos = true,
  });

  @override
  State<EditActivityScreen> createState() => _EditActivityScreenState();
}

class _EditActivityScreenState extends State<EditActivityScreen> {
  late final DatabaseService _db = widget.database ?? DatabaseService.instance;
  late final ShoeService _shoeService = widget.shoes ?? ShoeService.instance;

  final _title = TextEditingController();
  final _description = TextEditingController();
  final _notes = TextEditingController();

  RunRecord? _run;
  bool _missing = false;

  /// Reading the run threw (not "missing" — an actual error): show Try again
  /// instead of a spinner that never ends.
  bool _loadFailed = false;
  bool _saving = false;

  /// What the run had when the screen opened — the dirty check compares to it.
  late RunDetails _initial;
  String? _initialShoeId;
  String _fallbackTitle = '';

  int? _rpe;
  bool _isRace = false;
  RunVisibility _visibility = RunVisibility.everyone;
  bool _hideFromFeed = false;
  List<Shoe> _shoes = const [];
  String? _shoeId;

  @override
  void initState() {
    super.initState();
    for (final c in [_title, _description, _notes]) {
      c.addListener(_onText);
    }
    _load();
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _onText() => setState(() {});

  Future<void> _load() async {
    if (_loadFailed) setState(() => _loadFailed = false);
    final RunRecord? run;
    try {
      run = await _db.getRunById(widget.runId);
    } catch (e) {
      debugPrint('[EditActivity] load failed: $e');
      if (mounted) setState(() => _loadFailed = true);
      return;
    }
    List<Shoe> shoes = const [];
    try {
      shoes = await _shoeService.locker();
    } catch (e) {
      debugPrint('[EditActivity] shoe locker failed: $e');
    }
    if (!mounted) return;
    if (run == null) {
      setState(() => _missing = true);
      return;
    }
    _fallbackTitle = RunTitle.forWorkoutType(run.workoutType);
    _title.text = RunTitle.display(run.title, run.workoutType);
    _description.text = run.description ?? '';
    _notes.text = run.privateNotes ?? '';
    _initial = RunDetails(
      title: run.title,
      description: run.description,
      privateNotes: run.privateNotes,
      rpe: run.rpe,
      workoutType: run.workoutType,
      visibility: run.visibility,
      hideFromFeed: run.hideFromFeed,
    );
    final loaded = run;
    setState(() {
      _run = loaded;
      _rpe = loaded.rpe;
      _isRace = loaded.workoutType == 'race';
      _visibility = loaded.visibility;
      _hideFromFeed = loaded.hideFromFeed;
      _shoes = shoes;
      _shoeId = loaded.shoeId;
      _initialShoeId = loaded.shoeId;
    });
  }

  // ── state ────────────────────────────────────────────────────────────────

  /// The title to store: unchanged auto-names stay null so they keep
  /// following the workout type.
  String? get _titleValue {
    final typed = RunTitle.normalize(_title.text);
    if (_run?.title == null && (typed == null || typed == _fallbackTitle)) {
      return null;
    }
    return typed ?? _run?.title;
  }

  String get _workoutType {
    final original = _initial.workoutType;
    if (_isRace) return 'race';
    // Unmarking restores a plain free run, as the race toggle always has.
    return original == 'race' ? 'free' : original;
  }

  RunDetails get _current => RunDetails(
    title: _titleValue,
    description: RunDetails.clean(_description.text),
    privateNotes: RunDetails.clean(_notes.text),
    rpe: _rpe,
    workoutType: _workoutType,
    visibility: _visibility,
    hideFromFeed: _hideFromFeed,
  );

  bool get _dirty =>
      _run != null && (_current != _initial || _shoeId != _initialShoeId);

  void _discard() {
    HapticFeedback.lightImpact();
    final run = _run;
    if (run == null) return;
    _title.text = RunTitle.display(run.title, run.workoutType);
    _description.text = run.description ?? '';
    _notes.text = run.privateNotes ?? '';
    setState(() {
      _rpe = _initial.rpe;
      _isRace = _initial.isRace;
      _visibility = _initial.visibility;
      _hideFromFeed = _initial.hideFromFeed;
      _shoeId = _initialShoeId;
    });
  }

  Future<void> _save() async {
    if (!_dirty || _saving) return;
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    final details = _current;
    final changed = _changedFields(details);
    final detailsChanged = details != _initial;
    var ok = true;
    if (detailsChanged) {
      ok = await _db.updateRunDetails(widget.runId, details);
    }
    if (ok && _shoeId != _initialShoeId) {
      ok = await _shoeService.assignRun(widget.runId, _shoeId);
    }
    if (!mounted) return;
    if (!ok) {
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text("Couldn't save your changes")),
        );
      return;
    }
    var synced = true;
    if (detailsChanged) {
      // A failed push flags the run for the next sync. Wait a few seconds so
      // we can say when it only saved on the phone; past that, keep syncing
      // in the background and tell the athlete instead of holding them here.
      final notesChanged = details.privateNotes != _initial.privateNotes;
      final push =
          widget.pushToCloud ??
          (id, d, notes) => CloudSyncService.instance.pushRunDetails(
            id,
            d,
            notesChanged: notes,
          );
      synced = await push(
        widget.runId,
        details,
        notesChanged,
      ).timeout(_syncWait, onTimeout: () => false).catchError((_) => false);
      if (!mounted) return;
    }
    Analytics.capture(
      'run_edited',
      properties: {
        'fields': changed.join(','),
        'visibility': details.visibility.dbValue,
        'hide_from_feed': details.hideFromFeed,
      },
    );
    HapticFeedback.lightImpact();
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop(true);
    if (!synced) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              "Saved on this phone. We'll sync it when you're back online.",
            ),
          ),
        );
    }
  }

  static const _syncWait = Duration(seconds: 4);

  List<String> _changedFields(RunDetails d) => [
    if (d.title != _initial.title) 'title',
    if (d.description != _initial.description) 'description',
    if (d.privateNotes != _initial.privateNotes) 'private_notes',
    if (d.rpe != _initial.rpe) 'rpe',
    if (d.workoutType != _initial.workoutType) 'race',
    if (d.visibility != _initial.visibility) 'visibility',
    if (d.hideFromFeed != _initial.hideFromFeed) 'hide_from_feed',
    if (_shoeId != _initialShoeId) 'shoe',
  ];

  Future<bool> _confirmLeave() async {
    if (!_dirty) return true;
    final c = context.colors;
    final leave = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        backgroundColor: c.surface,
        title: const Text('Discard changes?'),
        content: const Text("Your edits to this run haven't been saved."),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, false),
            child: const Text('Keep editing'),
          ),
          TextButton(
            key: const Key('edit-activity-confirm-discard'),
            onPressed: () => Navigator.pop(dctx, true),
            child: Text('Discard', style: TextStyle(color: c.danger)),
          ),
        ],
      ),
    );
    return leave == true;
  }

  // ── pickers ──────────────────────────────────────────────────────────────

  Future<void> _pickRpe() async {
    HapticFeedback.selectionClick();
    final c = context.colors;
    final picked = await showGlassBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      builder: (sheetCtx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.8,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: 12),
            children: [
              _sheetTitle(c, 'How did that run feel?'),
              for (var i = 10; i >= 1; i--)
                ListTile(
                  key: Key('rpe-option-$i'),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  leading: _RpeBadge(value: i),
                  title: Text(
                    kRpeLevels[i - 1].$1,
                    style: TextStyle(color: c.textPrimary),
                  ),
                  subtitle: Text(
                    kRpeLevels[i - 1].$2,
                    style: TextStyle(color: c.textTertiary, fontSize: 12),
                  ),
                  trailing: _rpe == i
                      ? Icon(PhosphorIconsRegular.check, color: c.chartAccent)
                      : null,
                  onTap: () => Navigator.pop(sheetCtx, i),
                ),
              ListTile(
                key: const Key('rpe-option-none'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                title: Text(
                  'Not rated',
                  style: TextStyle(color: c.textPrimary),
                ),
                trailing: _rpe == null
                    ? Icon(PhosphorIconsRegular.check, color: c.chartAccent)
                    : null,
                onTap: () => Navigator.pop(sheetCtx, 0),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _rpe = picked == 0 ? null : picked);
  }

  Future<void> _pickShoe() async {
    HapticFeedback.selectionClick();
    final c = context.colors;
    final useMiles = UnitUtils.useMilesNotifier.value;
    // Active pairs, plus the current one even if it has since been retired.
    final options = [
      for (final s in _shoes)
        if (!s.isRetired || s.id == _shoeId) s,
    ];
    final picked = await showGlassBottomSheet<String>(
      context: context,
      builder: (sheetCtx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 12),
          children: [
            _sheetTitle(c, 'Shoes for this run'),
            for (final s in options)
              ListTile(
                key: Key('edit-shoe-option-${s.id}'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                title: Text(s.label, style: TextStyle(color: c.textPrimary)),
                subtitle: Text(
                  '${UnitUtils.displayDistance(s.distanceKm, useMiles).toStringAsFixed(0)} '
                  '${UnitUtils.unitLabel(useMiles)}',
                  style: TextStyle(color: c.textTertiary, fontSize: 12),
                ),
                trailing: s.id == _shoeId
                    ? Icon(PhosphorIconsRegular.check, color: c.chartAccent)
                    : null,
                onTap: () => Navigator.pop(sheetCtx, s.id),
              ),
            ListTile(
              key: const Key('edit-shoe-option-none'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              title: Text('No shoes', style: TextStyle(color: c.textPrimary)),
              trailing: _shoeId == null
                  ? Icon(PhosphorIconsRegular.check, color: c.chartAccent)
                  : null,
              onTap: () => Navigator.pop(sheetCtx, ''),
            ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _shoeId = picked.isEmpty ? null : picked);
  }

  Future<void> _pickVisibility() async {
    HapticFeedback.selectionClick();
    final c = context.colors;
    final picked = await showGlassBottomSheet<RunVisibility>(
      context: context,
      builder: (sheetCtx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 12),
          children: [
            _sheetTitle(c, 'Who can see this run'),
            for (final v in RunVisibility.values)
              ListTile(
                key: Key('visibility-option-${v.dbValue}'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: Icon(
                  visibilityIcon(v),
                  color: c.textSecondary,
                  size: 22,
                ),
                title: Text(v.label, style: TextStyle(color: c.textPrimary)),
                subtitle: Text(
                  v.description,
                  style: TextStyle(color: c.textTertiary, fontSize: 12),
                ),
                trailing: v == _visibility
                    ? Icon(PhosphorIconsRegular.check, color: c.chartAccent)
                    : null,
                onTap: () => Navigator.pop(sheetCtx, v),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _visibility = picked);
  }

  Widget _sheetTitle(AppColors c, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w800,
        color: c.textPrimary,
      ),
    ),
  );

  // ── build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return PopScope(
      canPop: !_dirty || _saving,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        // Navigator.pop isn't gated by canPop, so this leaves for real.
        if (await _confirmLeave() && context.mounted) {
          Navigator.of(context).pop(false);
        }
      },
      child: AmbientScaffold(
        safeArea: false,
        body: Column(
          children: [
            Expanded(
              child: CustomScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverAppBar(
                    pinned: true,
                    backgroundColor: WidgetStateColor.resolveWith(
                      (states) => states.contains(WidgetState.scrolledUnder)
                          ? c.background
                          : Colors.transparent,
                    ),
                    surfaceTintColor: Colors.transparent,
                    scrolledUnderElevation: 0,
                    elevation: 0,
                    leading: IconButton(
                      icon: Icon(
                        PhosphorIconsRegular.arrowLeft,
                        color: c.textPrimary,
                      ),
                      tooltip: 'Back',
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                    title: Text(
                      'Edit Activity',
                      style: TextStyle(
                        color: c.textPrimary,
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(child: _body(c)),
                ],
              ),
            ),
            if (_run != null) _saveBar(c),
          ],
        ),
      ),
    );
  }

  Widget _body(AppColors c) {
    if (_missing) {
      return Padding(
        padding: const EdgeInsets.all(40),
        child: Text(
          "This run isn't on this phone any more.",
          textAlign: TextAlign.center,
          style: TextStyle(color: c.textSecondary),
        ),
      );
    }
    if (_loadFailed) {
      return Padding(
        key: const Key('edit-activity-load-error'),
        padding: const EdgeInsets.fromLTRB(32, 48, 32, 32),
        child: Column(
          children: [
            Text(
              "Couldn't load this run.",
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: c.textPrimary,
              ),
            ),
            const SizedBox(height: 12),
            TextButton(
              key: const Key('edit-activity-retry'),
              onPressed: _load,
              style: TextButton.styleFrom(minimumSize: const Size(88, 48)),
              child: const Text('Try again'),
            ),
          ],
        ),
      );
    }
    final run = _run;
    if (run == null) return _skeleton(c);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _field(
            c,
            key: const Key('edit-activity-title'),
            controller: _title,
            hint: _fallbackTitle,
            maxLength: RunTitle.maxLength,
            textStyle: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          _field(
            c,
            key: const Key('edit-activity-description'),
            controller: _description,
            hint: "How'd it go? Share more about your run.",
            maxLength: 2000,
            minLines: 3,
            maxLines: 8,
          ),
          if (widget.showPhotos) ...[
            const SizedBox(height: 16),
            RunPhotosSection(
              key: ValueKey('edit-photos-${widget.runId}'),
              localRunId: widget.runId,
              cloudRunId: widget.cloudRunId,
              source: 'edit',
            ),
            // Photos aren't part of Save / Discard — say so.
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 2),
              child: Row(
                key: const Key('edit-activity-photos-note'),
                children: [
                  Icon(
                    PhosphorIconsRegular.info,
                    size: 14,
                    color: c.textTertiary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Photos save as soon as you add or remove them.',
                      style: TextStyle(fontSize: 12, color: c.textTertiary),
                    ),
                  ),
                ],
              ),
            ),
          ],
          _sectionHeader(c, 'Details'),
          _rowTile(
            c,
            key: const Key('edit-activity-rpe'),
            icon: PhosphorIconsRegular.gauge,
            label: _rpe == null
                ? 'How did that run feel?'
                : '$_rpe · ${kRpeLevels[_rpe! - 1].$1}',
            muted: _rpe == null,
            onTap: _pickRpe,
          ),
          const SizedBox(height: 12),
          _field(
            c,
            key: const Key('edit-activity-notes'),
            controller: _notes,
            hint: 'Jot down private notes here. Only you can see these.',
            maxLength: 2000,
            minLines: 2,
            maxLines: 6,
            prefixIcon: PhosphorIconsRegular.lockSimple,
          ),
          if (_shoes.isNotEmpty || _shoeId != null) ...[
            const SizedBox(height: 12),
            _rowTile(
              c,
              key: const Key('edit-activity-shoes'),
              icon: PhosphorIconsRegular.sneaker,
              label: _shoeLabel ?? 'Add the shoes you ran in',
              muted: _shoeLabel == null,
              onTap: _pickShoe,
            ),
          ],
          const SizedBox(height: 12),
          _switchTile(
            c,
            key: const Key('edit-activity-race'),
            title: 'Race',
            subtitle: 'Adds this run to your race history.',
            value: _isRace,
            onChanged: (v) => setState(() => _isRace = v),
          ),
          _sectionHeader(c, 'Visibility'),
          _rowTile(
            c,
            key: const Key('edit-activity-visibility'),
            icon: visibilityIcon(_visibility),
            caption: 'Who can see',
            label: _visibility.label,
            onTap: _pickVisibility,
          ),
          _sectionHeader(c, 'Mute activity'),
          _switchTile(
            c,
            key: const Key('edit-activity-mute'),
            title: "Don't show in feeds",
            subtitle: _visibility == RunVisibility.onlyMe
                ? 'Only you can see this run, so it never reaches a feed.'
                : "Followers won't see it in their feed. It stays on your profile.",
            value: _hideFromFeed || _visibility == RunVisibility.onlyMe,
            onChanged: _visibility == RunVisibility.onlyMe
                ? null
                : (v) => setState(() => _hideFromFeed = v),
          ),
          if (_dirty) ...[
            const SizedBox(height: 24),
            OutlinedButton(
              key: const Key('edit-activity-discard'),
              onPressed: _saving ? null : _discard,
              style: OutlinedButton.styleFrom(
                foregroundColor: c.textPrimary,
                side: BorderSide(color: c.border),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(28),
                ),
              ),
              child: const Text(
                'Discard unsaved changes',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String? get _shoeLabel {
    for (final s in _shoes) {
      if (s.id == _shoeId) return s.label;
    }
    return null;
  }

  Widget _saveBar(AppColors c) {
    final enabled = _dirty && !_saving;
    return Container(
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        12 + MediaQuery.paddingOf(context).bottom,
      ),
      decoration: BoxDecoration(
        color: c.background.withValues(alpha: 0.92),
        border: Border(top: BorderSide(color: c.divider)),
      ),
      child: Semantics(
        button: true,
        enabled: enabled,
        label: 'Save activity',
        child: GestureDetector(
          key: const Key('edit-activity-save'),
          onTap: enabled ? _save : null,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 150),
            opacity: enabled ? 1 : 0.4,
            child: Container(
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                gradient: c.heroGradient,
                borderRadius: BorderRadius.circular(28),
              ),
              child: _saving
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: c.onAccent,
                      ),
                    )
                  : ExcludeSemantics(
                      child: Text(
                        'Save Activity',
                        style: TextStyle(
                          color: c.onAccent,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  /// Loading placeholder shaped like the form, so nothing jumps when it fills.
  Widget _skeleton(AppColors c) {
    Widget block(double h, {double? w}) => Container(
      width: w ?? double.infinity,
      height: h,
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: c.textPrimary.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.divider),
      ),
    );
    return Semantics(
      label: 'Loading your run',
      excludeSemantics: true,
      child: Padding(
        key: const Key('edit-activity-skeleton'),
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            block(52),
            block(104),
            const SizedBox(height: 16),
            block(22, w: 90),
            block(52),
            block(88),
            block(52),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(AppColors c, String text) => Padding(
    padding: const EdgeInsets.only(top: 28, bottom: 12),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w800,
        color: c.textPrimary,
      ),
    ),
  );

  Widget _field(
    AppColors c, {
    required Key key,
    required TextEditingController controller,
    required String hint,
    required int maxLength,
    int minLines = 1,
    int maxLines = 1,
    TextStyle? textStyle,
    IconData? prefixIcon,
  }) {
    final style = textStyle ?? TextStyle(fontSize: 15, color: c.textPrimary);
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: c.border),
    );
    return TextField(
      key: key,
      controller: controller,
      minLines: minLines,
      maxLines: maxLines,
      maxLength: maxLength,
      maxLengthEnforcement: MaxLengthEnforcement.enforced,
      textCapitalization: TextCapitalization.sentences,
      keyboardType: maxLines > 1 ? TextInputType.multiline : TextInputType.text,
      cursorColor: c.accent,
      style: style,
      decoration: InputDecoration(
        counterText: '',
        hintText: hint,
        hintMaxLines: 3,
        hintStyle: style.copyWith(
          color: c.textTertiary,
          fontWeight: FontWeight.w400,
        ),
        filled: true,
        fillColor: c.surface.withValues(alpha: 0.35),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        prefixIcon: prefixIcon == null
            ? null
            : Padding(
                padding: const EdgeInsets.only(left: 12, right: 8),
                child: Icon(prefixIcon, size: 20, color: c.textTertiary),
              ),
        prefixIconConstraints: const BoxConstraints(minWidth: 0),
        enabledBorder: border,
        border: border,
        focusedBorder: border.copyWith(borderSide: BorderSide(color: c.accent)),
      ),
    );
  }

  Widget _rowTile(
    AppColors c, {
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    String? caption,
    bool muted = false,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Ink(
          decoration: glassCardDecoration(
            c,
            borderRadius: BorderRadius.circular(10),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Icon(icon, size: 20, color: c.textTertiary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (caption != null)
                      Text(
                        caption,
                        style: TextStyle(fontSize: 11.5, color: c.textTertiary),
                      ),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: muted ? FontWeight.w400 : FontWeight.w600,
                        color: muted ? c.textTertiary : c.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                PhosphorIconsRegular.caretDown,
                size: 18,
                color: c.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _switchTile(
    AppColors c, {
    required Key key,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    return Container(
      decoration: glassCardDecoration(
        c,
        borderRadius: BorderRadius.circular(10),
      ),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: onChanged == null ? c.textTertiary : c.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 12.5, color: c.textSecondary),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            key: key,
            value: value,
            onChanged: onChanged == null
                ? null
                : (v) {
                    HapticFeedback.selectionClick();
                    onChanged(v);
                  },
            activeThumbColor: c.accent,
          ),
        ],
      ),
    );
  }
}

/// The icon for a [RunVisibility], shared with the Activity screen.
IconData visibilityIcon(RunVisibility v) => switch (v) {
  RunVisibility.everyone => PhosphorIconsRegular.globeHemisphereWest,
  RunVisibility.followers => PhosphorIconsRegular.usersThree,
  RunVisibility.onlyMe => PhosphorIconsRegular.lockSimple,
};

class _RpeBadge extends StatelessWidget {
  final int value;
  const _RpeBadge({required this.value});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = value <= 3
        ? c.success
        : value <= 6
        ? c.workoutTempo
        : c.danger;
    return Container(
      width: 32,
      height: 32,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '$value',
        style: TextStyle(
          color: color,
          fontWeight: FontWeight.w800,
          fontSize: 14,
        ),
      ),
    );
  }
}
