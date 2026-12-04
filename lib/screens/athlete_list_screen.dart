// lib/screens/athlete_list_screen.dart
//
// Reusable athlete list — used for followers, following, and search results.
// Tapping a row opens that athlete's profile.

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../models/athlete_profile.dart';
import '../services/social_service.dart';
import '../theme/app_colors.dart';
import 'athlete_profile_screen.dart';
import '../widgets/ambient_scaffold.dart';

enum AthleteListMode { followers, following }

class AthleteListScreen extends StatefulWidget {
  final String userId;
  final AthleteListMode mode;

  /// Test seam: replaces [SocialService.followers] / [SocialService.following]
  /// so widget tests can drive the loading / empty / error / populated states.
  @visibleForTesting
  final Future<List<AthleteProfile>> Function()? peopleLoader;

  const AthleteListScreen({
    super.key,
    required this.userId,
    required this.mode,
    this.peopleLoader,
  });

  @override
  State<AthleteListScreen> createState() => _AthleteListScreenState();
}

class _AthleteListScreenState extends State<AthleteListScreen> {
  List<AthleteProfile>? _people;
  bool _failed = false;
  final Set<String> _removing = {};

  /// Your own followers list: each row gets a Remove button.
  bool get _canRemove =>
      widget.mode == AthleteListMode.followers &&
      widget.userId == SocialService.instance.currentUserId;

  Future<void> _remove(AthleteProfile a) async {
    final c = context.colors;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: c.surface,
        title: Text(
          'Remove follower?',
          style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w700),
        ),
        content: Text(
          "${a.name} won't be told they were removed. They'll need to "
          'follow you again to see your private activity.',
          style: TextStyle(color: c.textSecondary, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Cancel', style: TextStyle(color: c.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              'Remove',
              style: TextStyle(color: c.danger, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _removing.add(a.id));
    final removed = await SocialService.instance.removeFollower(a.id);
    if (!mounted) return;
    setState(() {
      _removing.remove(a.id);
      if (removed) _people?.removeWhere((p) => p.id == a.id);
    });
    if (!removed) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("Couldn't remove ${a.name}. Try again.")),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_failed) setState(() => _failed = false);
    final s = SocialService.instance;
    try {
      final people = widget.peopleLoader != null
          ? await widget.peopleLoader!()
          : widget.mode == AthleteListMode.followers
          ? await s.followers(widget.userId)
          : await s.following(widget.userId);
      if (mounted) setState(() => _people = people);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final title = widget.mode == AthleteListMode.followers
        ? 'Followers'
        : 'Following';
    return AmbientScaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Text(
          title,
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: c.textPrimary,
            fontSize: 18,
          ),
        ),
      ),
      body: _failed
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    "Couldn't load ${title.toLowerCase()}.",
                    style: TextStyle(color: c.textTertiary),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _load,
                    child: Text(
                      'Retry',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            )
          : _people == null
          ? const Center(child: CircularProgressIndicator())
          : _people!.isEmpty
          ? Center(
              child: Text(
                'Nobody here yet.',
                style: TextStyle(color: c.textTertiary),
              ),
            )
          : ListView.separated(
              itemCount: _people!.length,
              separatorBuilder: (_, _) => Divider(height: 1, color: c.divider),
              itemBuilder: (context, i) {
                final a = _people![i];
                return AthleteRow(
                  athlete: a,
                  onRemove: _canRemove ? () => _remove(a) : null,
                  removeBusy: _removing.contains(a.id),
                );
              },
            ),
    );
  }
}

/// A single tappable athlete row (avatar, display name, location; a lock for
/// a private athlete). [followsYou] shows a compact "Follows you" pill.
/// With [onToggleFollow] set, an inline Follow / Requested / Following button
/// replaces the chevron; [followBusy] shows a spinner on it and ignores taps.
/// With [onRemove] set (your own followers list), a Remove button does.
class AthleteRow extends StatelessWidget {
  final AthleteProfile athlete;
  final bool followsYou;
  final FollowState followState;
  final bool followBusy;
  final VoidCallback? onToggleFollow;
  final VoidCallback? onRemove;
  final bool removeBusy;

  /// Line under the name explaining why they're suggested; replaces the
  /// location line when set.
  final String? reason;

  /// Search text to show in bold inside the name.
  final String? highlight;

  /// Called just before the profile opens (e.g. to remember a search pick).
  final VoidCallback? onOpened;

  /// Shows an ✕ instead of the Follow button (RECENT rows).
  final VoidCallback? onDismiss;

  const AthleteRow({
    super.key,
    required this.athlete,
    this.followsYou = false,
    this.followState = FollowState.none,
    this.followBusy = false,
    this.onToggleFollow,
    this.onRemove,
    this.removeBusy = false,
    this.reason,
    this.highlight,
    this.onOpened,
    this.onDismiss,
  });

