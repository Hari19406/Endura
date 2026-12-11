// lib/widgets/run_comments_sheet.dart
//
// Draggable bottom sheet of comments on a feed run. Returns the resulting
// comment count so the caller can refresh the badge on RunFeedCard.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../models/activity_comment.dart';
import '../models/athlete_profile.dart';
import '../screens/athlete_list_screen.dart' show AthleteAvatar;
import '../screens/athlete_profile_screen.dart';
import '../services/run_photo_service.dart' show ReportReason, ReportResult;
import '../services/social_service.dart';
import '../theme/app_colors.dart';
import '../utils/date_format_utils.dart';
import 'glass_surface.dart';
import 'report_run_sheet.dart';

/// The comment reads and writes the sheet uses. The app uses
/// [SocialService.instance]; tests pass their own.
class RunCommentsApi {
  final Future<List<ActivityComment>> Function(int runId) load;
  final Future<ActivityComment?> Function(int runId, String text) post;
  final Future<bool> Function(String commentId) delete;
  final Future<ReportResult> Function(String commentId, ReportReason reason)
  report;
  final String? Function() currentUserId;

  const RunCommentsApi({
    required this.load,
    required this.post,
    required this.delete,
    required this.report,
    required this.currentUserId,
  });

  factory RunCommentsApi.live() {
    final s = SocialService.instance;
    return RunCommentsApi(
      load: s.loadComments,
      post: s.postComment,
      delete: s.deleteComment,
      report: s.reportComment,
      currentUserId: () => s.currentUserId,
    );
  }
}

/// Longest comment the database accepts.
const int kCommentMaxLength = 2000;

/// Opens the comments sheet for [runId]. Resolves to the final comment count
/// once the sheet is dismissed (>= [initialCount]).
Future<int> showRunCommentsSheet(
  BuildContext context, {
  required int runId,
  int initialCount = 0,
  RunCommentsApi? api,
}) async {
  final result = await showGlassBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _RunCommentsSheet(
      runId: runId,
      initialCount: initialCount,
      api: api ?? RunCommentsApi.live(),
    ),
  );
  return result ?? initialCount;
}

class _RunCommentsSheet extends StatefulWidget {
  final int runId;
  final int initialCount;
  final RunCommentsApi api;
  const _RunCommentsSheet({
    required this.runId,
    required this.initialCount,
    required this.api,
  });

  @override
  State<_RunCommentsSheet> createState() => _RunCommentsSheetState();
}

class _RunCommentsSheetState extends State<_RunCommentsSheet> {
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();

  List<ActivityComment> _comments = [];
  bool _loading = true;
  bool _loadFailed = false;
  bool _sending = false;

  RunCommentsApi get _api => widget.api;

