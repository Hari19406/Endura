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
              itemBuilder: (context, i) => AthleteRow(athlete: _people![i]),
            ),
    );
  }
}

/// A single tappable athlete row (avatar, display name, location).
/// [followsYou] shows a compact "Follows you" pill next to the name.
/// With [onToggleFollow] set, an inline Follow / Following button replaces the
/// chevron; [followBusy] shows a spinner on it and ignores taps.
class AthleteRow extends StatelessWidget {
  final AthleteProfile athlete;
  final bool followsYou;
  final bool isFollowing;
  final bool followBusy;
  final VoidCallback? onToggleFollow;
  const AthleteRow({
    super.key,
    required this.athlete,
    this.followsYou = false,
    this.isFollowing = false,
    this.followBusy = false,
    this.onToggleFollow,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ListTile(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => AthleteProfileScreen(athleteId: athlete.id),
        ),
      ),
      leading: AthleteAvatar(athlete: athlete, radius: 20),
      title: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Flexible(
            child: Text(
              athlete.name,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: c.textPrimary,
              ),
            ),
          ),
          if (followsYou) ...[const SizedBox(width: 8), const FollowsYouPill()],
        ],
      ),
      subtitle: athlete.location != null
          ? Text(
              athlete.location!,
              style: TextStyle(color: c.textTertiary, fontSize: 12),
            )
          : null,
      trailing: onToggleFollow == null
          ? Icon(PhosphorIconsRegular.caretRight, color: c.textFaint, size: 20)
          : _RowFollowButton(
              key: ValueKey('follow-${athlete.id}'),
              name: athlete.name,
              isFollowing: isFollowing,
              busy: followBusy,
              onTap: onToggleFollow!,
            ),
    );
  }
}

/// Compact Follow / Following button for [AthleteRow] — same look as the
/// profile header's (accent fill to follow, outlined once following).
class _RowFollowButton extends StatelessWidget {
  final String name;
  final bool isFollowing;
  final bool busy;
  final VoidCallback onTap;
  const _RowFollowButton({
    super.key,
    required this.name,
    required this.isFollowing,
    required this.busy,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fg = isFollowing ? c.textPrimary : c.onAccent;
    return Semantics(
      button: true,
      enabled: !busy,
      label: isFollowing ? 'Unfollow $name' : 'Follow $name',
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
            color: isFollowing ? c.surface : c.accent,
            border: Border.all(color: isFollowing ? c.border : c.accent),
            borderRadius: BorderRadius.circular(10),
          ),
          child: busy
              ? SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                )
              : Text(
                  isFollowing ? 'Following' : 'Follow',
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
          fontSize: 10,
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
