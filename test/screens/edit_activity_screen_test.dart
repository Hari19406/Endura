/// Edit Activity: loads the run, saves every field in one write, pushes the
/// edit to the cloud, and guards unsaved changes. Plus the Activity screen's
/// side: the edit button replaces the title pencil, photos can't be added
/// there, and the edited text and visibility show up.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/activity_telemetry.dart';
import 'package:run_app/models/run_details.dart';
import 'package:run_app/models/run_visibility.dart';
import 'package:run_app/screens/activity_detail_screen.dart';
import 'package:run_app/screens/edit_activity_screen.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/utils/database_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

RunRecord _record({
  String? title,
  String? description,
  String? notes,
  String type = 'easy',
  RunVisibility visibility = RunVisibility.everyone,
  bool hide = false,
}) => RunRecord(
  date: DateTime(2026, 11, 20, 7),
  distanceKm: 5.0,
  averagePace: '5:00',
  durationSeconds: 1500,
  routePolyline: '',
  workoutType: type,
  title: title,
  description: description,
  privateNotes: notes,
  visibility: visibility,
  hideFromFeed: hide,
);

/// Lets real async database work finish, pumping until [done] appears.
Future<void> _settle(WidgetTester t, Finder done) async {
  for (var i = 0; i < 100 && done.evaluate().isEmpty; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump();
  }
}

/// Lets background database reads (the photos card) finish before the test
/// ends, so no timer is left pending.
Future<void> _drain(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await t.pump();
  }
}