  int get _count => _comments.length;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loadFailed) {
      setState(() {
        _loadFailed = false;
        _loading = true;
      });
    }
    try {
      final list = await _api.load(widget.runId);
      if (!mounted) return;
      setState(() {
        _comments = list;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    HapticFeedback.lightImpact();

    // Optimistic row.
    final optimistic = ActivityComment(
      id: 'local-${DateTime.now().microsecondsSinceEpoch}',
      runId: widget.runId,
      userId: 'me',
      comment: text,
      createdAt: DateTime.now().toUtc(),
      displayName: 'You',
    );
    setState(() {
      _comments = [..._comments, optimistic];
      _controller.clear();
    });
    _jumpToBottom();

    ActivityComment? saved;
    try {
      saved = await _api.post(widget.runId, text);
    } catch (_) {
      saved = null;
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (saved != null) {
        // Swap the optimistic row for the persisted one.
        final i = _comments.indexWhere((c) => c.id == optimistic.id);
        if (i != -1) _comments[i] = saved;
      } else {
        // Roll back and restore the draft.
        _comments = _comments.where((c) => c.id != optimistic.id).toList();
        _controller.text = text;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text("Couldn't post your comment.")),
          );
      }
    });
  }

  Future<void> _deleteComment(ActivityComment comment) async {
    HapticFeedback.lightImpact();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        backgroundColor: context.colors.surface,
        title: Text(
          'Delete comment?',
          style: TextStyle(color: context.colors.textPrimary),
        ),
        content: Text(
          "This can't be undone.",
          style: TextStyle(color: context.colors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              HapticFeedback.heavyImpact();
              Navigator.pop(dctx, true);
            },
            child: Text(
              'Delete',
              style: TextStyle(color: context.colors.danger),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final ok = await _api.delete(comment.id);
    if (!mounted) return;
    if (ok) {
      setState(() {
        _comments = _comments.where((c) => c.id != comment.id).toList();
      });
    } else {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text("Couldn't delete that comment.")),
        );
    }
  }

  Future<void> _reportComment(ActivityComment comment) async {
    final reason = await showReportRunSheet(
      context,
      keyPrefix: 'comment-report-reason',
      title: 'Report comment',
    );
    if (reason == null || !mounted) return;
    final result = await _api.report(comment.id, reason);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(switch (result) {
            ReportResult.reported => "Thanks. We'll review this comment.",
            ReportResult.alreadyReported =>
              "You've already reported this comment.",
            ReportResult.failed => "Couldn't send the report. Try again.",
          }),
        ),
      );
  }

  void _jumpToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.7,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, sheetScroll) {
        return Container(
          // Background + rim come from the GlassSheet wrapper.
          decoration: const BoxDecoration(
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            children: [
              _grabber(),
              _header(),
              Divider(height: 1, color: context.colors.border),
              Expanded(child: _body(sheetScroll)),
              _composer(),
            ],
          ),
        );
      },
    );
  }

  Widget _grabber() => Container(
    margin: const EdgeInsets.only(top: 10, bottom: 6),
    width: 40,
    height: 4,
    decoration: BoxDecoration(
      color: context.colors.border,
      borderRadius: BorderRadius.circular(2),
    ),
  );

  Widget _header() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
    child: Row(
      children: [
        Text(
          _count > 0 ? 'Comments · $_count' : 'Comments',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: context.colors.textPrimary,
            letterSpacing: -0.3,
          ),
        ),
        const Spacer(),
        IconButton(
          key: const Key('comments-close'),
          tooltip: 'Close',
          icon: Icon(
            PhosphorIconsRegular.x,
            color: context.colors.textSecondary,
            size: 22,
          ),
          onPressed: () => Navigator.pop(context, _count),
        ),
      ],
    ),
  );

  Widget _body(ScrollController sheetScroll) {
    if (_loading) {
      return Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: context.colors.chartAccent,
          ),
        ),
      );
    }
    if (_loadFailed) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                PhosphorIconsRegular.wifiSlash,
                size: 32,
                color: context.colors.textTertiary,
              ),
              const SizedBox(height: 10),
              Text(
                "Couldn't load the comments.",
                key: const Key('comments-load-error'),
                style: TextStyle(
                  fontSize: 13,
                  color: context.colors.textSecondary,
                ),
              ),
              TextButton(
                key: const Key('comments-retry'),
                style: TextButton.styleFrom(minimumSize: const Size(96, 48)),
                onPressed: _load,
                child: Text(
                  'Try again',
                  style: TextStyle(color: context.colors.textPrimary),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (_comments.isEmpty) {
      return SingleChildScrollView(
        controller: sheetScroll,
        physics: const AlwaysScrollableScrollPhysics(),
        child: Padding(
          padding: EdgeInsets.fromLTRB(32, 64, 32, 32),
          child: Column(
            children: [
              Icon(
                PhosphorIconsRegular.chatCircle,
                size: 34,
                color: context.colors.textTertiary,
              ),
              SizedBox(height: 14),
              Text(
                'No comments yet.\nBe the first to leave one!',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: context.colors.textSecondary,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      );
    }
    final me = _api.currentUserId();
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      itemCount: _comments.length,
      itemBuilder: (context, i) {
        final comment = _comments[i];
        // Not the still-sending optimistic row — that has no real id yet.
        final isOwn =
            me != null &&
            comment.userId == me &&
            !comment.id.startsWith('local-');
        final pending = comment.id.startsWith('local-');
        return _CommentTile(
          comment: comment,
          onDelete: isOwn ? () => _deleteComment(comment) : null,
          onReport: isOwn || pending ? null : () => _reportComment(comment),
          onOpenProfile: isOwn || pending
              ? null
              : () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        AthleteProfileScreen(athleteId: comment.userId),
                  ),
                ),
        );
      },
    );
  }

  Widget _composer() {
    return SafeArea(
      top: false,
      child: Container(
        padding: EdgeInsets.fromLTRB(
          12,
          8,
          8,
          8 + MediaQuery.of(context).viewInsets.bottom,
        ),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: context.colors.border)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: TextField(
                controller: _controller,
                focusNode: _focus,
                minLines: 1,
                maxLines: 4,
                maxLength: kCommentMaxLength,
                // The count appears only when you are close to the limit.
                buildCounter:
                    (
                      context, {
                      required currentLength,
                      required isFocused,
                      required maxLength,
                    }) => maxLength != null && currentLength >= maxLength * 0.8
                    ? Text(
                        '$currentLength/$maxLength',
                        style: TextStyle(
                          fontSize: 12,
                          color: context.colors.textTertiary,
                        ),
                      )
                    : null,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                style: TextStyle(
                  color: context.colors.textPrimary,
                  fontSize: 14,
                ),
                cursorColor: context.colors.chartAccent,
                decoration: InputDecoration(
                  hintText: 'Add a comment…',
                  hintStyle: TextStyle(
                    color: context.colors.textTertiary,
                    fontSize: 14,
                  ),
                  filled: true,
                  fillColor: context.colors.surfaceAlt,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(20),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            IconButton(
              key: const Key('comments-send'),
              tooltip: 'Send comment',
              icon: _sending
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: context.colors.chartAccent,
                      ),
                    )
                  : Icon(
                      PhosphorIconsRegular.paperPlaneRight,
                      color: context.colors.chartAccent,
                    ),
              onPressed: _sending ? null : _send,
            ),
          ],
        ),
      ),
    );
  }
}

