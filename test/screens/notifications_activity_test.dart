/// Notifications audit fixes: activity list (cheers, comments, followers)
/// with unread dots, Decline with Undo, 44px labelled buttons, skeleton.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/athlete_profile.dart';
import 'package:run_app/screens/athlete_profile_screen.dart';
import 'package:run_app/screens/notifications_screen.dart';
import 'package:run_app/services/notifications_service.dart';
import 'package:run_app/services/social_service.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _arun = AthleteProfile(id: 'a', displayName: 'Arun');
const _mira = AthleteProfile(id: 'm', displayName: 'Mira');

Widget _host(Widget child) => MaterialApp(
  theme: ThemeData(
    brightness: Brightness.dark,
    extensions: const [AppColors.dark],
  ),
  home: child,
);

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    // Dummy, never-contacted project (same as the Home tests): the profile
    // screen opened by the avatar tap needs a Supabase instance.
    await Supabase.initialize(
      url: 'http://localhost:54321',
      anonKey: 'test-anon-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
      ),
    );
  });

  testWidgets('activity rows with unread dots for new items only', (t) async {
    final now = DateTime.now();
    await t.pumpWidget(
      _host(
        NotificationsScreen(
          requestsLoader: () async => const [],
          lastSeenLoader: () async => now.subtract(const Duration(hours: 1)),
          activityLoader: () async => [
            ActivityItem(
              kind: ActivityKind.reaction,
              actorId: 'm',
              actor: _mira,
              runId: 7,
              runTitle: 'Morning Tempo',
              createdAt: now.subtract(const Duration(minutes: 5)),
            ),
            ActivityItem(
              kind: ActivityKind.follow,
              actorId: 'a',
              actor: _arun,
              createdAt: now.subtract(const Duration(days: 2)),
            ),
          ],
        ),
      ),
    );
    await t.pump();
    await t.pump();

    expect(find.text('ACTIVITY'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        RegExp(r'^New\. Mira cheered your run Morning Tempo'),
      ),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp(r'^Arun started following you')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('activity-unread-dot')), findsOneWidget);
    expect(find.byKey(const Key('notifications-settings')), findsOneWidget);
  });

  testWidgets('a new follower can be followed back from the row', (t) async {
    final toggled = <(String, FollowState)>[];
    await t.pumpWidget(
      _host(
        NotificationsScreen(
          requestsLoader: () async => const [],
          lastSeenLoader: () async => null,
          activityLoader: () async => [
            ActivityItem(
              kind: ActivityKind.follow,
              actorId: 'a',
              actor: _arun,
              createdAt: DateTime.now(),
            ),
          ],
          relationshipsLoader: (ids) async =>
              const AthleteRelationships(followsYou: {'a'}),
          followToggler: (id, from) async {
            toggled.add((id, from));
            return FollowState.following;
          },
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel('Follow back Arun'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('follow-back-a')));
    await t.pumpAndSettle();
    expect(toggled, [('a', FollowState.none)]);
    expect(find.text('Following'), findsOneWidget);
    expect(find.text('Follow back'), findsNothing);
  });

  testWidgets('no follow button when the follow state is unknown', (t) async {
    await t.pumpWidget(
      _host(
        NotificationsScreen(
          requestsLoader: () async => const [],
          lastSeenLoader: () async => null,
          activityLoader: () async => [
            ActivityItem(
              kind: ActivityKind.follow,
              actorId: 'a',
              actor: _arun,
              createdAt: DateTime.now(),
            ),
          ],
          relationshipsLoader: (ids) async => throw Exception('offline'),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('follow-back-a')), findsNothing);
  });

  testWidgets('Decline removes the row with Undo; Undo puts it back', (
    t,
  ) async {
    await t.pumpWidget(
      _host(
        NotificationsScreen(
          requestsLoader: () async => [_arun],
          activityLoader: () async => const [],
          lastSeenLoader: () async => null,
        ),
      ),
    );
    await t.pump();
    await t.pump();

    final decline = find.byKey(const ValueKey('decline-a'));
    expect(t.getSize(decline).height, greaterThanOrEqualTo(44));
    expect(
      find.bySemanticsLabel("Decline Arun's follow request"),
      findsOneWidget,
    );

    await t.tap(decline);
    await t.pump();
    expect(find.text('Request declined.'), findsOneWidget);
    expect(find.byKey(const ValueKey('request-a')), findsNothing);

    // Let the snackbar finish sliding in before tapping its action.
    await t.pump(const Duration(milliseconds: 600));
    await t.tap(find.byType(SnackBarAction));
    // The row returns once the snackbar has finished closing.
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('request-a')), findsOneWidget);
  });

  testWidgets('shows row placeholders while loading', (t) async {
    await t.pumpWidget(
      _host(
        NotificationsScreen(
          requestsLoader: () =>
              Future.delayed(const Duration(seconds: 1), () => const []),
          activityLoader: () async => const [],
          lastSeenLoader: () async => null,
        ),
      ),
    );
    await t.pump();
    expect(find.byKey(const Key('notifications-skeleton')), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    expect(find.byKey(const Key('notifications-skeleton')), findsNothing);
  });

  testWidgets("tapping a cheer row's photo opens their profile", (t) async {
    final pushed = <Route<dynamic>>[];
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          brightness: Brightness.dark,
          extensions: const [AppColors.dark],
        ),
        navigatorObservers: [_Recorder(pushed)],
        home: NotificationsScreen(
          requestsLoader: () async => const [],
          lastSeenLoader: () async => null,
          activityLoader: () async => [
            ActivityItem(
              kind: ActivityKind.reaction,
              actorId: 'm',
              actor: _mira,
              runId: 7,
              createdAt: DateTime.now(),
            ),
          ],
        ),
      ),
    );
    await t.pump();
    await t.pump();
    pushed.clear();
    await t.tap(find.byKey(const ValueKey('activity-avatar-m-7')));
    await t.pump();
    expect(pushed, hasLength(1));
    expect(
      (pushed.single as MaterialPageRoute).builder(
        t.element(find.byType(NotificationsScreen)),
      ),
      isA<AthleteProfileScreen>(),
    );
  });
}

class _Recorder extends NavigatorObserver {
  final List<Route<dynamic>> pushed;
  _Recorder(this.pushed);
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      pushed.add(route);
}
