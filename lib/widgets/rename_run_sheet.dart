// lib/widgets/rename_run_sheet.dart
//
// Compact sheet for renaming a run that's already saved — opened from the
// History tab (long-press a card) and the Activity screen (tap the title).
// Writes the local row first, then pushes the edit to the cloud row in the
// background. Pops the saved title, or null when nothing changed.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'tappable.dart';

import '../services/analytics_service.dart';
import '../services/cloud_sync_service.dart';
import '../theme/app_colors.dart';
import '../utils/database_service.dart';
import '../utils/run_title.dart';
import 'glass_surface.dart';

/// Opens the rename sheet for the local run [runId]. Returns the new title
/// once it's saved locally, or null if the athlete cancelled or kept the name.
Future<String?> showRenameRunSheet(
  BuildContext context, {
  required int runId,
  required String currentTitle,
  required String surface,
}) {
  HapticFeedback.selectionClick();
  return showGlassBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _RenameRunSheet(
      runId: runId,
      currentTitle: currentTitle,
      surface: surface,
    ),
  );
}

class _RenameRunSheet extends StatefulWidget {
  final int runId;
  final String currentTitle;
  final String surface;

  const _RenameRunSheet({
    required this.runId,
    required this.currentTitle,
    required this.surface,
  });

  @override
  State<_RenameRunSheet> createState() => _RenameRunSheetState();
}

class _RenameRunSheetState extends State<_RenameRunSheet> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.currentTitle)
        ..selection = TextSelection(
          baseOffset: 0,
          extentOffset: widget.currentTitle.length,
        );
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? get _cleaned => RunTitle.normalize(_controller.text);

  bool get _canSave =>
      !_busy && _cleaned != null && _cleaned != widget.currentTitle;

  Future<void> _save() async {
    final title = _cleaned;
    if (title == null) return;
    if (title == widget.currentTitle) {
      Navigator.pop(context);
      return;
    }
    setState(() => _busy = true);
    final ok = await DatabaseService.instance.updateRunTitle(
      widget.runId,
      title,
    );
    if (!mounted) return;
    if (!ok) {
      setState(() => _busy = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Couldn't rename this run")));
      return;
    }
    // A run that hasn't uploaded yet carries the new title on its local row,
    // so the cloud write is best-effort and never blocks the sheet.
    unawaited(CloudSyncService.instance.updateRunTitle(widget.runId, title));
    Analytics.capture('run_renamed', properties: {'surface': widget.surface});
    HapticFeedback.lightImpact();
    Navigator.pop(context, title);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 18,
        bottom: MediaQuery.of(context).viewInsets.bottom + 18,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Rename run',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            autofocus: true,
            maxLength: RunTitle.maxLength,
            maxLines: 1,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) {
              if (_canSave) _save();
            },
            cursorColor: c.accent,
            style: TextStyle(fontSize: 15, color: c.textPrimary),
            decoration: InputDecoration(
              isDense: true,
              counterText: '',
              hintText: 'Name your run',
              hintStyle: TextStyle(fontSize: 15, color: c.textTertiary),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 12,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: c.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: c.accent),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '${_controller.text.length}/${RunTitle.maxLength}',
                    style: TextStyle(
                      fontSize: 11,
                      color: c.textTertiary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              Flexible(
                flex: 2,
                // Cancel and Save stack on two lines when large text leaves
                // no room for them side by side.
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  children: [
                    TextButton(
                      onPressed: _busy ? null : () => Navigator.pop(context),
                      child: Text(
                        'Cancel',
                        style: TextStyle(color: c.textSecondary),
                      ),
                    ),
                    Opacity(
                      opacity: _canSave ? 1 : 0.4,
                      child: Tappable(
                        key: const Key('rename-save'),
                        onTap: _canSave ? _save : null,
                        minHeight: 48,
                        alignment: Alignment.center,
                        semanticLabel: 'Save',
                        borderRadius: BorderRadius.circular(28),
                        padding: const EdgeInsets.symmetric(horizontal: 22),
                        decoration: BoxDecoration(
                          gradient: c.heroGradient,
                          borderRadius: BorderRadius.circular(28),
                        ),
                        child: Container(
                          child: _busy
                              ? SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: c.onAccent,
                                  ),
                                )
                              : Text(
                                  'Save',
                                  style: TextStyle(
                                    color: c.onAccent,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