void main() {
  sqfliteFfiInit();

  late Database db;
  final pushes = <(int, RunDetails, bool)>[];

  setUp(() async {
    pushes.clear();
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 19,
        onCreate: (db, _) => DatabaseService.createSchemaForTesting(db),
      ),
    );
    DatabaseService.useDatabaseForTesting(db);
  });

  tearDown(() async {
    DatabaseService.useDatabaseForTesting(null);
    await db.close();
  });

  Future<int> insert(WidgetTester t, RunRecord r) async =>
      (await t.runAsync(() => DatabaseService.instance.insertRun(r)))!;

  Future<RunRecord> reload(WidgetTester t, int id) async =>
      (await t.runAsync(() => DatabaseService.instance.getRunById(id)))!;

  /// Opens Edit Activity from a launcher page and returns a holder for its
  /// pop result.
  Future<List<Object?>> open(
    WidgetTester t,
    int id, {
    bool pushOk = true,
  }) async {
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final results = <Object?>[];
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [AppColors.dark]),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  results.add(
                    await Navigator.of(context).push<bool>(
                      MaterialPageRoute(
                        builder: (_) => EditActivityScreen(
                          runId: id,
                          showPhotos: false,
                          pushToCloud: (id, d, notes) async {
                            pushes.add((id, d, notes));
                            return pushOk;
                          },
                        ),
                      ),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await _settle(t, find.byKey(const Key('edit-activity-title')));
    return results;
  }

  Future<void> tapSave(WidgetTester t) async {
    await t.tap(find.byKey(const Key('edit-activity-save')));
    await _settle(t, find.text('open'));
    await t.pump(const Duration(milliseconds: 400));
  }

  group('Edit Activity', () {
    testWidgets('a cloud sync that fails still saves, and says so', (t) async {
      final id = await insert(t, _record(title: 'Warm up'));
      final results = await open(t, id, pushOk: false);
      await t.enterText(
        find.byKey(const Key('edit-activity-title')),
        'Hill reps',
      );
      await t.pump();
      await tapSave(t);
      // The DB write runs in real time: give it room before checking.
      await _drain(t);
      await t.pump(const Duration(milliseconds: 400));
      expect(results, [true]);
      expect((await reload(t, id)).title, 'Hill reps');
      expect(
        find.text(
          "Saved on this phone. We'll sync it when you're back online.",
        ),
        findsOneWidget,
      );
    });

    testWidgets('a cloud sync that works shows no message', (t) async {
      final id = await insert(t, _record(title: 'Warm up'));
      await open(t, id);
      await t.enterText(
        find.byKey(const Key('edit-activity-title')),
        'Hill reps',
      );
      await t.pump();
      await tapSave(t);
      await _drain(t);
      await t.pump(const Duration(milliseconds: 400));
      expect(pushes, hasLength(1));
      expect(find.textContaining('Saved on this phone'), findsNothing);
    });

    testWidgets('loads the run, with no sport-type picker', (t) async {
      final id = await insert(
        t,
        _record(title: 'Warm up', description: 'Easy legs', notes: 'Calf'),
      );
      await open(t, id);
      expect(find.text('Edit Activity'), findsOneWidget);
      expect(find.text('Warm up'), findsOneWidget);
      expect(find.text('Easy legs'), findsOneWidget);
      expect(find.text('Calf'), findsOneWidget);
      expect(find.text('Ride'), findsNothing);
      expect(find.text('Everyone'), findsOneWidget);
    });

    testWidgets('Save is inert until something changes', (t) async {
      final id = await insert(t, _record(title: 'Warm up'));
      final results = await open(t, id);
      await t.tap(find.byKey(const Key('edit-activity-save')));
      await t.pump();
      expect(find.text('Edit Activity'), findsOneWidget);
      expect(results, isEmpty);
      expect(find.byKey(const Key('edit-activity-discard')), findsNothing);
    });

    testWidgets('saves text, RPE, race, visibility and mute in one go', (
      t,
    ) async {
      final id = await insert(t, _record(title: 'Warm up'));
      final results = await open(t, id);

      await t.enterText(
        find.byKey(const Key('edit-activity-title')),
        'Sunset tempo',
      );
      await t.enterText(
        find.byKey(const Key('edit-activity-description')),
        'Held 4:50 on the hills',
      );
      await t.enterText(
        find.byKey(const Key('edit-activity-notes')),
        'Left calf tight',
      );
      await t.pump();

      await t.tap(find.byKey(const Key('edit-activity-rpe')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('rpe-option-7')));
      await t.pumpAndSettle();
      expect(find.text('7 · Hard'), findsOneWidget);

      await t.ensureVisible(find.byKey(const Key('edit-activity-race')));
      await t.tap(find.byKey(const Key('edit-activity-race')));
      await t.pump();

      await t.ensureVisible(find.byKey(const Key('edit-activity-visibility')));
      await t.tap(find.byKey(const Key('edit-activity-visibility')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('visibility-option-followers')));
      await t.pumpAndSettle();

      await t.ensureVisible(find.byKey(const Key('edit-activity-mute')));
      await t.tap(find.byKey(const Key('edit-activity-mute')));
      await t.pump();

      await tapSave(t);
      // The DB write runs in real time: give it room before checking.
      await _drain(t);
      await t.pump(const Duration(milliseconds: 400));
      expect(results, [true]);

      final run = await reload(t, id);
      expect(run.title, 'Sunset tempo');
      expect(run.description, 'Held 4:50 on the hills');
      expect(run.privateNotes, 'Left calf tight');
      expect(run.rpe, 7);
      expect(run.workoutType, 'race');
      expect(run.visibility, RunVisibility.followers);
      expect(run.hideFromFeed, isTrue);

      expect(pushes, hasLength(1));
      expect(pushes.single.$1, id);
      expect(pushes.single.$2.visibility, RunVisibility.followers);
      expect(pushes.single.$3, isTrue, reason: 'notes changed');
    });

    testWidgets('an untouched auto title stays automatic', (t) async {
      final id = await insert(t, _record(type: 'tempo'));
      await open(t, id);
      await t.enterText(
        find.byKey(const Key('edit-activity-description')),
        'Windy',
      );
      await t.pump();
      await tapSave(t);
      final run = await reload(t, id);
      expect(run.title, isNull);
      expect(run.description, 'Windy');
      expect(pushes.single.$3, isFalse, reason: 'notes unchanged');
    });

    testWidgets('emptying the description clears it', (t) async {
      final id = await insert(t, _record(description: 'Old words'));
      await open(t, id);
      await t.enterText(find.byKey(const Key('edit-activity-description')), '');
      await t.pump();
      await tapSave(t);
      expect((await reload(t, id)).description, isNull);
    });

    testWidgets('unmarking a race makes it a free run', (t) async {
      final id = await insert(t, _record(type: 'race'));
      await open(t, id);
      await t.ensureVisible(find.byKey(const Key('edit-activity-race')));
      await t.tap(find.byKey(const Key('edit-activity-race')));
      await t.pump();
      await tapSave(t);
      expect((await reload(t, id)).workoutType, 'free');
    });

    testWidgets('Only You switches the feed mute off and locks it', (t) async {
      final id = await insert(t, _record());
      await open(t, id);
      await t.ensureVisible(find.byKey(const Key('edit-activity-visibility')));
      await t.tap(find.byKey(const Key('edit-activity-visibility')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('visibility-option-only_me')));
      await t.pumpAndSettle();
      final mute = t.widget<Switch>(
        find.byKey(const Key('edit-activity-mute')),
      );
      expect(mute.value, isTrue);
      expect(mute.onChanged, isNull);
      expect(
        find.text('Only you can see this run, so it never reaches a feed.'),
        findsOneWidget,
      );
    });

    testWidgets('Discard unsaved changes puts everything back', (t) async {
      final id = await insert(t, _record(title: 'Warm up'));
      await open(t, id);
      await t.enterText(find.byKey(const Key('edit-activity-title')), 'X');
      // Drop focus, or the focused field scrolls itself back into view.
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pump();
      await t.ensureVisible(find.byKey(const Key('edit-activity-discard')));
      await t.pump();
      await t.tap(find.byKey(const Key('edit-activity-discard')));
      await t.pump();
      expect(find.text('Warm up'), findsOneWidget);
      expect(find.byKey(const Key('edit-activity-discard')), findsNothing);
    });

    testWidgets('leaving with unsaved changes asks first', (t) async {
      final id = await insert(t, _record(title: 'Warm up'));
      final results = await open(t, id);
      await t.enterText(find.byKey(const Key('edit-activity-title')), 'X');
      await t.pump();
      await t.tap(find.byTooltip('Back'));
      await t.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);

      await t.tap(find.text('Keep editing'));
      await t.pumpAndSettle();
      expect(find.text('Edit Activity'), findsOneWidget);

      await t.tap(find.byTooltip('Back'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('edit-activity-confirm-discard')));
      await t.pumpAndSettle();
      expect(results, [false]);
      expect((await reload(t, id)).title, 'Warm up');
      expect(pushes, isEmpty);
    });
  });

  group('Activity screen', () {
    setUp(() {
      final view =
          TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
      // Wide enough for the test font in the social pills.
      view.physicalSize = const Size(1800, 2400);
      view.devicePixelRatio = 3;
    });
    tearDown(
      () => TestWidgetsFlutterBinding.instance.platformDispatcher.views.first
          .reset(),
    );

    Widget host(ActivityDetail a, {VoidCallback? onEdited}) => MaterialApp(
      theme: ThemeData(extensions: const [AppColors.dark]),
      home: ActivityDetailScreen(activity: a, onEdited: onEdited),
    );

    testWidgets('own run: edit button, no title pencil, no race flag', (
      t,
    ) async {
      final id = await insert(t, _record(title: 'Warm up'));
      final rec = await reload(t, id);
      await t.pumpWidget(
        host(
          ActivityDetail.fromRunRecord(rec, runnerName: 'Hari'),
          onEdited: () {},
        ),
      );
      await t.pump();
      expect(find.byKey(const Key('edit-activity-button')), findsOneWidget);
      expect(find.byKey(const Key('rename-run-title')), findsNothing);
      expect(find.byKey(const Key('mark-race-button')), findsNothing);
      // No route and no location: no empty pin row.
      expect(find.byKey(const Key('activity-place')), findsNothing);
      await _settle(t, find.byKey(const Key('activity-title')));
      await _drain(t);
      // No photos yet, and none can be added here.
      expect(find.text('Add your photos'), findsNothing);
      expect(find.byKey(const Key('run-photos-section')), findsNothing);
    });

    testWidgets('shows description, private notes and who can see it', (
      t,
    ) async {
      final id = await insert(
        t,
        _record(
          title: 'Warm up',
          description: 'Easy legs',
          notes: 'Calf tight',
          visibility: RunVisibility.followers,
          hide: true,
        ),
      );
      final rec = await reload(t, id);
      await t.pumpWidget(
        host(
          ActivityDetail.fromRunRecord(rec, runnerName: 'Hari'),
          onEdited: () {},
        ),
      );
      await t.pump();
      expect(find.text('Easy legs'), findsOneWidget);
      expect(find.text('Calf tight'), findsOneWidget);
      expect(find.text('Followers · Hidden from feeds'), findsOneWidget);
      await _drain(t);
    });

    testWidgets("someone else's view never shows private notes", (t) async {
      final a = ActivityDetail.fromRunRecord(
        _record(description: 'Easy legs', notes: 'Calf tight'),
        runnerName: 'Hari',
      );
      await t.pumpWidget(host(a));
      await t.pump();
      expect(find.text('Easy legs'), findsOneWidget);
      expect(find.text('Calf tight'), findsNothing);
      expect(find.byKey(const Key('edit-activity-button')), findsNothing);
    });

    testWidgets('saving an edit refreshes the screen', (t) async {
      final id = await insert(t, _record(title: 'Warm up'));
      final rec = await reload(t, id);
      var edited = 0;
      await t.pumpWidget(
        host(
          ActivityDetail.fromRunRecord(rec, runnerName: 'Hari'),
          onEdited: () => edited++,
        ),
      );
      await _settle(t, find.byKey(const Key('activity-title')));

      await t.tap(find.byKey(const Key('edit-activity-button')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      await _settle(t, find.byKey(const Key('edit-activity-title')));
      await t.enterText(
        find.byKey(const Key('edit-activity-title')),
        'Hill reps',
      );
      await t.enterText(
        find.byKey(const Key('edit-activity-description')),
        'Six hills',
      );
      await t.pump();
      await t.tap(find.byKey(const Key('edit-activity-save')));
      await _settle(t, find.byKey(const Key('activity-description')));
      // Let the edit page's exit transition finish.
      for (var i = 0; i < 20; i++) {
        if (find.byKey(const Key('edit-activity-title')).evaluate().isEmpty) {
          break;
        }
        await t.pump(const Duration(milliseconds: 100));
      }

      expect(find.byKey(const Key('edit-activity-title')), findsNothing);
      expect(find.text('Hill reps'), findsOneWidget);
      expect(find.text('Six hills'), findsOneWidget);
      expect(edited, 1);
      await _drain(t);
    });
  });
}
