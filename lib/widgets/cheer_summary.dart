// Strava-style cheer line for the Feed card and Activity detail: up to three
// overlapping faces, then "You and 2 others cheered". Tapping it opens the
// full list of who cheered; each person opens their profile.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/athlete_profile.dart';
import '../screens/athlete_list_screen.dart' show AthleteAvatar;
import '../screens/athlete_profile_screen.dart';
import '../services/profile_service.dart';
import '../services/social_service.dart';
import '../theme/app_colors.dart';

/// "You and 2 others cheered" / "Mira and 1 other cheered" / "Be the first to
/// cheer". [others] are people other than the viewer (most recent first).
String cheerSummaryText({
  required int count,
  required bool viewerCheered,
  required List<AthleteProfile> others,
}) {
  if (count <= 0) return 'Be the first to cheer';
  String more(int n) => n == 1 ? '1 other' : '$n others';
  if (viewerCheered) {
    final rest = count - 1;
    return rest <= 0 ? 'You cheered' : 'You and ${more(rest)} cheered';
  }
  final lead = others.isNotEmpty ? others.first.name : null;
  if (lead == null) {
    return count == 1 ? '1 person cheered' : '$count people cheered';
  }
  return count == 1 ? '$lead cheered' : '$lead and ${more(count - 1)} cheered';
}

class CheerSummary extends StatelessWidget {
  final int count;
  final bool viewerCheered;
  final List<AthleteProfile> others;

  /// Opens the list of who cheered. Null when there's nothing to list.
  final VoidCallback? onTap;

  const CheerSummary({
    super.key,
    required this.count,
    required this.viewerCheered,
    required this.others,
    this.onTap,
  });

  static const double _faceSize = 24;
  static const double _overlap = 8;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = cheerSummaryText(
      count: count,
      viewerCheered: viewerCheered,
      others: others,
    );
    return ValueListenableBuilder<String?>(
      valueListenable: ProfileService.instance.myAvatarUrl,
      builder: (context, myAvatar, _) {
        // Up to three faces: you first when you cheered, then others.
        final faces = <Widget>[
          if (viewerCheered)
            _face(
              c,
              AthleteProfile(id: 'me', displayName: 'You', avatarUrl: myAvatar),
            ),
          for (final p in others.take(viewerCheered ? 2 : 3)) _face(c, p),
        ];
        final row = Row(
          children: [
            if (faces.isNotEmpty) ...[
              SizedBox(
                width: _faceSize + (faces.length - 1) * (_faceSize - _overlap),
                height: _faceSize,
                child: Stack(
                  children: [
                    for (var i = 0; i < faces.length; i++)
                      Positioned(
                        left: i * (_faceSize - _overlap),
                        child: faces[i],
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(
                text,
                key: const Key('cheer-summary-text'),
                // Two lines: "You and 2 others cheered" must stay readable at
                // large text sizes.
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: c.textSecondary),
              ),
            ),
          ],
        );
        if (onTap == null || count <= 0) {
          return Semantics(label: text, excludeSemantics: true, child: row);
        }
        return Semantics(
          button: true,
          label: '$text. Show who cheered',
          excludeSemantics: true,
          child: InkWell(
            key: const Key('cheer-summary'),
            borderRadius: BorderRadius.circular(8),
            onTap: () {
              HapticFeedback.selectionClick();
              onTap!();
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: row,
            ),
          ),
        );
      },
    );
  }

  Widget _face(AppColors c, AthleteProfile p) => Container(
    padding: const EdgeInsets.all(1.5),
    decoration: BoxDecoration(color: c.surface, shape: BoxShape.circle),
    child: AthleteAvatar(athlete: p, radius: (_faceSize - 3) / 2),
  );
}

/// The "Cheers" sheet: everyone who cheered [runId], newest first. Tapping a
/// person opens their profile.
Future<void> showCheersSheet(BuildContext context, int runId) {
  final c = context.colors;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: c.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (sheetCtx) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.7,
      ),
      child: _CheersList(runId: runId),
    ),
  );
}

class _CheersList extends StatefulWidget {
  final int runId;
  const _CheersList({required this.runId});

  @override
  State<_CheersList> createState() => _CheersListState();
}

class _CheersListState extends State<_CheersList> {
  late Future<List<AthleteProfile>> _people = SocialService.instance.reactorsOf(
    widget.runId,
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final me = SocialService.instance.currentUserId;
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
            child: Text(
              'Cheers',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: c.textPrimary,
              ),
            ),
          ),
          Flexible(
            child: FutureBuilder<List<AthleteProfile>>(
              future: _people,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (snap.hasError) {
                  return Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          "Couldn't load who cheered.",
                          style: TextStyle(color: c.textSecondary),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(88, 48),
                          ),
                          onPressed: () => setState(() {
                            _people = SocialService.instance.reactorsOf(
                              widget.runId,
                            );
                          }),
                          child: const Text('Try again'),
                        ),
                      ],
                    ),
                  );
                }
                final people = snap.data ?? const [];
                return ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 12),
                  children: [
                    for (final p in people)
                      ListTile(
                        key: ValueKey('cheer-${p.id}'),
                        minVerticalPadding: 10,
                        leading: AthleteAvatar(athlete: p, radius: 20),
                        title: Text(
                          p.id == me ? 'You' : p.name,
                          style: TextStyle(
                            color: c.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        trailing: Icon(
                          Icons.chevron_right,
                          color: c.textTertiary,
                        ),
                        onTap: () {
                          Navigator.of(context).pop();
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  AthleteProfileScreen(athleteId: p.id),
                            ),
                          );
                        },
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
