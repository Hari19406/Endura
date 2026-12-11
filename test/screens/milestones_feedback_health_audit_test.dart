/// Milestones, Feedback & Support and Health import audit fixes: calendar-day
/// dates, miles, Up next, announced tiles, scrolling support page with a copy
/// fallback and version info, and a Health import that tells you when
/// permission was declined.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/engines/achievement_engine.dart' as achieve;
import 'package:run_app/screens/feedback_screen.dart';
import 'package:run_app/screens/milestones_screen.dart';
import 'package:run_app/screens/watch_import_screen.dart';
import 'package:run_app/services/health_import_service.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/utils/unit_utils.dart';
import 'package:run_app/widgets/achievement_tile.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(Widget home, {double scale = 1}) => MaterialApp(
  theme: ThemeData(extensions: const [AppColors.dark]),
  builder: (c, child) => MediaQuery(
    data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: home,
);

void _phone(WidgetTester t, {double height = 740}) {
  t.view.physicalSize = Size(375, height);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

achieve.Achievement _a(String title, String desc, int tier, DateTime at) =>
    achieve.Achievement(
      type: achieve.AchievementType.firstRun,
      title: title,
      description: desc,
      unlockedAt: at,
      tier: tier,
    );

achieve.RunData _run(double km, {int day = 1}) =>
    achieve.RunData(distance: km, date: DateTime(2026, 1, day), pace: '5:30');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Milestones', () {
    test('dates count calendar days and use the phone format', () {
      final now = DateTime(2026, 12, 9, 8, 0);
      expect(
        formatAchievementDate(DateTime(2026, 12, 9, 7), now: now),
        'Earned today',
      );
      expect(
        formatAchievementDate(DateTime(2026, 12, 8, 23, 59), now: now),
        'Earned yesterday',
      );
      expect(
        formatAchievementDate(DateTime(2026, 11, 20), now: now),
        'Earned 19 days ago',
      );
      expect(
        formatAchievementDate(DateTime(2026, 1, 3), now: now),
        'Earned Jan 3, 2026',
      );
    });

    test('text follows miles', () {
      expect(
        localizeAchievementText('Ran a total of 50 km!', false),
        'Ran a total of 50 km!',
      );
      expect(
        localizeAchievementText('Ran a total of 50 km!', true),
        'Ran a total of 31 mi!',
      );
      expect(
        localizeAchievementText('Completed 10 runs of 10+ km', true),
        'Completed 10 runs of 6.2+ mi',
      );
      expect(
        localizeAchievementText('Completed 10 runs under 5:00 /km', true),
        'Completed 10 runs under 8:03 /mi',
      );
    });

    test('upcoming: nearest first, and a first step for a new runner', () {
      final e = achieve.AchievementEngine([
        _run(7, day: 1),
        _run(4, day: 2),
        _run(4, day: 3),
      ]);
      final up = e.upcoming();
      expect(up.first.title, 'First 10K'); // longest run 7 of 10
      expect(up.first.fraction, closeTo(0.7, 0.001));
      expect(
        up.map((m) => m.title),
        containsAll(['50K club', 'Consistency starter']),
      );
      expect(
        achieve.AchievementEngine([]).upcoming().single.title,
        'First steps',
      );
    });

    final earned = [
      _a('First steps', 'Completed your first run!', 1, DateTime(2026, 1, 3)),
      _a(
        'Half marathon hero',
        'Finished your first half marathon!',
        3,
        DateTime(2026, 2, 3),
      ),
    ];
    final upNext = [
      const achieve.UpcomingMilestone(
        title: 'First 10K',
        current: 7,
        target: 10,
        unit: achieve.MilestoneUnit.km,
      ),
    ];

    testWidgets('count, Up next progress, miles, and one announcement per tile', (
      t,
    ) async {
      final handle = t.ensureSemantics();
      _phone(t);
      await t.pumpWidget(
        _app(MilestonesScreen(achievements: earned, upNext: upNext)),
      );
      await t.pumpAndSettle();
      expect(find.text('EARNED · 2'), findsOneWidget);
      expect(find.text('UP NEXT'), findsOneWidget);
      expect(find.text('7 of 10 km'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          RegExp(
            r'^Half marathon hero, Gold\. Finished your first half marathon! Earned',
          ),
        ),
        findsOneWidget,
      );

      UnitUtils.useMilesNotifier.value = true;
      await t.pump();
      expect(find.text('4.3 of 6.2 mi'), findsOneWidget);
      UnitUtils.useMilesNotifier.value = false;
      handle.dispose();
    });

    testWidgets('nothing earned yet says how to start', (t) async {
      _phone(t);
      await t.pumpWidget(_app(const MilestonesScreen(achievements: [])));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('milestones-empty')), findsOneWidget);
    });

    for (final s in [1.5, 2.0]) {
      testWidgets('no overflow at ${s}x text', (t) async {
        _phone(t);
        await t.pumpWidget(
          _app(
            MilestonesScreen(achievements: earned, upNext: upNext),
            scale: s,
          ),
        );
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      });
    }
  });

  group('Feedback & Support', () {
    test('the email link encodes spaces and carries the version line', () {
      final uri = supportEmailUri('Endura 1.0.7 (21)\nandroid 14');
      final text = uri.toString();
      expect(
        text,
        startsWith('mailto:support.endura@gmail.com?subject=Support%20Request'),
      );
      expect(text, contains('Endura%201.0.7'));
      expect(text, isNot(contains('+')));
    });

    for (final s in [1.5, 2.0]) {
      testWidgets('scrolls on a small phone at ${s}x text', (t) async {
        _phone(t, height: 560);
        await t.pumpWidget(_app(const FeedbackScreen(), scale: s));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('forms open the browser; a failing link says so', (t) async {
      _phone(t);
      final opened = <Uri>[];
      var fail = false;
      await t.pumpWidget(
        _app(
          FeedbackScreen(
            launch: (uri) async {
              opened.add(uri);
              if (fail) throw Exception('no handler');
              return true;
            },
            supportInfo: () async => 'Endura 1.0.7 (21)',
          ),
        ),
      );
      await t.tap(find.byKey(const Key('feedback-bug')));
      await t.pump();
      expect(opened.single.host, 'form.typeform.com');
      fail = true;
      await t.tap(find.byKey(const Key('feedback-feature')));
      await t.pumpAndSettle();
      expect(find.textContaining("Couldn't open the link"), findsOneWidget);
    });

    testWidgets('no email app: copy the address', (t) async {
      _phone(t);
      final copied = <String>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      Uri? tried;
      await t.pumpWidget(
        _app(
          FeedbackScreen(
            launch: (uri) async {
              tried = uri;
              return false;
            },
            supportInfo: () async => 'Endura 1.0.7 (21)',
          ),
        ),
      );
      await t.tap(find.byKey(const Key('feedback-email')));
      await t.pumpAndSettle();
      expect(tried!.scheme, 'mailto');
      expect(find.textContaining('No email app found'), findsOneWidget);
      await t.tap(find.text('Copy'));
      await t.pump();
      expect(copied, ['support.endura@gmail.com']);
    });
  });

  group('Health import', () {
    testWidgets('loading shapes first, then Not connected with a named Back', (
      t,
    ) async {
      _phone(t);
      await t.pumpWidget(_app(const WatchImportScreen()));
      expect(find.byKey(const Key('import-skeleton')), findsOneWidget);
      await t.pumpAndSettle();
      expect(find.text('Not connected'), findsOneWidget);
      expect(find.byTooltip('Back'), findsOneWidget);
    });

    testWidgets('declining the permission says so', (t) async {
      _phone(t);
      await t.pumpWidget(_app(const WatchImportScreen()));
      await t.pumpAndSettle();
      // The plugin calls answer in real time, not fake time.
      Future<void> tapConnect() async {
        await t.tap(find.text('Connect'));
        // Each await in the flow needs real time and then a frame, so
        // alternate. (Not pumpAndSettle: it would run the snackbar's own
        // timeout out.)
        for (var i = 0; i < 8; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 150)),
          );
          await t.pump(const Duration(milliseconds: 100));
        }
      }

      await tapConnect();
      expect(find.textContaining("Permission wasn't granted"), findsOneWidget);
      expect(find.text('Not connected'), findsOneWidget);
      // Not stuck on "busy": no spinner, and Connect is still offered.
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Connect'), findsOneWidget);
    });

    test('restore turns import back on without asking again', () async {
      SharedPreferences.setMockInitialValues({'health_import_enabled': true});
      final s = HealthImportService.instance;
      await s.disable();
      expect(await s.isEnabled(), isFalse);
      await s.restore();
      expect(await s.isEnabled(), isTrue);
    });

    for (final s in [1.5, 2.0]) {
      testWidgets('no overflow at ${s}x text', (t) async {
        _phone(t);
        await t.pumpWidget(_app(const WatchImportScreen(), scale: s));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      });
    }
  });
}
