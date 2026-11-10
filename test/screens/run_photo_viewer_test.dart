/// The full-screen viewer: friends' photos can be reported (App Store 1.2);
/// the athlete's own photos never show the option.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/run_photo.dart';
import 'package:run_app/screens/run_photo_viewer_screen.dart';
import 'package:run_app/services/run_photo_service.dart';
import 'package:run_app/theme/app_colors.dart';
import 'package:run_app/utils/database_service.dart';
import 'package:run_app/widgets/run_photos_section.dart';

import '../services/run_photo_fakes.dart';

RunPhotoImage _image(String id, String owner) => RunPhotoImage(
  RunPhoto(
    id: id,
    position: 0,
    cloudRunId: 9,
    storagePath: '$owner/9/$id.jpg',
    thumbPath: '$owner/9/${id}_t.jpg',
    state: RunPhotoState.uploaded,
    createdAt: DateTime.utc(2026, 11, 9),
  ),
);

void main() {
  late FakeRemote remote;
  late RunPhotoService service;

  setUp(() {
    remote = FakeRemote(); // signed in as 'u1'
    service = RunPhotoService(
      remote: remote,
      db: DatabaseService.instance,
      documentsDir: () async => Directory.systemTemp,
      process: fakeProcess,
    );
  });

  Widget host(Widget child) => MaterialApp(
    theme: ThemeData(extensions: const [AppColors.dark]),
    home: child,
  );

  testWidgets("a friend's photo can be reported with a reason", (t) async {
    await t.pumpWidget(
      host(
        RunPhotoViewerScreen(
          images: [_image('p1', 'friend')],
          allowReport: true,
          service: service,
        ),
      ),
    );

    await t.tap(find.byKey(const Key('run-photo-viewer-more')));
    await t.pumpAndSettle();
    expect(find.text('Report photo'), findsOneWidget);
    await t.tap(find.byKey(const Key('report-reason-harassment')));
    await t.pumpAndSettle();

    expect(remote.reports.single['target_id'], 'p1');
    expect(remote.reports.single['reason'], 'harassment');
    expect(find.text("Thanks. We'll review this photo."), findsOneWidget);
  });

  testWidgets('own runs never offer reporting', (t) async {
    await t.pumpWidget(
      host(
        RunPhotoViewerScreen(
          images: [_image('p1', 'friend')],
          allowReport: false,
          service: service,
        ),
      ),
    );
    expect(find.byKey(const Key('run-photo-viewer-more')), findsNothing);
  });

  testWidgets('my own photo seen from the feed is not reportable', (t) async {
    await t.pumpWidget(
      host(
        RunPhotoViewerScreen(
          images: [_image('p1', 'u1')],
          allowReport: true,
          service: service,
        ),
      ),
    );
    expect(find.byKey(const Key('run-photo-viewer-more')), findsNothing);
  });
}
