/// Route map and photo viewer audit fixes: 48 px / dimming zoom buttons, a
/// spoken map description, the offline-tiles notice, and a viewer with
/// announced photos, double-tap zoom, swipe-down to close, a scrim and
/// honest problem states.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:run_app/models/run_photo.dart';
import 'package:run_app/screens/route_map_fullscreen_screen.dart';
import 'package:run_app/screens/run_photo_viewer_screen.dart';
import 'package:run_app/services/run_photo_service.dart';
import 'package:run_app/theme/app_theme.dart';
import 'package:run_app/utils/database_service.dart';
import 'package:run_app/widgets/run_photos_section.dart';

import '../services/run_photo_fakes.dart';

final _route = <LatLng>[
  for (var i = 0; i <= 40; i++)
    LatLng(12.97 + i * 0.0004, 77.59 + (i.isEven ? 0.0002 : 0) + i * 0.0003),
];

// A 1x1 transparent PNG.
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

RunPhotoImage _image(String id, {ImageProvider? display, bool thumb = true}) =>
    RunPhotoImage(
      RunPhoto(
        id: id,
        position: 0,
        cloudRunId: 9,
        storagePath: 'friend/9/$id.jpg',
        thumbPath: 'friend/9/${id}_t.jpg',
        state: RunPhotoState.uploaded,
        createdAt: DateTime.utc(2026, 11, 9),
      ),
      thumb: thumb ? MemoryImage(_png) : null,
      display: display ?? MemoryImage(_png),
    );

