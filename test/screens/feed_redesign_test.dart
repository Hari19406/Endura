/// Feed redesign: card hierarchy and formatting, removed noise (source label,
/// dead plan button), 48dp targets + screen-reader labels, 320/375dp layouts
/// in dark and light, and the screen states (skeleton, empty, populated,
/// pagination, end of feed).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:run_app/models/feed_run.dart';
import 'package:run_app/screens/feed_screen.dart';
import 'package:run_app/services/run_photo_service.dart'
    show ReportReason, ReportResult;
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/utils/unit_utils.dart';
import 'package:run_app/widgets/route_trace_painter.dart';
import 'package:run_app/widgets/stats/stats_card.dart' show StatsPalette;

FeedRun _run({
  int id = 1,
  String name = 'Arjun Mehta',
  String? location = 'Bengaluru, India',
  double km = 10.24,
  double elev = 84,
  String polyline = '12.97,77.59;12.972,77.591;12.974,77.593',
  String? planName = 'Half Marathon Plan',
  String? planProgress = 'Week 6 / 12',
  bool subscribed = true,
  int comments = 2,
  DateTime? date,
}) => FeedRun(
  runId: id,
  athleteId: 'a$id',
  displayName: name,
  location: location,
  date: date ?? DateTime.now().subtract(const Duration(hours: 2)),
  distanceKm: km,
  averagePace: '4:52',
  durationSeconds: 2978,
  elevationGain: elev,
  workoutType: 'tempo',
  routePolyline: polyline,
  isSubscribed: subscribed,
  planName: planName,
  planProgress: planProgress,
  commentCount: comments,
  reactionCount: 7,
);

Future<void> _size(WidgetTester t, double width, [double height = 900]) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, height);
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
}

Widget _cardHost(
  FeedRun run, {
  AppColors colors = AppColors.dark,
  Brightness brightness = Brightness.dark,
  VoidCallback? onTapAthlete,
  double textScale = 1.0,
}) => MaterialApp(
  theme: ThemeData(brightness: brightness, extensions: [colors]),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: RunFeedCard(run: run, onTapAthlete: onTapAthlete ?? () {}),
    ),
  ),
);

/// The 28px distance is laid out at its natural width (no FittedBox scaling)
/// with the device text scale applied.
void _expectDistanceUnshrunk(WidgetTester t, String value, double scale) {
  final text = find.descendant(
    of: find.byKey(const Key('feed-stat-distance')),
    matching: find.text(value),
  );
  expect(t.widget<Text>(text).style!.fontSize, 28);
  expect(
    find.ancestor(of: text, matching: find.byType(FittedBox)),
    findsNothing,
  );
  final p = t.renderObject<RenderParagraph>(text);
  expect(p.textScaler, TextScaler.linear(scale));
  final natural = p.getMaxIntrinsicWidth(double.infinity);
  if (natural <= p.constraints.maxWidth) {
    // Fits: drawn at its full natural width on one line.
    expect(p.size.width, closeTo(natural, 0.5));
  } else {
    // Wider than the whole card (only with the test font at 2x on 320dp):
    // still full size, wrapped onto a second line rather than scaled down.
    expect(p.size.height, greaterThan(28 * scale * 1.5));
  }
}