class _CommentTile extends StatelessWidget {
  final ActivityComment comment;

  /// Non-null only for the signed-in user's own comment — shows the delete
  /// affordance.
  final VoidCallback? onDelete;

  /// Non-null for other people's comments: report it.
  final VoidCallback? onReport;

  /// Non-null for other people's comments: open their profile.
  final VoidCallback? onOpenProfile;

  const _CommentTile({
    required this.comment,
    this.onDelete,
    this.onReport,
    this.onOpenProfile,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final avatar = AthleteAvatar(
      athlete: AthleteProfile(
        id: comment.userId,
        displayName: comment.displayName,
        avatarUrl: comment.avatarUrl,
      ),
      radius: 16,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (onOpenProfile == null)
            avatar
          else
            Semantics(
              button: true,
              label: "Open ${comment.displayName}'s profile",
              excludeSemantics: true,
              child: GestureDetector(
                key: ValueKey('comment-avatar-${comment.id}'),
                behavior: HitTestBehavior.opaque,
                onTap: onOpenProfile,
                child: avatar,
              ),
            ),
          const SizedBox(width: 10),
          Expanded(
            // One item for a screen reader: "Name, 2h ago. The comment."
            child: MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          comment.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        relativeTime(comment.createdAt),
                        style: TextStyle(fontSize: 11, color: c.textTertiary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    comment.comment,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: c.textSecondary,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (onDelete != null)
            IconButton(
              key: ValueKey('comment-delete-${comment.id}'),
              icon: Icon(
                PhosphorIconsRegular.trash,
                size: 18,
                color: c.textTertiary,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              tooltip: 'Delete comment',
              onPressed: onDelete,
            ),
          if (onReport != null)
            IconButton(
              key: ValueKey('comment-report-${comment.id}'),
              icon: Icon(
                PhosphorIconsRegular.flag,
                size: 18,
                color: c.textTertiary,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              tooltip: 'Report comment',
              onPressed: onReport,
            ),
        ],
      ),
    );
  }
}