  /// [name] with the first case-insensitive match of [query] in bold.
  static TextSpan highlightedName(String name, String? query, TextStyle base) {
    final q = query?.trim() ?? '';
    final at = q.isEmpty ? -1 : name.toLowerCase().indexOf(q.toLowerCase());
    if (at < 0) return TextSpan(text: name, style: base);
    final bold = base.copyWith(fontWeight: FontWeight.w800);
    final light = base.copyWith(fontWeight: FontWeight.w500);
    return TextSpan(
      children: [
        if (at > 0) TextSpan(text: name.substring(0, at), style: light),
        TextSpan(text: name.substring(at, at + q.length), style: bold),
        if (at + q.length < name.length)
          TextSpan(text: name.substring(at + q.length), style: light),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ListTile(
      onTap: () {
        onOpened?.call();
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => AthleteProfileScreen(athleteId: athlete.id),
          ),
        );
      },
      leading: AthleteAvatar(athlete: athlete, radius: 20),
      title: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Flexible(
            child: Text.rich(
              highlightedName(
                athlete.name,
                highlight,
                TextStyle(fontWeight: FontWeight.w600, color: c.textPrimary),
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (!athlete.isPublic) ...[
            const SizedBox(width: 6),
            Icon(
              PhosphorIconsFill.lock,
              key: ValueKey('private-${athlete.id}'),
              size: 13,
              color: c.textTertiary,
            ),
          ],
          if (followsYou) ...[const SizedBox(width: 8), const FollowsYouPill()],
        ],
      ),
      subtitle: (reason ?? athlete.location) != null
          ? Text(
              (reason ?? athlete.location)!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: c.textTertiary, fontSize: 12),
            )
          : null,
      trailing: onDismiss != null
          ? IconButton(
              key: ValueKey('dismiss-${athlete.id}'),
              tooltip: 'Remove ${athlete.name} from recent',
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: Icon(
                PhosphorIconsRegular.x,
                size: 18,
                color: c.textTertiary,
              ),
              onPressed: onDismiss,
            )
          : onRemove != null
          ? _RowButton(
              key: ValueKey('remove-${athlete.id}'),
              label: 'Remove',
              semantics: 'Remove ${athlete.name} as a follower',
              filled: false,
              busy: removeBusy,
              onTap: onRemove!,
            )
          : onToggleFollow == null
          ? Icon(PhosphorIconsRegular.caretRight, color: c.textFaint, size: 20)
          : _RowButton(
              key: ValueKey('follow-${athlete.id}'),
              label: switch (followState) {
                FollowState.following => 'Following',
                FollowState.requested => 'Requested',
                FollowState.none => followsYou ? 'Follow back' : 'Follow',
              },
              semantics: switch (followState) {
                FollowState.following => 'Unfollow ${athlete.name}',
                FollowState.requested =>
                  'Cancel follow request to ${athlete.name}',
                FollowState.none =>
                  '${followsYou ? 'Follow back' : 'Follow'} ${athlete.name}',
              },
              filled: followState == FollowState.none,
              busy: followBusy,
              onTap: onToggleFollow!,
            ),
    );
  }
}

/// Compact row button for [AthleteRow] — same look as the profile header's
/// (accent fill for Follow, outlined for Requested / Following / Remove).
class _RowButton extends StatelessWidget {
  final String label;
  final String semantics;
  final bool filled;
  final bool busy;
  final VoidCallback onTap;
  const _RowButton({
    super.key,
    required this.label,
    required this.semantics,
    required this.filled,
    required this.busy,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fg = filled ? c.onAccent : c.textPrimary;
    return Semantics(
      button: true,
      enabled: !busy,
      label: semantics,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // While busy the button still swallows taps — a null handler would
        // let them fall through to the row and open the profile.
        onTap: busy ? () {} : onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 96,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: filled ? c.accent : c.surface,
            border: Border.all(color: filled ? c.accent : c.border),
            borderRadius: BorderRadius.circular(10),
          ),
          child: busy
              ? SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                )
              : Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
        ),
      ),
    );
  }
}

/// Compact, muted "Follows you" pill.
class FollowsYouPill extends StatelessWidget {
  const FollowsYouPill({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: c.surfaceAlt,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        'Follows you',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: c.textTertiary,
        ),
      ),
    );
  }
}

/// Circular avatar: network image when set, otherwise initials on a tinted disc.
class AthleteAvatar extends StatelessWidget {
  final AthleteProfile athlete;
  final double radius;
  const AthleteAvatar({super.key, required this.athlete, this.radius = 32});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final url = athlete.avatarUrl;
    if (url != null && url.isNotEmpty) {
      return CircleAvatar(
        radius: radius,
        backgroundColor: c.surfaceAlt,
        backgroundImage: NetworkImage(url),
      );
    }
    final initials = _initials(athlete.name);
    return CircleAvatar(
      radius: radius,
      backgroundColor: c.surfaceAlt,
      child: Text(
        initials,
        style: TextStyle(
          fontSize: radius * 0.7,
          fontWeight: FontWeight.w700,
          color: c.textSecondary,
        ),
      ),
    );
  }

  String _initials(String name) {
    final cleaned = name.replaceAll('@', '').trim();
    if (cleaned.isEmpty) return '?';
    final parts = cleaned.split(RegExp(r'\s+'));
    if (parts.length == 1) {
      return parts.first.characters.take(2).toString().toUpperCase();
    }
    return (parts.first.characters.first + parts.last.characters.first)
        .toUpperCase();
  }
}