void main() {
  group('Route map', () {
    Future<void> pumpMap(WidgetTester t) async {
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: RouteMapFullscreenScreen(route: _route, tilesEnabled: false),
        ),
      );
      await t.pump(const Duration(milliseconds: 300));
    }

    testWidgets('buttons are 48 px and the map describes itself', (t) async {
      final handle = t.ensureSemantics();
      await pumpMap(t);
      for (final key in const [
        'route-map-close',
        'route-map-zoom-in',
        'route-map-zoom-out',
        'route-map-fit',
      ]) {
        expect(t.getSize(find.byKey(Key(key))).width, greaterThanOrEqualTo(48));
        expect(
          t.getSize(find.byKey(Key(key))).height,
          greaterThanOrEqualTo(48),
        );
      }
      expect(
        find.bySemanticsLabel(
          RegExp(r'^Map of your route\. The start and finish are marked'),
        ),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('zoom buttons dim at the limits', (t) async {
      await pumpMap(t);
      VoidCallback? tapOf(String key) => t
          .widget<InkWell>(
            find.descendant(
              of: find.byKey(Key(key)),
              matching: find.byType(InkWell),
            ),
          )
          .onTap;
      expect(tapOf('route-map-zoom-in'), isNotNull);
      for (var i = 0; i < 25; i++) {
        await t.tap(find.byKey(const Key('route-map-zoom-out')));
        await t.pump();
      }
      expect(tapOf('route-map-zoom-out'), isNull);
      expect(tapOf('route-map-zoom-in'), isNotNull);
      for (var i = 0; i < 30; i++) {
        await t.tap(find.byKey(const Key('route-map-zoom-in')));
        await t.pump();
      }
      expect(tapOf('route-map-zoom-in'), isNull);
      expect(tapOf('route-map-zoom-out'), isNotNull);
      expect(
        MapCamera.maybeOf(t.element(find.byType(PolylineLayer)))!.zoom,
        RouteMapFullscreenScreen.maxZoom,
      );
    });

    testWidgets('a few failed tiles tell you the map is offline', (t) async {
      await pumpMap(t);
      final state = t.state(find.byType(RouteMapFullscreenScreen)) as dynamic;
      expect(find.byKey(const Key('route-map-tiles-failed')), findsNothing);
      state.onTileError(Exception('offline'), null);
      state.onTileError(Exception('offline'), null);
      await t.pump();
      expect(find.byKey(const Key('route-map-tiles-failed')), findsNothing);
      state.onTileError(Exception('offline'), null);
      await t.pump();
      expect(find.byKey(const Key('route-map-tiles-failed')), findsOneWidget);
      expect(find.textContaining('Your route is still shown'), findsOneWidget);
    });
  });

  group('Photo viewer', () {
    late FakeRemote remote;
    late RunPhotoService service;

    setUp(() {
      remote = FakeRemote();
      service = RunPhotoService(
        remote: remote,
        db: DatabaseService.instance,
        documentsDir: () async => Directory.systemTemp,
        process: fakeProcess,
      );
    });

    Widget viewer(List<RunPhotoImage> images, {bool report = false}) =>
        MaterialApp(
          theme: AppTheme.dark,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => RunPhotoViewerScreen(
                      images: images,
                      allowReport: report,
                      service: service,
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        );

    Future<void> open(WidgetTester t, Widget w) async {
      await t.pumpWidget(w);
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
    }

    testWidgets('photos are announced and paging has actions', (t) async {
      final handle = t.ensureSemantics();
      await open(t, viewer([_image('a'), _image('b'), _image('c')]));
      expect(find.bySemanticsLabel('Photo 1 of 3'), findsOneWidget);
      int actions() => t
          .getSemantics(find.byType(PageView))
          .getSemanticsData()
          .customSemanticsActionIds!
          .length;
      expect(actions(), 1); // only Next on the first photo

      await t.fling(find.byType(PageView), const Offset(-400, 0), 1200);
      await t.pumpAndSettle();
      expect(find.text('2 / 3'), findsOneWidget);
      expect(find.bySemanticsLabel('Photo 2 of 3'), findsOneWidget);
      expect(actions(), 2); // Next and Previous
      handle.dispose();
    });

    testWidgets('double-tap zooms in and back out', (t) async {
      await open(t, viewer([_image('a')]));
      double scale() => t
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController!
          .value
          .getMaxScaleOnAxis();
      expect(scale(), 1);
      final page = find.byKey(const Key('run-photo-page'));
      await t.tap(page);
      await t.pump(const Duration(milliseconds: 60));
      await t.tap(page);
      await t.pumpAndSettle();
      expect(scale(), closeTo(2.5, 0.01));
      await t.tap(page);
      await t.pump(const Duration(milliseconds: 60));
      await t.tap(page);
      await t.pumpAndSettle();
      expect(scale(), closeTo(1, 0.01));
    });

    testWidgets('a quick swipe down closes it', (t) async {
      await open(t, viewer([_image('a')]));
      expect(find.byType(RunPhotoViewerScreen), findsOneWidget);
      await t.fling(
        find.byKey(const Key('run-photo-page')),
        const Offset(0, 500),
        2500,
      );
      await t.pumpAndSettle();
      expect(find.byType(RunPhotoViewerScreen), findsNothing);
    });

    testWidgets('a scrim sits behind the controls; ⋯ says Report photo', (
      t,
    ) async {
      await open(t, viewer([_image('a'), _image('b')], report: true));
      expect(find.byKey(const Key('run-photo-viewer-scrim')), findsOneWidget);
      expect(find.byTooltip('Report photo'), findsOneWidget);
      expect(find.byTooltip('More'), findsNothing);
    });

    testWidgets('a photo that is not available says so', (t) async {
      final none = RunPhotoImage(_image('x').photo);
      await open(t, viewer([none]));
      expect(find.text("This photo isn't available."), findsOneWidget);
    });

    testWidgets('a photo without a thumbnail shows a loading cue', (t) async {
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: RunPhotoViewerScreen(
            images: [_image('slow', thumb: false, display: _NeverLoads())],
            service: service,
          ),
        ),
      );
      await t.pump();
      expect(find.byKey(const Key('run-photo-loading')), findsOneWidget);
    });
  });
}

/// An image that never finishes loading.
class _NeverLoads extends ImageProvider<_NeverLoads> {
  @override
  Future<_NeverLoads> obtainKey(ImageConfiguration configuration) =>
      Future.value(this);

  @override
  ImageStreamCompleter loadImage(
    _NeverLoads key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(Completer<ImageInfo>().future);
}