void main() {
  tearDown(() => UnitUtils.useMilesNotifier.value = false);

  group('distance hierarchy', () {
    // The test font draws every glyph a full em wide (far wider than
    // Roboto), so the inline case is exercised at a width where it fits.
    testWidgets('wide row, normal text: distance sits inline, content-sized', (
      t,
    ) async {
      await _size(t, 560);
      await t.pumpWidget(_cardHost(_run()));
      expect(find.byKey(const Key('feed-stats-inline')), findsOneWidget);
      final d = t.getRect(find.byKey(const Key('feed-stat-distance')));
      final pace = t.getRect(find.byKey(const Key('feed-stat-pace')));
      expect(pace.left, greaterThan(d.left));
      expect((pace.bottom - d.bottom).abs(), lessThan(1)); // baseline row
      _expectDistanceUnshrunk(t, '10.2', 1.0);
    });

    for (final (width, scale) in [(320.0, 1.0), (375.0, 1.3), (375.0, 2.0)]) {
      testWidgets('${width.toInt()}dp, text ${scale}x: distance moves to its '
          'own row instead of shrinking', (t) async {
        await _size(t, width, 1400);
        await t.pumpWidget(_cardHost(_run(), textScale: scale));
        expect(t.takeException(), isNull);
        expect(find.byKey(const Key('feed-stats-stacked')), findsOneWidget);
        _expectDistanceUnshrunk(t, '10.2', scale);
      });
    }
  });

  group('card content', () {
    testWidgets('distance is the 28px hero with one decimal; others carry '
        'units', (t) async {
      await _size(t, 375);
      await t.pumpWidget(_cardHost(_run()));
      final distance = find.descendant(
        of: find.byKey(const Key('feed-stat-distance')),
        matching: find.text('10.2'),
      );
      expect(distance, findsOneWidget);
      expect(t.widget<Text>(distance).style!.fontSize, 28);
      expect(find.text('km'), findsOneWidget);
      expect(find.text('4:52'), findsOneWidget);
      expect(find.text('/km'), findsOneWidget);
      expect(find.text('49:38'), findsOneWidget);
      expect(find.text('84'), findsOneWidget);
      expect(find.text('m'), findsOneWidget);
    });

    testWidgets('miles: distance and pace convert live', (t) async {
      await _size(t, 375);
      await t.pumpWidget(_cardHost(_run()));
      UnitUtils.useMilesNotifier.value = true;
      await t.pump();
      expect(find.text('6.4'), findsOneWidget); // 10.24 km
      expect(find.text('mi'), findsOneWidget);
      expect(find.text('7:50'), findsOneWidget); // 292 s/km × 1.609
      expect(find.text('/mi'), findsOneWidget);
    });

    testWidgets('no elevation shows a dash and no unit', (t) async {
      await _size(t, 375);
      await t.pumpWidget(_cardHost(_run(elev: 0)));
      expect(
        find.descendant(
          of: find.byKey(const Key('feed-stat-elevation')),
          matching: find.text('--'),
        ),
        findsOneWidget,
      );
      expect(find.text('m'), findsNothing);
    });

    testWidgets('meta is time · location on one line; no source label', (
      t,
    ) async {
      await _size(t, 375);
      await t.pumpWidget(_cardHost(_run()));
      expect(
        t.widget<Text>(find.byKey(const Key('feed-card-meta'))).data,
        '2h · Bengaluru, India',
      );
      expect(find.textContaining('Endura Tracker'), findsNothing);
      expect(find.byIcon(PhosphorIconsRegular.globe), findsNothing);
    });

    testWidgets('plan info stays; the dead "View" button is gone', (t) async {
      await _size(t, 375);
      await t.pumpWidget(_cardHost(_run()));
      expect(find.byKey(const Key('feed-card-plan')), findsOneWidget);
      expect(
        find.textContaining('Half Marathon Plan', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining('Week 6 / 12', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('View'), findsNothing);
    });

    testWidgets('route preview is 160px and uses the Stats chart colour', (
      t,
    ) async {
      await _size(t, 375);
      await t.pumpWidget(
        _cardHost(
          _run(),
          colors: AppColors.light,
          brightness: Brightness.light,
        ),
      );
      expect(t.getSize(find.byKey(const Key('feed-card-route'))).height, 160);
      final painter =
          t
                  .widget<CustomPaint>(
                    find.byWidgetPredicate(
                      (w) => w is CustomPaint && w.painter is RouteTracePainter,
                    ),
                  )
                  .painter
              as RouteTracePainter;
      expect(painter.color, StatsPalette.lightChart);
    });

    testWidgets('card corners are 10px', (t) async {
      await _size(t, 375);
      await t.pumpWidget(_cardHost(_run()));
      final material = t.widget<Material>(
        find
            .descendant(
              of: find.byType(RunFeedCard),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(
        (material.shape! as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(10),
      );
    });

    testWidgets('comments count sits beside the icon, not in a badge', (
      t,
    ) async {
      await _size(t, 375);
      await t.pumpWidget(_cardHost(_run(comments: 5)));
      expect(
        find.descendant(
          of: find.byKey(const Key('feed-card-comments')),
          matching: find.text('5'),
        ),
        findsOneWidget,
      );
      expect(
        t.widget<Text>(find.text('5')).style!.fontSize,
        greaterThanOrEqualTo(12),
      );
      // One reaction icon family: no fire icon any more.
      expect(find.byIcon(PhosphorIconsRegular.fire), findsNothing);
    });
  });

  group('accessibility', () {
    testWidgets('every control is ≥ 48dp and labelled', (t) async {
      await _size(t, 375);
      final handle = t.ensureSemantics();
      await t.pumpWidget(_cardHost(_run()));
      for (final k in [
        'feed-card-react',
        'feed-card-comments',
        'feed-card-share',
        'feed-card-athlete',
      ]) {
        final s = t.getSize(find.byKey(Key(k)));
        expect(s.height, greaterThanOrEqualTo(48), reason: k);
        expect(s.width, greaterThanOrEqualTo(48), reason: k);
      }
      expect(find.byTooltip('Cheer'), findsOneWidget);
      expect(find.byTooltip('Share'), findsOneWidget);
      expect(find.byTooltip('More options'), findsOneWidget);
      expect(find.bySemanticsLabel('Comments, 2'), findsOneWidget);
      expect(
        find.bySemanticsLabel("View Arjun Mehta's profile"),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Route map'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          RegExp(r'^Arjun Mehta, Tempo Run, 10\.2 kilometres'),
        ),
        findsOneWidget,
      );
      await expectLater(t, meetsGuideline(androidTapTargetGuideline));
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });

    testWidgets('author row opens the profile', (t) async {
      await _size(t, 375);
      var taps = 0;
      await t.pumpWidget(_cardHost(_run(), onTapAthlete: () => taps++));
      await t.tap(find.byKey(const Key('feed-card-athlete')));
      expect(taps, 1);
    });

    testWidgets('menu keeps View profile and Report activity', (t) async {
      await _size(t, 375);
      var taps = 0;
      await t.pumpWidget(_cardHost(_run(), onTapAthlete: () => taps++));
      await t.tap(find.byTooltip('More options'));
      await t.pumpAndSettle();
      expect(find.text('View profile'), findsOneWidget);
      expect(find.text('Report activity'), findsOneWidget);
      await t.tap(find.text('View profile'));
      await t.pumpAndSettle();
      expect(taps, 1);
    });

    testWidgets('comments button opens the comments sheet', (t) async {
      await _size(t, 375);
      await t.pumpWidget(_cardHost(_run(comments: 0)));
      await t.tap(find.byKey(const Key('feed-card-comments')));
      await t.pumpAndSettle();
      expect(find.text('Comments'), findsOneWidget);
    });
  });

  group('layout', () {
    for (final width in [320.0, 375.0]) {
      for (final (name, colors, b) in [
        ('dark', AppColors.dark, Brightness.dark),
        ('light', AppColors.light, Brightness.light),
      ]) {
        for (final (miles, scale) in [
          (false, 1.0),
          (true, 1.0),
          (false, 1.3),
          (false, 2.0),
        ]) {
          testWidgets('${width.toInt()}dp $name ${miles ? 'mi' : 'km'} '
              'text ${scale}x: no overflow with long names, titles and '
              'places; distance never shrinks', (t) async {
            await _size(t, width, 1400);
            UnitUtils.useMilesNotifier.value = miles;
            await t.pumpWidget(
              _cardHost(
                textScale: scale,
                FeedRun(
                  runId: 9,
                  athleteId: 'a9',
                  displayName: 'Meera Krishnaswamy-Iyengar',
                  location: 'Thiruvananthapuram, Kerala, India',
                  date: DateTime(2026, 10, 2),
                  distanceKm: 142.37,
                  averagePace: '12:58',
                  durationSeconds: 11 * 3600 + 4 * 60,
                  elevationGain: 2840,
                  workoutType: 'long',
                  customTitle:
                      'Recovery jog with the Sunday club after a very long '
                      'week at work and a late flight home',
                  routePolyline: '12.97,77.59;12.972,77.591;12.974,77.593',
                  isSubscribed: true,
                  planName: 'Marathon Plan — Sub 3:30 build',
                  planProgress: 'Week 14 / 16',
                  commentCount: 128,
                  reactionCount: 1204,
                  viewerReacted: true,
                ),
                colors: colors,
                brightness: b,
              ),
            );
            expect(t.takeException(), isNull);
            // These extreme stats never fit beside distance: it gets its
            // own row above the other three.
            final d = t.getRect(find.byKey(const Key('feed-stat-distance')));
            final pace = t.getRect(find.byKey(const Key('feed-stat-pace')));
            expect(pace.top, greaterThan(d.bottom));
            _expectDistanceUnshrunk(t, miles ? '88.5' : '142.4', scale);
          });
        }
      }
    }
  });

  group('screen states', () {
    Widget screen(
      Future<List<FeedRun>> Function({DateTime? before, int limit}) loader,
    ) => MaterialApp(
      theme: ThemeData(extensions: const [AppColors.dark]),
      home: FeedScreen(feedLoader: loader),
    );

    testWidgets('first load shows skeleton cards, then the feed', (t) async {
      await _size(t, 375, 812);
      final page = Completer<List<FeedRun>>();
      await t.pumpWidget(screen(({before, limit = 15}) => page.future));
      await t.pump();
      expect(find.byKey(const Key('feed-loading')), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Feed'), findsOneWidget);

      page.complete([_run(id: 1), _run(id: 2, name: 'Priya Nair')]);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('feed-loading')), findsNothing);
      expect(find.byType(RunFeedCard), findsNWidgets(2));
      // Fewer than a page → nothing more to load → end-of-feed note.
      await t.scrollUntilVisible(find.byKey(const Key('feed-end')), 200);
      expect(find.text('You’re all caught up'), findsOneWidget);
    });

    // A failed load throws (fetchFriendsFeed never returns [] on failure),
    // so an offline pull must keep the cards and say so — never wipe the
    // feed into the "See what friends are up to" empty state.
    Future<void> pullToRefresh(WidgetTester t) async {
      await t.fling(find.byType(RunFeedCard).first, const Offset(0, 500), 1000);
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
    }

    testWidgets('a refresh that throws keeps the cards and says so', (t) async {
      await _size(t, 375, 812);
      var call = 0;
      await t.pumpWidget(
        screen(({before, limit = 15}) async {
          call++;
          if (call == 1) {
            return [_run(id: 1), _run(id: 2, name: 'Priya Nair')];
          }
          throw StateError('offline');
        }),
      );
      await t.pumpAndSettle();
      expect(find.byType(RunFeedCard), findsNWidgets(2));

      await pullToRefresh(t);
      expect(call, 2);
      expect(find.byType(RunFeedCard), findsNWidgets(2));
      expect(find.text('Priya Nair'), findsOneWidget);
      expect(find.text('See what friends are up to'), findsNothing);
      expect(
        find.text("Couldn't refresh the feed. Check your connection."),
        findsOneWidget,
      );
    });

    testWidgets('a refresh that really returns no runs shows the empty state',
        (t) async {
      await _size(t, 375, 812);
      var call = 0;
      await t.pumpWidget(
        screen(({before, limit = 15}) async {
          call++;
          return call == 1 ? [_run(id: 1)] : const [];
        }),
      );
      await t.pumpAndSettle();
      await pullToRefresh(t);
      expect(find.byType(RunFeedCard), findsNothing);
      expect(find.text('See what friends are up to'), findsOneWidget);
    });

    testWidgets('a failed first load shows the error with a working Retry',
        (t) async {
      await _size(t, 375, 812);
      var call = 0;
      await t.pumpWidget(
        screen(({before, limit = 15}) async {
          call++;
          if (call == 1) throw StateError('offline');
          return [_run(id: 1)];
        }),
      );
      await t.pumpAndSettle();
      expect(find.text("Couldn't load the feed"), findsOneWidget);
      expect(find.text('See what friends are up to'), findsNothing);

      await t.tap(find.byKey(const Key('feed-retry')));
      await t.pumpAndSettle();
      expect(call, 2);
      expect(find.byType(RunFeedCard), findsOneWidget);
    });

    testWidgets('a refresh with new runs still replaces the list', (t) async {
      await _size(t, 375, 812);
      var call = 0;
      await t.pumpWidget(
        screen(({before, limit = 15}) async {
          call++;
          return call == 1
              ? [_run(id: 1, name: 'Old Runner')]
              : [_run(id: 2, name: 'New Runner'), _run(id: 3, name: 'Third')];
        }),
      );
      await t.pumpAndSettle();
      await pullToRefresh(t);
      expect(find.text('Old Runner'), findsNothing);
      expect(find.text('New Runner'), findsOneWidget);
      expect(find.byType(RunFeedCard), findsNWidgets(2));
    });

    testWidgets('empty feed: the Find Runners pill', (t) async {
      await _size(t, 375, 812);
      await t.pumpWidget(screen(({before, limit = 15}) async => const []));
      await t.pumpAndSettle();
      expect(find.text('See what friends are up to'), findsOneWidget);
      final button = find.byKey(const Key('feed-find-runners'));
      expect(button, findsOneWidget);
      expect(t.getSize(button).height, greaterThanOrEqualTo(48));
      expect(find.byKey(const Key('feed-end')), findsNothing);
    });

    testWidgets('pagination: a full page shows a spinner and loads the next '
        'page by date cursor, then ends', (t) async {
      await _size(t, 375, 812);
      final base = DateTime.now().subtract(const Duration(hours: 1));
      final calls = <DateTime?>[];
      await t.pumpWidget(
        screen(({before, limit = 15}) async {
          calls.add(before);
          if (before == null) {
            return [
              for (var i = 0; i < limit; i++)
                _run(
                  id: i + 1,
                  date: base.subtract(Duration(hours: i)),
                ),
            ];
          }
          return [
            _run(id: 99, name: 'Last Runner', date: DateTime(2026, 1, 1)),
          ];
        }),
      );
      await t.pumpAndSettle();
      expect(calls, [null]);
      expect(find.byKey(const Key('feed-end')), findsNothing);

      // Scroll to the bottom until the next page is requested, let it land,
      // then scroll on to the end-of-feed note.
      final list = find.byType(Scrollable).first;
      for (var i = 0; i < 200 && calls.length < 2; i++) {
        await t.drag(list, const Offset(0, -600));
        await t.pump();
      }
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.byKey(const Key('feed-end')),
        600,
        maxScrolls: 50,
      );
      await t.pumpAndSettle();
      expect(calls, hasLength(2));
      expect(calls[1], base.subtract(const Duration(hours: 14)));
      expect(find.text('Last Runner'), findsOneWidget);
    });
  });

  group('bell, report, own runs', () {
    Widget screen({int pending = 0, String? me}) => MaterialApp(
      theme: ThemeData(extensions: const [AppColors.dark]),
      home: FeedScreen(
        feedLoader: ({before, limit = 15}) async => [_run(id: 1)],
        pendingRequestsLoader: () async => pending,
        currentUserId: () => me,
      ),
    );

    testWidgets('bell shows a dot only when follow requests are waiting',
        (t) async {
      await _size(t, 375, 812);
      await t.pumpWidget(screen(pending: 2));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('header-action-badge')), findsOneWidget);
      expect(find.bySemanticsLabel('Notifications, 2 new'), findsOneWidget);

      await t.pumpWidget(Container());
      await t.pumpWidget(screen());
      await t.pumpAndSettle();
      expect(find.byKey(const Key('header-action-badge')), findsNothing);
    });

    Widget card({required bool isOwn}) {
      return MaterialApp(
        theme: ThemeData(extensions: const [AppColors.dark]),
        home: Scaffold(
          body: SingleChildScrollView(
            child: RunFeedCard(
              run: _run(id: 7),
              isOwn: isOwn,
              onTapAthlete: () {},
              reporter: (runId, reason) async {
                expect(runId, 7);
                reported.add(reason);
                return ReportResult.reported;
              },
            ),
          ),
        ),
      );
    }

    setUp(reported.clear);

    testWidgets("Report activity files a real report with the chosen reason",
        (t) async {
      await _size(t, 375, 812);
      await t.pumpWidget(card(isOwn: false));
      await t.tap(find.byTooltip('More options'));
      await t.pumpAndSettle();
      await t.tap(find.text('Report activity'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('feed-report-reason-spam')));
      await t.pumpAndSettle();
      expect(reported, [ReportReason.spam]);
      expect(find.text("Thanks. We'll review this activity."), findsOneWidget);
    });

    testWidgets('own runs have no Report option', (t) async {
      await _size(t, 375, 812);
      await t.pumpWidget(card(isOwn: true));
      await t.tap(find.byTooltip('More options'));
      await t.pumpAndSettle();
      expect(find.text('View profile'), findsOneWidget);
      expect(find.text('Report activity'), findsNothing);
    });

    testWidgets('the feed marks the signed-in athlete\'s run as own',
        (t) async {
      await _size(t, 375, 812);
      await t.pumpWidget(screen(me: 'a1')); // _run(id: 1) is by 'a1'
      await t.pumpAndSettle();
      expect(t.widget<RunFeedCard>(find.byType(RunFeedCard)).isOwn, isTrue);
    });
  });
}

/// Reasons passed to the fake reporter in the 'bell, report, own runs' group.
final List<ReportReason> reported = [];
