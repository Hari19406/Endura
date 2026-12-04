// lib/widgets/athlete_profile_header.dart
//
// Strava-style identity header shared by the You tab (self) and
// AthleteProfileScreen (self or another athlete): avatar, name, location, bio,
// follower / following / activity counts, and the primary action button
// (Edit Profile for self, Follow / Requested / Following for others).

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../models/athlete_profile.dart';
import '../screens/athlete_list_screen.dart' show AthleteAvatar, FollowsYouPill;
import '../services/revenue_cat_service.dart';
import '../services/social_service.dart' show FollowState;
import '../theme/app_colors.dart';
import 'tappable.dart';

/// Compact "PRO" pill shown next to a Pro athlete's name.
class _ProBadge extends StatelessWidget {
  const _ProBadge();

  @override
  Widget build(BuildContext context) {
    final gold = context.colors.premiumGold;
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: gold.withValues(alpha: 0.10),
          border: Border.all(color: gold),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(PhosphorIconsFill.sparkle, size: 11, color: gold),
            const SizedBox(width: 3),
            Text(
              'PRO',
              style: TextStyle(
                color: gold,
                fontSize: 11,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AthleteProfileHeader extends StatelessWidget {
  final AthleteProfile profile;
  final SocialCounts counts;
  final bool isSelf;

  /// Other-athlete only.
  final FollowState followState;
  final VoidCallback? onToggleFollow;

  /// Self only.
  final VoidCallback? onEditProfile;

  /// Activity count shown in the social bar. Self: the local run count;
  /// others: the profile's synced total_runs when null.
  final int? activityCount;

  final VoidCallback? onTapFollowers;
  final VoidCallback? onTapFollowing;

  final EdgeInsets padding;

  /// False when the follower / following counts couldn't be read: they show
  /// "–" instead of a made-up zero.
  final bool countsKnown;

  /// Other-athlete only: they follow you ("Follows you" + "Follow back").
  final bool followsYou;

  /// "Followed by Mira + 2 others you follow".
  final String? followedBy;

  /// You blocked them: the action button becomes Unblock.
  final bool isBlocked;
  final VoidCallback? onUnblock;

  const AthleteProfileHeader({
    super.key,
    required this.profile,
    required this.counts,
    required this.isSelf,
    this.followState = FollowState.none,
    this.onToggleFollow,
    this.onEditProfile,
    this.activityCount,
    this.onTapFollowers,
    this.onTapFollowing,
    this.padding = const EdgeInsets.fromLTRB(24, 8, 24, 16),
    this.countsKnown = true,
    this.followsYou = false,
    this.followedBy,
    this.isBlocked = false,
    this.onUnblock,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final p = profile;
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AthleteAvatar(athlete: p, radius: 34),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            p.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: c.textPrimary,
                              letterSpacing: -0.5,
                            ),
                          ),
                        ),
                        if (!p.isPublic) ...[
                          const SizedBox(width: 6),
                          Icon(
                            PhosphorIconsFill.lock,
                            key: const Key('profile-private-lock'),
                            size: 15,
                            color: c.textTertiary,
                          ),
                        ],
                        // Own profile follows the live entitlement (updates the
                        // moment a purchase/expiry lands); other athletes use
                        // the synced profiles.is_pro flag.
                        if (isSelf)
                          ValueListenableBuilder<bool>(
                            valueListenable: RevenueCatService.isProNotifier,
                            builder: (_, isPro, _) => isPro
                                ? const _ProBadge()
                                : const SizedBox.shrink(),
                          )
                        else if (p.isSubscribed)
                          const _ProBadge(),
                      ],
                    ),
                    if (p.location != null) ...[
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Icon(
                            PhosphorIconsRegular.mapPin,
                            size: 13,
                            color: c.textTertiary,
                          ),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(
                              p.location!,
                              style: TextStyle(
                                fontSize: 12,
                                color: c.textTertiary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (p.bio != null && p.bio!.trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              p.bio!.trim(),
              style: TextStyle(
                fontSize: 13,
                color: c.textSecondary,
                height: 1.4,
              ),
            ),
          ],
          if (followsYou) ...[
            const SizedBox(height: 10),
            const FollowsYouPill(),
          ],
          if (followedBy != null) ...[
            const SizedBox(height: 8),
            Text(
              followedBy!,
              key: const Key('profile-followed-by'),
              style: TextStyle(fontSize: 12, color: c.textTertiary),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              _StatCell(
                value: countsKnown ? counts.followers.toString() : '–',
                label: 'Followers',
                onTap: onTapFollowers,
              ),
              _StatCell(
                value: countsKnown ? counts.following.toString() : '–',
                label: 'Following',
                onTap: onTapFollowing,
              ),
              _StatCell(
                value: (activityCount ?? p.totalRuns).toString(),
                label: 'Activities',
              ),
            ],
          ),
          const SizedBox(height: 14),
          _actionButton(context),
        ],
      ),
    );
  }

  Widget _actionButton(BuildContext context) {
    final c = context.colors;
    if (isBlocked) {
      return Tappable(
        key: const Key('profile-unblock-button'),
        onTap: onUnblock,
        semanticLabel: 'Unblock ${profile.name}',
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: c.surface,
          border: Border.all(color: c.border),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          'Unblock',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: c.textPrimary,
          ),
        ),
      );
    }
    if (isSelf) {
      return Tappable(
        key: const Key('profile-edit-button'),
        onTap: onEditProfile,
        semanticLabel: 'Edit profile',
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: c.surface,
          border: Border.all(color: c.border),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          'Edit Profile',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: c.textPrimary,
          ),
        ),
      );
    }
    final filled = followState == FollowState.none;
    final label = switch (followState) {
      FollowState.following => 'Following',
      FollowState.requested => 'Requested',
      FollowState.none => followsYou ? 'Follow back' : 'Follow',
    };
    return Tappable(
      key: const Key('profile-follow-button'),
      onTap: onToggleFollow,
      semanticLabel: switch (followState) {
        FollowState.following => 'Following. Tap to unfollow',
        FollowState.requested => 'Follow requested. Tap to cancel',
        FollowState.none => followsYou ? 'Follow back' : 'Follow',
      },
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: filled ? c.accent : c.surface,
        border: Border.all(color: filled ? c.accent : c.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: filled ? c.onAccent : c.textPrimary,
        ),
      ),
    );
  }
}

class _StatCell extends StatelessWidget {
  final String value;
  final String label;
  final VoidCallback? onTap;
  const _StatCell({required this.value, required this.label, this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final column = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: c.textPrimary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 2),
        Text(label, style: TextStyle(fontSize: 12, color: c.textTertiary)),
      ],
    );
    // "Followers, 12" — read as one item; a button when it opens a list.
    return Expanded(
      child: onTap == null
          ? Semantics(
              label: '$label, $value',
              excludeSemantics: true,
              child: column,
            )
          : Tappable(
              key: Key('profile-stat-${label.toLowerCase()}'),
              onTap: onTap,
              semanticLabel: '$label, $value',
              child: column,
            ),
    );
  }
}
