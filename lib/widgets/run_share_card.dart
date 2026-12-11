import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:share_plus/share_plus.dart';

import 'glass_surface.dart';
import 'route_trace_painter.dart';
import 'run_photos_section.dart';
import 'share_card_painters.dart';
import '../services/analytics_service.dart';
import '../services/location_service.dart';
import '../services/share_context_loader.dart';
import '../services/social_share_service.dart';
import '../models/training_phase.dart';
import '../theme/app_colors.dart';
import '../utils/max_share_lines.dart';

/// Everything the share card needs to render, independent of where the run
/// came from (post-run summary or history detail).
class ShareRunData {
  final double distanceKm;
  final String averagePace; // "m:ss" per km
  final int durationSeconds;
  final DateTime date;
  final String workoutType;
  final List<Map<String, double>> gpsPoints; // {'lat': .., 'lng': ..}
  final bool useMiles;

  /// Total climb in metres, when the source has it (Route Hero's ELEV).
  final double? elevationGainM;

  /// City the run was in. When null the share sheet reverse-geocodes the
  /// route's first point; only the city name is ever shown, never
  /// coordinates.
  final String? city;

  /// Kilometre splits in order (Split Receipt). The last may be partial.
  final List<ShareSplit> splits;

  /// Altitude samples in metres, in distance order (Elevation Strip).
  final List<double> elevationProfileM;

  /// Perceived effort 1–10, when logged (Max's "tough day" line).
  final int? rpe;

  /// True when this run set a best effort (Max's PB line).
  final bool isPersonalBest;

  /// Calories for the run, as the run's own screen shows them (Vertical
  /// Stats). Null when unknown.
  final int? calories;

  /// Average heart rate in bpm, only when the run had an HR source.
  final int? avgHeartRate;

  const ShareRunData({
    required this.distanceKm,
    required this.averagePace,
    required this.durationSeconds,
    required this.date,
    required this.workoutType,
    required this.gpsPoints,
    required this.useMiles,
    this.elevationGainM,
    this.city,
    this.splits = const [],
    this.elevationProfileM = const [],
    this.rpe,
    this.isPersonalBest = false,
    this.calories,
    this.avgHeartRate,
  });
}

/// One split: how far it covered and how long it took.
class ShareSplit {
  final double distanceKm;
  final int seconds;

  const ShareSplit({required this.distanceKm, required this.seconds});

  /// From the stored `{'km': n, 'seconds': delta}` maps (full kilometres
  /// only); the leftover distance/time after the last full km becomes a
  /// partial split.
  static List<ShareSplit> fromRecordSplits(
    List<Map<String, dynamic>> raw, {
    required double totalKm,
    required int totalSeconds,
  }) {
    final out = <ShareSplit>[];
    for (final m in raw) {
      final sec = (m['seconds'] as num?)?.toInt();
      if (sec == null || sec <= 0) continue;
      out.add(ShareSplit(distanceKm: 1, seconds: sec));
    }
    if (out.isEmpty) return out;
    final restKm = totalKm - out.length;
    final restSec = totalSeconds - out.fold<int>(0, (a, s) => a + s.seconds);
    if (restKm >= 0.05 && restSec > 0) {
      out.add(ShareSplit(distanceKm: restKm, seconds: restSec));
    }
    return out;
  }

  /// Altitude values from stored track samples (`{'alt': m, ...}`).
  static List<double> elevationFromTrackSamples(
    List<Map<String, dynamic>> samples,
  ) => [
    for (final s in samples)
      if (s['alt'] is num) (s['alt'] as num).toDouble(),
  ];
}

/// Layout of the exported card. Every template renders on a fully
/// transparent canvas at the same story size, for overlaying on the user's
/// own photos/videos. Units follow the share sheet's km/mi toggle.
enum ShareCardTemplate {
  splitReceipt,
  highlighter,
  maxSays,
  planProgress,
  elevationStrip,
  dayStamp,
  routeHero,
  bigNumber,
  blueprint,
  console,
  postmark,
  full,
  overlayDuo,
  overlayTrio,
  verticalMetrics,
  verticalStats,
  verticalRoute,
  splitStrips,
  splitColumns,
  telemetryHud,
  raceTicket,
}

String _labelOf(ShareCardTemplate t) => switch (t) {
  ShareCardTemplate.splitReceipt => 'Split Receipt',
  ShareCardTemplate.highlighter => 'Highlighter',
  ShareCardTemplate.maxSays => 'Coach Says',
  ShareCardTemplate.planProgress => 'Plan Progress',
  ShareCardTemplate.elevationStrip => 'Elevation Strip',
  ShareCardTemplate.dayStamp => 'Day Stamp',
  ShareCardTemplate.routeHero => 'Route Hero',
  ShareCardTemplate.bigNumber => 'Big Number',
  ShareCardTemplate.blueprint => 'Blueprint',
  ShareCardTemplate.console => 'Console',
  ShareCardTemplate.postmark => 'Postmark',
  ShareCardTemplate.full => 'Full Map Route',
  ShareCardTemplate.overlayDuo => 'Overlay Duo',
  ShareCardTemplate.overlayTrio => 'Overlay Trio',
  ShareCardTemplate.verticalMetrics => 'Vertical Stack',
  ShareCardTemplate.verticalStats => 'Vertical Stats',
  ShareCardTemplate.verticalRoute => 'Vertical Route',
  ShareCardTemplate.splitStrips => 'Split Strips',
  ShareCardTemplate.splitColumns => 'Split Columns',
  ShareCardTemplate.telemetryHud => 'Telemetry HUD',
  ShareCardTemplate.raceTicket => 'Race Ticket',
};

/// Templates that need data a run may not have are left out of the picker.
bool _templateAvailable(ShareCardTemplate t, ShareRunData d) => switch (t) {
  // Split Receipt always works: without recorded splits it shows only the
  // totals block (TOTAL / TIME / AVG PACE / ELEV GAIN).
  ShareCardTemplate.elevationStrip => d.elevationProfileM.length >= 2,
  ShareCardTemplate.verticalRoute => d.gpsPoints.length >= 2,
  ShareCardTemplate.splitStrips ||
  ShareCardTemplate.splitColumns => d.splits.isNotEmpty,
  _ => true,
};

/// Accent colours offered in the share sheet. These are export colours
/// baked into the PNG (they mirror the workout* / chartAccent token hex
/// values), so they're fixed rather than theme-dependent. `null` = each
/// template's own default.
const List<Color?> shareAccentOptions = [
  null,
  Color(0xFFFFFFFF),
  Color(0xFF00E5CC),
  Color(0xFFFFB300),
  Color(0xFFFF007F),
  Color(0xFF00B0FF),
  Color(0xFF00E676),
];

/// What sits behind the card in the share sheet. [transparent] exports a
/// transparent sticker; every other backdrop (gradients or the user's
/// photo) is baked into the exported PNG.
enum ShareBackdrop { transparent, golden, night, bright, photo }

String _backdropLabel(ShareBackdrop b) => switch (b) {
  ShareBackdrop.transparent => 'Transparent',
  ShareBackdrop.golden => 'Golden',
  ShareBackdrop.night => 'Night',
  ShareBackdrop.bright => 'Bright',
  ShareBackdrop.photo => 'Your photo',
};

/// Opens a bottom sheet with a story-format preview of the run card, a
/// template picker, backdrop / unit / accent controls and quick share/save
/// actions.
///
/// [loadRunPhotos] supplies the run's own photos: when it returns any, "Your
/// photo" offers them first (with the gallery as a fallback).
Future<void> showRunShareSheet(
  BuildContext context,
  ShareRunData data, {
  required String source,
  Future<List<RunPhotoImage>> Function()? loadRunPhotos,
}) {
  return showGlassBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _RunShareSheet(
      data: data,
      source: source,
      loadRunPhotos: loadRunPhotos,
    ),
  );
}

class _RunShareSheet extends StatefulWidget {
  final ShareRunData data;
  final String source;
  final Future<List<RunPhotoImage>> Function()? loadRunPhotos;
  const _RunShareSheet({
    required this.data,
    required this.source,
    this.loadRunPhotos,
  });

  @override
  State<_RunShareSheet> createState() => _RunShareSheetState();
}

class _RunShareSheetState extends State<_RunShareSheet> {
  final GlobalKey _cardKey = GlobalKey();
  ShareCardTemplate _template = ShareCardTemplate.dayStamp;
  ShareBackdrop _backdrop = ShareBackdrop.transparent;
  ImageProvider? _photo;
  late bool _useMiles = widget.data.useMiles;
  Color? _accent;
  String? _city;
  ShareRunContext _runContext = ShareRunContext.empty;
  bool _busy = false;

  String get _templateName => _template.name;

  String get _templateLabel => _labelOf(_template);

  bool get _bakesPhoto => _backdrop == ShareBackdrop.photo && _photo != null;

  /// Golden / Night / Bright gradients are exported with the card; only
  /// Transparent (or "Your photo" before one is picked) gives a sticker.
  bool get _bakesGradient =>
      _backdrop != ShareBackdrop.transparent &&
      _backdrop != ShareBackdrop.photo;

  @override
  void initState() {
    super.initState();
    _city = widget.data.city;
    ShareContextLoader.load(
      runDate: widget.data.date,
      distanceKm: widget.data.distanceKm,
    ).then((ctx) {
      if (mounted) setState(() => _runContext = ctx);
    });
    if (_city == null && widget.data.gpsPoints.isNotEmpty) {
      final p = widget.data.gpsPoints.first;
      LocationService.cityForCoordinates(p['lat']!, p['lng']!).then((city) {
        if (mounted && city != null) setState(() => _city = city);
      });
    }
    // Custom-painted text (Postmark) doesn't relayout on its own when a
    // Google Font finishes downloading — rebuild once they're in.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _rebuildWhenFontsLoad(),
    );
  }

  Future<void> _rebuildWhenFontsLoad() async {
    try {
      await GoogleFonts.pendingFonts();
    } catch (_) {
      // Offline — the card falls back to the platform font.
    }
    if (mounted) setState(() {});
  }

  Future<Uint8List> _renderPng() async {
    await _rebuildWhenFontsLoad();
    await WidgetsBinding.instance.endOfFrame;
    final boundary =
        _cardKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
    // 360x640 logical * 3 = 1080x1920, native story resolution. Without a
    // photo the card has no background, so the PNG keeps its alpha channel.
    final image = await boundary.toImage(pixelRatio: 3.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData!.buffer.asUint8List();
  }

  Future<File> _writeTempPng() async {
    final bytes = await _renderPng();
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/endura_run_${DateTime.now().millisecondsSinceEpoch}.png',
    );
    await file.writeAsBytes(bytes);
    return file;
  }

  Future<void> _logShare(String action) => Analytics.runShared(
    workoutType: widget.data.workoutType,
    source: widget.source,
    style: _bakesPhoto
        ? 'photo'
        : _bakesGradient
        ? 'backdrop_${_backdrop.name}'
        : 'transparent',
    template: _templateName,
    action: action,
    units: _useMiles ? 'mi' : 'km',
    accent: _accent == null
        ? 'default'
        : '#${_accent!.toARGB32().toRadixString(16).substring(2).toUpperCase()}',
  );

  Future<void> _share() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final file = await _writeTempPng();
      await _logShare('share');
      await SharePlus.instance.share(
        ShareParams(files: [XFile(file.path, mimeType: 'image/png')]),
      );
    } catch (e) {
      debugPrint('[RunShareSheet] share failed: $e');
      _showError('Couldn\'t create share image');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Targeted share to a specific app; falls back to the system sheet when
  /// the app isn't installed.
  Future<void> _shareToApp(String packageName, String analyticsAction) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final file = await _writeTempPng();
      await _logShare(analyticsAction);
      final opened = await SocialShareService.shareImageTo(
        file.path,
        packageName,
      );
      if (!opened) {
        await SharePlus.instance.share(
          ShareParams(files: [XFile(file.path, mimeType: 'image/png')]),
        );
      }
    } catch (e) {
      debugPrint('[RunShareSheet] targeted share failed: $e');
      _showError('Couldn\'t create share image');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveToGallery() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final hasAccess = await Gal.hasAccess() || await Gal.requestAccess();
      if (!hasAccess) {
        _showError('Gallery access denied');
        return;
      }
      final bytes = await _renderPng();
      await Gal.putImageBytes(
        bytes,
        name: 'endura_run_${DateTime.now().millisecondsSinceEpoch}',
      );
      await _logShare('save');

      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Saved to gallery')));
      }
    } catch (e) {
      debugPrint('[RunShareSheet] save failed: $e');
      _showError('Couldn\'t save image');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<void> _selectBackdrop(ShareBackdrop b) async {
    HapticFeedback.selectionClick();
    if (b != ShareBackdrop.photo) {
      setState(() => _backdrop = b);
      return;
    }
    // Re-tapping "Your photo" swaps the picture. The run's own photos come
    // first when it has any.
    final runPhotos = await widget.loadRunPhotos?.call() ?? const [];
    if (!mounted) return;
    if (runPhotos.isNotEmpty) {
      final choice = await showGlassBottomSheet<Object>(
        context: context,
        builder: (_) => _RunPhotoChooserSheet(images: runPhotos),
      );
      if (!mounted || choice == null) return;
      if (choice is RunPhotoImage) {
        final provider = choice.display ?? choice.thumb;
        if (provider == null) return;
        await _usePhoto(provider);
        return;
      }
    }
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 2160,
        imageQuality: 92,
      );
      if (picked == null || !mounted) return;
      await _usePhoto(FileImage(File(picked.path)));
    } catch (e) {
      debugPrint('[RunShareSheet] photo pick failed: $e');
      _showError('Couldn\'t open your photos');
    }
  }

  /// Loads [provider] before switching to it, so an export right away
  /// already includes the photo.
  Future<void> _usePhoto(ImageProvider provider) async {
    var failed = false;
    await precacheImage(
      _exportImage(provider),
      context,
      onError: (e, _) {
        failed = true;
        debugPrint('[RunShareSheet] photo preload failed: $e');
      },
    );
    if (!mounted) return;
    if (failed) {
      _showError("Couldn't load that photo");
      return;
    }
    setState(() {
      _photo = provider;
      _backdrop = ShareBackdrop.photo;
    });
  }

  static ImageProvider _exportImage(ImageProvider p) =>
      ResizeImage.resizeIfNeeded(1080, null, p);

  Future<void> _openLayoutPicker() async {
    HapticFeedback.selectionClick();
    final picked = await showGlassBottomSheet<ShareCardTemplate>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _LayoutPickerSheet(
        data: widget.data,
        selected: _template,
        useMiles: _useMiles,
        accent: _accent,
        city: _city,
        runContext: _runContext,
      ),
    );
    if (picked != null && mounted) {
      setState(() => _template = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final previewHeight = MediaQuery.of(context).size.height * 0.42;

    return Container(
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        top: 12,
        bottom: MediaQuery.of(context).padding.bottom + 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: c.divider,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Share your run',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: c.textPrimary,
              ),
            ),
            const SizedBox(height: 14),

            SizedBox(
              height: previewHeight,
              child: Center(child: _preview()),
            ),
            const SizedBox(height: 8),
            Text(
              _bakesPhoto
                  ? 'Exports with your photo'
                  : _bakesGradient
                  ? 'Exports with this background'
                  : 'Exports as a transparent sticker',
              style: TextStyle(fontSize: 11.5, color: c.textSecondary),
            ),
            const SizedBox(height: 12),

            GestureDetector(
              onTap: _openLayoutPicker,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: c.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      PhosphorIconsRegular.gridFour,
                      size: 15,
                      color: c.accent,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '$_templateLabel · Change layout',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),

            _buildBackdropRow(),
            const SizedBox(height: 12),
            _buildUnitsAndAccentRow(),
            const SizedBox(height: 18),

            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Wrap(
                alignment: WrapAlignment.spaceEvenly,
                runSpacing: 12,
                children: [
                  _buildQuickAction(
                    label: 'Instagram',
                    asset: 'assets/instagram_logo.png',
                    onTap: () => _shareToApp(
                      SocialShareService.instagramPackage,
                      'instagram',
                    ),
                  ),
                  _buildQuickAction(
                    label: 'WhatsApp',
                    asset: 'assets/whatsapp_logo.png',
                    onTap: () => _shareToApp(
                      SocialShareService.whatsappPackage,
                      'whatsapp',
                    ),
                  ),
                  _buildQuickAction(
                    label: 'Save',
                    icon: PhosphorIconsRegular.downloadSimple,
                    color: c.textPrimary,
                    onTap: _saveToGallery,
                  ),
                  _buildQuickAction(
                    label: 'More',
                    icon: PhosphorIconsRegular.export,
                    color: c.textPrimary,
                    onTap: _share,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Story preview. The transparency checkerboard sits OUTSIDE the
  /// RepaintBoundary so sticker exports keep their alpha channel; gradient
  /// backdrops and a picked photo sit inside it so they're baked into the PNG.
  Widget _preview() {
    return FittedBox(
      fit: BoxFit.contain,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: SizedBox(
          width: RunShareCard.width,
          height: RunShareCard.height,
          child: Stack(
            children: [
              if (!_bakesPhoto && !_bakesGradient)
                Positioned.fill(child: ShareBackdropFill(backdrop: _backdrop)),
              RepaintBoundary(
                key: _cardKey,
                child: SizedBox(
                  width: RunShareCard.width,
                  height: RunShareCard.height,
                  child: Stack(
                    children: [
                      if (_bakesGradient)
                        Positioned.fill(
                          child: ShareBackdropFill(backdrop: _backdrop),
                        ),
                      if (_bakesPhoto)
                        Positioned.fill(
                          child: Image(
                            image: _exportImage(_photo!),
                            fit: BoxFit.cover,
                          ),
                        ),
                      RunShareCard(
                        data: widget.data,
                        template: _template,
                        useMiles: _useMiles,
                        accent: _accent,
                        city: _city,
                        runContext: _runContext,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBackdropRow() {
    final c = context.colors;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(
        children: [
          for (final b in ShareBackdrop.values) ...[
            if (b != ShareBackdrop.values.first) const SizedBox(width: 8),
            _chip(
              label: _backdropLabel(b),
              icon: b == ShareBackdrop.photo
                  ? PhosphorIconsRegular.image
                  : null,
              selected: _backdrop == b,
              onTap: () => _selectBackdrop(b),
              c: c,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildUnitsAndAccentRow() {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(
        children: [
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: c.border),
            ),
            padding: const EdgeInsets.all(3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final miles in [false, true])
                  Semantics(
                    button: true,
                    selected: _useMiles == miles,
                    label: miles ? 'Miles' : 'Kilometres',
                    child: GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _useMiles = miles);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: _useMiles == miles
                              ? c.chartAccent.withValues(alpha: 0.14)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          miles ? 'mi' : 'km',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _useMiles == miles
                                ? c.textPrimary
                                : c.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final a in shareAccentOptions) ...[
                    _swatch(a, c),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip({
    required String label,
    IconData? icon,
    required bool selected,
    required VoidCallback onTap,
    required AppColors c,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? c.chartAccent.withValues(alpha: 0.08)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: selected ? c.chartAccent : c.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 15, color: c.textPrimary),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: selected ? c.textPrimary : c.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _swatch(Color? color, AppColors c) {
    final selected = _accent == color;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _accent = color);
      },
      child: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? c.textPrimary : c.border,
            width: 2,
          ),
        ),
        padding: const EdgeInsets.all(2),
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
            // "Template default" — a mini wheel of the defaults it can mean.
            gradient: color == null
                ? const SweepGradient(
                    colors: [
                      Color(0xFFFFFFFF),
                      Color(0xFFFFFFFF),
                      Color(0xFFFFB300),
                      Color(0xFFFFB300),
                      Color(0xFF00E5CC),
                      Color(0xFF00E5CC),
                      Color(0xFFFF007F),
                      Color(0xFFFF007F),
                    ],
                    stops: [0, .25, .25, .5, .5, .75, .75, 1],
                  )
                : null,
          ),
        ),
      ),
    );
  }

  Widget _buildQuickAction({
    required String label,
    IconData? icon,
    String? asset,
    Color? color,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    final tint = color ?? c.textPrimary;
    return GestureDetector(
      onTap: _busy ? null : onTap,
      child: Opacity(
        opacity: _busy ? 0.4 : 1.0,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: asset != null
                  // Brand logos carry their own color — neutral circle.
                  ? BoxDecoration(
                      color: c.surface,
                      shape: BoxShape.circle,
                      border: Border.all(color: c.border),
                    )
                  : BoxDecoration(
                      color: tint.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                      border: Border.all(color: tint.withValues(alpha: 0.35)),
                    ),
              child: asset != null
                  ? Padding(
                      padding: const EdgeInsets.all(14),
                      child: Image.asset(asset, fit: BoxFit.contain),
                    )
                  : Icon(icon, size: 24, color: tint),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: c.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Background behind the card: the transparency checkerboard (preview only,
/// never exported) or a Golden / Night / Bright gradient, which is exported
/// with the card.
class ShareBackdropFill extends StatelessWidget {
  final ShareBackdrop backdrop;
  const ShareBackdropFill({super.key, required this.backdrop});

  @override
  Widget build(BuildContext context) {
    switch (backdrop) {
      case ShareBackdrop.transparent:
      case ShareBackdrop.photo:
        return CustomPaint(painter: _CheckerboardPainter());
      case ShareBackdrop.golden:
        return const Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xFFF08A4B),
                    Color(0xFFC2556B),
                    Color(0xFF5B2A6E),
                    Color(0xFF1E1630),
                  ],
                  stops: [0, .38, .7, 1],
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0.4, -0.45),
                  radius: 0.75,
                  colors: [Color(0xD9FFC478), Color(0x00FFC478)],
                ),
              ),
            ),
          ],
        );
      case ShareBackdrop.night:
        return Stack(
          fit: StackFit.expand,
          children: [
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xFF0B1630),
                    Color(0xFF13224A),
                    Color(0xFF1B1B2A),
                  ],
                  stops: [0, .45, 1],
                ),
              ),
            ),
            for (final (align, color) in const [
              (Alignment(-0.56, -0.4), Color(0xB3FFBE5A)),
              (Alignment(0.56, -0.56), Color(0x9978BEFF)),
              (Alignment(0.28, 0.24), Color(0x73FF5A78)),
              (Alignment(-0.4, 0.48), Color(0x80FFDC8C)),
            ])
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: align,
                    radius: 0.12,
                    colors: [color, color.withValues(alpha: 0)],
                  ),
                ),
              ),
          ],
        );
      case ShareBackdrop.bright:
        return const Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xFFBFE3F7),
                    Color(0xFFDCEFF8),
                    Color(0xFFEAD9B8),
                    Color(0xFFD9C49A),
                  ],
                  stops: [0, .48, .62, 1],
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0, -0.8),
                  radius: 0.8,
                  colors: [Color(0xFFFFFFFF), Color(0x00FFFFFF)],
                ),
              ),
            ),
          ],
        );
    }
  }
}

/// "Pick a layout" bottom sheet — a grid of live thumbnails over a
/// checkerboard. Pops the tapped [ShareCardTemplate].
class _LayoutPickerSheet extends StatelessWidget {
  final ShareRunData data;
  final ShareCardTemplate selected;
  final bool useMiles;
  final Color? accent;
  final String? city;
  final ShareRunContext runContext;

  const _LayoutPickerSheet({
    required this.data,
    required this.selected,
    required this.useMiles,
    required this.accent,
    required this.city,
    required this.runContext,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final templates = ShareCardTemplate.values
        .where((t) => _templateAvailable(t, data))
        .toList();

    return DraggableScrollableSheet(
      initialChildSize: 0.82,
      maxChildSize: 0.92,
      minChildSize: 0.5,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 12),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: c.divider,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Pick a layout',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(
                        PhosphorIconsRegular.x,
                        color: c.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: GridView.builder(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 20,
                    crossAxisSpacing: 14,
                    childAspectRatio: 0.62,
                  ),
                  itemCount: templates.length,
                  itemBuilder: (context, i) =>
                      _buildThumbnail(context, templates[i]),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildThumbnail(BuildContext context, ShareCardTemplate t) {
    final c = context.colors;
    final isSelected = t == selected;
    return Semantics(
      button: true,
      selected: isSelected,
      child: GestureDetector(
        onTap: () => Navigator.of(context).pop(t),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Container(
                width: double.infinity,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isSelected ? c.accent : c.border,
                    width: isSelected ? 2 : 1,
                  ),
                ),
                child: CustomPaint(
                  painter: _CheckerboardPainter(),
                  child: FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(
                      width: RunShareCard.width,
                      height: RunShareCard.height,
                      child: IgnorePointer(
                        child: RunShareCard(
                          data: data,
                          template: t,
                          useMiles: useMiles,
                          accent: accent,
                          city: city,
                          runContext: runContext,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _labelOf(t),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: c.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The story-format (9:16) card itself. Every template has NO background —
/// text and route float on alpha so the exported PNG can be dropped over any
/// photo. All text carries a soft drop shadow for legibility on bright
/// backgrounds.
class RunShareCard extends StatelessWidget {
  final ShareRunData data;
  final ShareCardTemplate template;

  /// Distance/pace units; null follows [ShareRunData.useMiles].
  final bool? useMiles;

  /// Accent for routes / highlights; null = each template's default.
  final Color? accent;

  /// Resolved city, overriding [ShareRunData.city].
  final String? city;

  /// Plan position and history signals (Plan Progress, Max Says).
  final ShareRunContext runContext;

  const RunShareCard({
    super.key,
    required this.data,
    this.template = ShareCardTemplate.dayStamp,
    this.useMiles,
    this.accent,
    this.city,
    this.runContext = ShareRunContext.empty,
  });

  static const double width = 360;
  static const double height = 640;

  static const double _kmPerMile = 1.609344;

  /// Tight dark edge + soft halo: keeps solid white text legible on bright
  /// photos without the grey, embossed look a single wide blur gave it.
  static const List<Shadow> _shadow = [
    Shadow(offset: Offset(0, 1), blurRadius: 2.0, color: Color(0x8C000000)),
    Shadow(offset: Offset(0, 0), blurRadius: 8.0, color: Color(0x4D000000)),
  ];

  // ── Athletic condensed identity — Full Map Route & Vertical Stack ───────
  // The italic serif styles used by Overlay Duo/Trio are a separate,
  // unrelated typographic system.

  /// `ENDURA` watermark. 22px (was 17): at 17 with wide tracking it read as
  /// a faint caption next to Strava's solid logo.
  static TextStyle get _brandMarkStyle => GoogleFonts.barlowCondensed(
    fontSize: 22,
    fontWeight: FontWeight.w900,
    letterSpacing: 3,
    color: Colors.white,
    shadows: _shadow,
  );

  /// Distance/Pace/Time values.
  static TextStyle get _mapMetricValueStyle => GoogleFonts.barlowCondensed(
    fontWeight: FontWeight.w700,
    letterSpacing: -0.5,
    color: Colors.white,
    fontFeatures: const [FontFeature.tabularFigures()],
    shadows: _shadow,
  );

  /// DISTANCE/PACE/TIME labels. Solid white, 13px bold (was 80% white,
  /// 11px semi-bold, which looked grey once exported).
  static TextStyle get _mapMetricLabelStyle => GoogleFonts.inter(
    fontWeight: FontWeight.w700,
    fontSize: 13,
    letterSpacing: 1.2,
    color: Colors.white,
    shadows: _shadow,
  );

  // ── Units & formatting ──────────────────────────────────────────────────

  bool get _miles => useMiles ?? data.useMiles;
  String get _unit => _miles ? 'mi' : 'km';
  String get _unitUpper => _unit.toUpperCase();
  double get _distance =>
      _miles ? data.distanceKm / _kmPerMile : data.distanceKm;
  String get _distance2 => _distance.toStringAsFixed(2);

  /// Pace in the selected unit as "m:ss", or `--:--` when unparseable.
  String get _pace {
    final parts = data.averagePace.split(':');
    final m = parts.isNotEmpty ? int.tryParse(parts[0]) : null;
    final s = parts.length > 1 ? int.tryParse(parts[1]) : null;
    if (m == null || s == null) return '--:--';
    var secs = (m * 60 + s).toDouble();
    if (_miles) secs *= _kmPerMile;
    final total = secs.round();
    return '${total ~/ 60}:${(total % 60).toString().padLeft(2, '0')}';
  }

  /// `5′08″` — pace with prime marks.
  String get _paceTicks {
    final parts = _pace.split(':');
    return parts.length == 2 ? '${parts[0]}′${parts[1]}″' : _pace;
  }

  String get _distanceText => '$_distance2 $_unit';
  String get _distanceTextShort => '${_distance.toStringAsFixed(1)} $_unit';
  String get _paceText => '$_pace /$_unit';

  /// "Xh Ym Zs" or "Xm Ys".
  String _formatDurationWords(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    if (h > 0) return '${h}h ${m}m ${s}s';
    return '${m}m ${s}s';
  }

  /// "42:21" or "3:28:05".
  String get _clock {
    final d = data.durationSeconds;
    final h = d ~/ 3600;
    final m = (d % 3600) ~/ 60;
    final s = (d % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
  }

  String? get _elevation {
    final e = data.elevationGainM;
    if (e == null) return null;
    return _miles ? '${(e * 3.28084).round()} FT' : '${e.round()} M';
  }

  String get _typeLabel {
    final t = data.workoutType.trim().toLowerCase();
    if (t.isEmpty) return 'RUN';
    return switch (t) {
      'interval' || 'intervals' => 'INTERVALS',
      'race' => 'RACE',
      _ => t.contains('run') ? t.toUpperCase() : '${t.toUpperCase()} RUN',
    };
  }

  String? get _city {
    final c = (city ?? data.city)?.trim();
    return (c == null || c.isEmpty) ? null : c.toUpperCase();
  }

  String get _dayName => DateFormat('EEEE').format(data.date).toUpperCase();
  String get _dateShort => DateFormat('dd MMM').format(data.date).toUpperCase();
  String get _dateLong =>
      DateFormat('dd MMM yyyy').format(data.date).toUpperCase();

  Color _accentOr(Color fallback) => accent ?? fallback;

  @override
  Widget build(BuildContext context) {
    final content = switch (template) {
      ShareCardTemplate.splitReceipt => _buildSplitReceiptContent(),
      ShareCardTemplate.highlighter => _buildHighlighterContent(),
      ShareCardTemplate.maxSays => _buildMaxSaysContent(),
      ShareCardTemplate.planProgress => _buildPlanProgressContent(),
      ShareCardTemplate.elevationStrip => _buildElevationStripContent(),
      ShareCardTemplate.dayStamp => _buildDayStampContent(),
      ShareCardTemplate.routeHero => _buildRouteHeroContent(),
      ShareCardTemplate.bigNumber => _buildBigNumberContent(),
      ShareCardTemplate.blueprint => _buildBlueprintContent(),
      ShareCardTemplate.console => _buildConsoleContent(),
      ShareCardTemplate.postmark => _buildPostmarkContent(),
      ShareCardTemplate.full => _buildFullContent(),
      ShareCardTemplate.overlayDuo => _buildOverlayDuoContent(),
      ShareCardTemplate.overlayTrio => _buildOverlayTrioContent(),
      ShareCardTemplate.verticalMetrics => _buildVerticalMetricsContent(),
      ShareCardTemplate.verticalStats => _buildVerticalStatsContent(),
      ShareCardTemplate.verticalRoute => _buildVerticalRouteContent(),
      ShareCardTemplate.splitStrips => _buildSplitStripsContent(),
      ShareCardTemplate.splitColumns => _buildSplitColumnsContent(),
      ShareCardTemplate.telemetryHud => _buildTelemetryHudContent(),
      ShareCardTemplate.raceTicket => _buildRaceTicketContent(),
    };

    // The card is a fixed-size design that gets exported as an image: the
    // phone's text-size setting must not change what is shared.
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
      child: SizedBox(
        width: width,
        height: height,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 32, 28, 28),
          child: content,
        ),
      ),
    );
  }

  Widget _route({
    required Color color,
    required double strokeWidth,
    bool startDot = false,
    double padding = 4,
  }) {
    if (data.gpsPoints.length < 2) return const SizedBox.expand();
    return CustomPaint(
      size: Size.infinite,
      painter: RouteTracePainter(
        points: data.gpsPoints,
        color: color,
        strokeWidth: strokeWidth,
        padding: padding,
        dropShadow: true,
        startDot: startDot,
      ),
    );
  }

  // ── Day Stamp — huge day name, route, distance ──────────────────────────

  Widget _buildDayStampContent() {
    final display = GoogleFonts.unbounded(
      fontWeight: FontWeight.w900,
      color: Colors.white,
      shadows: _shadow,
    );
    return Column(
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            _dayName,
            maxLines: 1,
            style: display.copyWith(fontSize: 46.8, letterSpacing: -1.1),
          ),
        ),
        const SizedBox(height: 9),
        Text(
          '$_typeLabel · $_dateShort',
          style: GoogleFonts.inter(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.6,
            color: Colors.white,
            shadows: _shadow,
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 21),
            child: SizedBox(
              width: 223,
              child: _route(color: _accentOr(Colors.white), strokeWidth: 5),
            ),
          ),
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: _distance2),
                TextSpan(
                  text: ' $_unitUpper',
                  style: const TextStyle(fontSize: 23.4, letterSpacing: 0),
                ),
              ],
            ),
            maxLines: 1,
            style: display.copyWith(fontSize: 46.8, letterSpacing: -1.4),
          ),
        ),
        const SizedBox(height: 11),
        Text(
          '$_pace /$_unit  ·  $_clock',
          style: GoogleFonts.inter(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
            color: Colors.white,
            shadows: _shadow,
          ),
        ),
        const SizedBox(height: 21),
        Text('ENDURA', style: _brandMarkStyle),
      ],
    );
  }

  // ── Route Hero — big route, heavy distance, labelled stat row ───────────

  Widget _buildRouteHeroContent() {
    final heavy = GoogleFonts.archivo(
      fontWeight: FontWeight.w800,
      color: Colors.white,
      shadows: _shadow,
    );
    final elev = _elevation;
    Widget stat(String label, String value) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.3,
            color: Colors.white,
            shadows: _shadow,
          ),
        ),
        const SizedBox(height: 4),
        Text(value, style: heavy.copyWith(fontSize: 16, letterSpacing: 0.8)),
      ],
    );

    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 22),
            child: SizedBox(
              width: 304,
              child: _route(
                color: _accentOr(Colors.white),
                strokeWidth: 5.5,
                startDot: true,
              ),
            ),
          ),
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: _distance2),
                TextSpan(
                  text: ' $_unitUpper',
                  style: const TextStyle(fontSize: 31.7, letterSpacing: 0),
                ),
              ],
            ),
            maxLines: 1,
            style: heavy.copyWith(fontSize: 61, letterSpacing: -2.2, height: 1),
          ),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final w in [
                stat('PACE', '$_paceTicks /$_unitUpper'),
                stat('TIME', _clock),
                elev != null ? stat('ELEV', elev) : stat('DATE', _dateShort),
              ])
                Flexible(
                  child: FittedBox(fit: BoxFit.scaleDown, child: w),
                ),
            ],
          ),
        ),
        const SizedBox(height: 25),
        Text('ENDURA', style: _brandMarkStyle),
      ],
    );
  }

  // ── Big Number — width-filling distance, details in the corners ─────────

  Widget _buildBigNumberContent() {
    final label = GoogleFonts.inter(
      fontSize: 12.5,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.4,
      height: 1.35,
      color: Colors.white,
      shadows: _shadow,
    );
    final anton = GoogleFonts.anton(color: Colors.white, shadows: _shadow);
    Widget corner(String l, String v, {bool right = false}) => Column(
      crossAxisAlignment: right
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        Text(l, style: label),
        Text(v, style: anton.copyWith(fontSize: 23, height: 1.05)),
      ],
    );

    return Column(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _fit(Text('${_dayName.substring(0, 3)} $_dateShort', style: label)),
            const SizedBox(width: 12),
            _fit(Text(_typeLabel, style: label)),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  _distance2,
                  maxLines: 1,
                  style: anton.copyWith(
                    fontSize: 144,
                    height: 1,
                    letterSpacing: -2.2,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 5, top: 10),
              child: RotatedBox(
                quarterTurns: 1,
                child: Text(
                  _unitUpper,
                  style: anton.copyWith(
                    fontSize: 32,
                    letterSpacing: 3.6,
                    color: _accentOr(Colors.white),
                  ),
                ),
              ),
            ),
          ],
        ),
        Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _fit(corner('PACE', '$_pace/$_unit')),
                const SizedBox(width: 12),
                _fit(corner('TIME', _clock, right: true)),
              ],
            ),
            const SizedBox(height: 22),
            Text('ENDURA', style: _brandMarkStyle),
          ],
        ),
      ],
    );
  }

  /// Lets one side of a space-between row shrink instead of overflowing.
  Widget _fit(Widget child) => Flexible(
    child: FittedBox(fit: BoxFit.scaleDown, child: child),
  );

  // ── Blueprint — route on a dot grid, survey-plot furniture ──────────────

  static const Size _plotSize = Size(266, 360);
  static const EdgeInsets _plotRouteInset = EdgeInsets.symmetric(
    horizontal: 29,
    vertical: 36,
  );

  /// Picks a round scale-bar length that draws roughly 30–60 px long.
  ({double px, String label})? _scaleBar() {
    final routeBox = Size(
      _plotSize.width - _plotRouteInset.horizontal,
      _plotSize.height - _plotRouteInset.vertical,
    );
    final mpp = RouteTracePainter.metersPerPixel(
      data.gpsPoints,
      routeBox,
      padding: 4,
    );
    if (mpp == null) return null;

    final options = _miles
        ? const [
            (0.05, '0.05 MI'),
            (0.1, '0.1 MI'),
            (0.25, '¼ MI'),
            (0.5, '½ MI'),
            (1.0, '1 MI'),
            (2.0, '2 MI'),
            (5.0, '5 MI'),
            (10.0, '10 MI'),
          ].map((o) => (o.$1 * _kmPerMile * 1000, o.$2))
        : const [
            (50.0, '50 M'),
            (100.0, '100 M'),
            (200.0, '200 M'),
            (500.0, '500 M'),
            (1000.0, '1 KM'),
            (2000.0, '2 KM'),
            (5000.0, '5 KM'),
            (10000.0, '10 KM'),
          ];
    ({double px, String label})? best;
    for (final (meters, label) in options) {
      final px = meters / mpp;
      if (px > 60) break;
      best = (px: px, label: label);
    }
    if (best == null || best.px < 12) return null;
    return best;
  }

  Widget _buildBlueprintContent() {
    final mono = GoogleFonts.jetBrainsMono(
      color: Colors.white,
      shadows: _shadow,
    );
    final lbl = mono.copyWith(
      fontSize: 12,
      fontWeight: FontWeight.w700,
      height: 1.3,
    );
    const side = BorderSide(color: Colors.white, width: 2);
    Widget tick(Border border) => Container(
      width: 11,
      height: 11,
      decoration: BoxDecoration(border: border),
    );
    final scale = _scaleBar();
    final routeColor = _accentOr(Colors.white);

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox.fromSize(
          size: _plotSize,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              const Positioned.fill(
                child: CustomPaint(painter: DotGridPainter()),
              ),
              Positioned(
                top: -3.6,
                left: -3.6,
                child: tick(const Border(top: side, left: side)),
              ),
              Positioned(
                top: -3.6,
                right: -3.6,
                child: tick(const Border(top: side, right: side)),
              ),
              Positioned(
                bottom: -3.6,
                left: -3.6,
                child: tick(const Border(bottom: side, left: side)),
              ),
              Positioned(
                bottom: -3.6,
                right: -3.6,
                child: tick(const Border(bottom: side, right: side)),
              ),
              Positioned(
                top: 11,
                right: 11,
                child: Column(
                  children: [
                    const CustomPaint(
                      size: Size(10, 11),
                      painter: _NorthArrowPainter(),
                    ),
                    const SizedBox(height: 3.6),
                    Text(
                      'N',
                      style: mono.copyWith(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              if (scale != null)
                Positioned(
                  bottom: 11,
                  left: 11,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: scale.px,
                        height: 4.3,
                        decoration: const BoxDecoration(
                          border: Border(left: side, right: side, bottom: side),
                        ),
                      ),
                      const SizedBox(height: 3.6),
                      Text(
                        scale.label,
                        style: mono.copyWith(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              Positioned.fill(
                child: Padding(
                  padding: _plotRouteInset,
                  child: _route(
                    color: routeColor,
                    strokeWidth: 3,
                    startDot: true,
                  ),
                ),
              ),
              Positioned(
                top: -30,
                left: 0,
                child: Text('$_typeLabel\n$_dateLong', style: lbl),
              ),
              Positioned(
                top: -17,
                right: 0,
                child: Text('$_distance2 $_unitUpper', style: lbl),
              ),
              Positioned(
                bottom: -18,
                left: 0,
                child: Text('$_pace /$_unitUpper', style: lbl),
              ),
              Positioned(
                bottom: -18,
                right: 0,
                child: Text(_clock, style: lbl),
              ),
            ],
          ),
        ),
        const SizedBox(height: 47),
        Text(
          'ENDURA',
          style: mono.copyWith(
            fontSize: 12.2,
            fontWeight: FontWeight.w700,
            letterSpacing: 4.3,
          ),
        ),
      ],
    );
  }

  // ── Console — treadmill-style 7-segment readout ─────────────────────────

  Widget _buildConsoleContent() {
    final led = _accentOr(const Color(0xFFFFB300));
    final capStyle = GoogleFonts.shareTechMono(
      fontSize: 11.5,
      letterSpacing: 2,
      color: led,
      shadows: [
        Shadow(blurRadius: 4, color: led.withValues(alpha: 0.6)),
        const Shadow(
          offset: Offset(0, 1),
          blurRadius: 3,
          color: Colors.black54,
        ),
      ],
    );
    final d = data.date;
    String two(int n) => n.toString().padLeft(2, '0');
    final dateLed = '${two(d.day)}.${two(d.month)}.${two(d.year % 100)}';
    final dist = _distance2.length < 5 ? '0$_distance2' : _distance2;

    Widget readout(String value, double h, String cap) => Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        SevenSegmentText(value, height: h, color: led),
        const SizedBox(height: 6),
        Text(cap, style: capStyle),
      ],
    );

    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            readout(dateLed, 18, 'DATE'),
            const SizedBox(height: 18),
            readout(dist, 54, 'DIST · $_unitUpper'),
            const SizedBox(height: 18),
            Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                readout(_pace, 28, 'PACE /$_unitUpper'),
                const SizedBox(width: 25),
                readout(_clock, 28, 'TIME'),
              ],
            ),
            const SizedBox(height: 36),
            Text(
              'ENDURA',
              style: GoogleFonts.shareTechMono(
                fontSize: 13,
                letterSpacing: 5,
                color: led,
                shadows: [Shadow(blurRadius: 4, color: led)],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Postmark — passport-style ink stamp ─────────────────────────────────

  Widget _buildPostmarkContent() {
    final city = _city;
    final ring = city != null
        ? 'ENDURA · $city · $_typeLabel ·'
        : 'ENDURA · $_typeLabel · ${data.date.year} ·';
    const stampWidth = width - 56;
    return Center(
      child: CustomPaint(
        size: Size(
          stampWidth,
          stampWidth *
              PostmarkPainter.designSize.height /
              PostmarkPainter.designSize.width,
        ),
        painter: PostmarkPainter(
          ringText: ring,
          time: DateFormat('HH:mm').format(data.date),
          distance: _distance2,
          date: _dateLong,
          detail: '$_unitUpper · $_pace/$_unit',
          color: _accentOr(Colors.white),
          textStyle: GoogleFonts.oswald(),
        ),
      ),
    );
  }

  // ── Batch B helpers ─────────────────────────────────────────────────────

  /// "42:21" / "3:28:05" for any number of seconds.
  static String _clockOf(num seconds) {
    final d = seconds.round();
    final h = d ~/ 3600;
    final m = (d % 3600) ~/ 60;
    final s = (d % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
  }

  static String _mmss(num seconds) {
    final d = seconds.round();
    return '${d ~/ 60}:${(d % 60).toString().padLeft(2, '0')}';
  }

  /// [ShareRunData.splits] re-bucketed into the selected unit by
  /// interpolating the cumulative time at each km/mile boundary. A trailing
  /// remainder of at least 5% of a unit becomes a partial split.
  List<_UnitSplit> _unitSplits() {
    final unitKm = _miles ? _kmPerMile : 1.0;
    final src = data.splits;
    if (src.isEmpty) return const [];
    final cumKm = <double>[0];
    final cumSec = <double>[0];
    for (final s in src) {
      cumKm.add(cumKm.last + s.distanceKm);
      cumSec.add(cumSec.last + s.seconds);
    }
    final totalKm = cumKm.last;

    double timeAt(double km) {
      for (var i = 1; i < cumKm.length; i++) {
        if (km <= cumKm[i] + 1e-9) {
          final seg = cumKm[i] - cumKm[i - 1];
          final f = seg <= 0 ? 0.0 : (km - cumKm[i - 1]) / seg;
          return cumSec[i - 1] + f * (cumSec[i] - cumSec[i - 1]);
        }
      }
      return cumSec.last;
    }

    final out = <_UnitSplit>[];
    var u = 1;
    while (u * unitKm <= totalKm + 1e-6) {
      out.add(
        _UnitSplit(
          label: u.toString().padLeft(2, '0'),
          units: 1,
          seconds: timeAt(u * unitKm) - timeAt((u - 1) * unitKm),
        ),
      );
      u++;
    }
    final restUnits = (totalKm - (u - 1) * unitKm) / unitKm;
    if (restUnits >= 0.05) {
      out.add(
        _UnitSplit(
          label: (totalKm / unitKm).toStringAsFixed(2),
          units: restUnits,
          seconds: cumSec.last - timeAt((u - 1) * unitKm),
          partial: true,
        ),
      );
    }
    return out;
  }

  /// Dark ink on light highlighter colours, white on dark ones.
  static Color _inkOn(Color c) =>
      (0.299 * c.r + 0.587 * c.g + 0.114 * c.b) * 255 > 150
      ? const Color(0xFF141416)
      : Colors.white;

  String get _partOfDay {
    final h = data.date.hour;
    if (h < 12) return 'morning';
    if (h < 17) return 'afternoon';
    if (h < 21) return 'evening';
    return 'night';
  }

  /// "42m 21s" or "3h 28m".
  String get _durationShortWords {
    final d = data.durationSeconds;
    final h = d ~/ 3600;
    final m = (d % 3600) ~/ 60;
    return h > 0 ? '${h}h ${m}m' : '${m}m ${d % 60}s';
  }

  // ── Split Receipt — itemised paper slip ─────────────────────────────────

  Widget _buildSplitReceiptContent() {
    const ink = Color(0xFF1B1B1D);
    const paper = Color(0xFFF4F1EA); // matches ReceiptPaperPainter
    final hl = _accentOr(const Color(0xFFFFB300));
    final mono = GoogleFonts.ibmPlexMono(
      fontSize: 10.4,
      height: 1.5,
      fontWeight: FontWeight.w500,
      color: ink,
    );
    final faint = mono.copyWith(color: ink.withValues(alpha: 0.35));

    var rows = _unitSplits();
    final grouped = rows.length > 10;
    if (grouped) {
      // Long runs: blocks of five so a marathon still fits the slip.
      final blocks = <_UnitSplit>[];
      for (var i = 0; i < rows.length; i += 5) {
        final chunk = rows.sublist(i, math.min(i + 5, rows.length));
        final last = chunk.last;
        blocks.add(
          _UnitSplit(
            label: '${chunk.first.label}-${last.partial ? 'END' : last.label}',
            units: chunk.fold(0.0, (a, s) => a + s.units),
            seconds: chunk.fold(0.0, (a, s) => a + s.seconds),
            partial: chunk.length < 5,
          ),
        );
      }
      rows = blocks;
    }
    final full = rows.where((r) => !r.partial).toList();
    final fastest = full.isEmpty
        ? null
        : full.reduce((a, b) => b.pace < a.pace ? b : a);

    // Dotted leader: dots run full width behind; label and value sit on
    // paper-coloured chips over them. The label clips (never overflows) if
    // a wide font makes the row too long.
    Widget leader(String left, String right, {TextStyle? style, Widget? tag}) {
      final st = style ?? mono;
      return Stack(
        children: [
          Positioned.fill(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '.' * 80,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.clip,
                style: faint,
              ),
            ),
          ),
          Row(
            children: [
              Flexible(
                child: Container(
                  color: paper,
                  padding: const EdgeInsets.only(right: 5),
                  child: Text(
                    left,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.clip,
                    style: st,
                  ),
                ),
              ),
              const Spacer(),
              if (tag != null)
                Container(
                  color: paper,
                  padding: const EdgeInsets.only(left: 5),
                  child: tag,
                ),
              Container(
                color: paper,
                padding: const EdgeInsets.only(left: 5),
                child: Text(right, style: st),
              ),
            ],
          ),
        ],
      );
    }

    Widget rule() => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Text(
        '- ' * 60,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.clip,
        style: mono.copyWith(color: ink.withValues(alpha: 0.55), height: 1),
      ),
    );

    final city = _city;
    final bold = mono.copyWith(fontWeight: FontWeight.w700);
    final tag = Container(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      decoration: BoxDecoration(
        color: hl,
        borderRadius: BorderRadius.circular(2),
      ),
      child: Text(
        'FASTEST',
        style: mono.copyWith(
          fontSize: 8.3,
          height: 1.6,
          fontWeight: FontWeight.w700,
          color: _inkOn(hl),
        ),
      ),
    );

    return Center(
      child: Transform.rotate(
        angle: -2.2 * math.pi / 180,
        child: SizedBox(
          width: 252,
          child: CustomPaint(
            painter: const ReceiptPaperPainter(),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(19, 26, 19, 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'ENDURA',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.barlowCondensed(
                      fontSize: 16.6,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 4.3,
                      color: ink,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '${city != null ? '$_typeLabel · $city' : _typeLabel}\n'
                    '$_dateLong · ${DateFormat('HH:mm').format(data.date)}',
                    textAlign: TextAlign.center,
                    style: mono.copyWith(
                      fontSize: 9,
                      letterSpacing: 1.1,
                      color: ink.withValues(alpha: 0.75),
                    ),
                  ),
                  rule(),
                  // No recorded splits (e.g. a run under 1 km): skip the
                  // split block and go straight to the totals.
                  if (rows.isNotEmpty) ...[
                    leader(
                      'SPLIT',
                      grouped ? 'TIME' : 'PACE',
                      style: mono.copyWith(color: ink.withValues(alpha: 0.6)),
                    ),
                    for (final r in rows)
                      leader(
                        '$_unitUpper ${r.label}',
                        grouped ? _clockOf(r.seconds) : _mmss(r.pace),
                        style: identical(r, fastest) ? bold : null,
                        tag: identical(r, fastest) ? tag : null,
                      ),
                    rule(),
                  ],
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('TOTAL', style: bold.copyWith(fontSize: 13)),
                      Text(
                        '$_distance2 $_unitUpper',
                        style: bold.copyWith(fontSize: 13),
                      ),
                    ],
                  ),
                  leader('TIME', _clock),
                  leader('AVG PACE', '$_pace /$_unit'),
                  if (_elevation != null) leader('ELEV GAIN', _elevation!),
                  rule(),
                  Text(
                    'COACHED BY ENDURA · NO REFUNDS ON EFFORT',
                    textAlign: TextAlign.center,
                    style: mono.copyWith(
                      fontSize: 8.6,
                      letterSpacing: 1.4,
                      color: ink.withValues(alpha: 0.8),
                    ),
                  ),
                  const SizedBox(height: 9),
                  SizedBox(
                    height: 14,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        for (var i = 0; i < 22; i++)
                          Container(
                            width: 3.2,
                            height: 14 * (0.3 + ((i * 37) % 70) / 100),
                            margin: const EdgeInsets.symmetric(horizontal: 0.9),
                            color: ink.withValues(alpha: 0.85),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── Highlighter Sentence — the run as one marked-up sentence ────────────

  Widget _buildHighlighterContent() {
    final hl = _accentOr(const Color(0xFFFFB300));
    final base = GoogleFonts.instrumentSerif(
      fontSize: 33.8,
      height: 1.32,
      letterSpacing: -0.36,
      color: Colors.white,
      shadows: _shadow,
    );
    final markStyle = base.copyWith(
      color: _inkOn(hl),
      shadows: const [],
      background: Paint()..color = hl,
    );
    TextSpan mark(String t) => TextSpan(text: ' $t ', style: markStyle);
    final place = (city ?? data.city)?.trim();
    final day = DateFormat('EEEE').format(data.date);

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            children: [
              const TextSpan(text: 'Ran '),
              mark('$_distance2 $_unit'),
              if (place != null && place.isNotEmpty) ...[
                const TextSpan(text: ' through '),
                mark(place),
              ],
              const TextSpan(text: ' in '),
              mark(_durationShortWords),
              const TextSpan(text: ', at '),
              mark('$_pace/$_unit'),
              TextSpan(text: ' on a $day $_partOfDay.'),
            ],
          ),
          style: base,
        ),
        const SizedBox(height: 32),
        Text('ENDURA', style: _brandMarkStyle),
      ],
    );
  }

  // ── Max Says — coach line about this run ────────────────────────────────

  String get _maxLine {
    final plan = runContext.plan;
    return pickMaxShareLine(
      MaxShareInputs(
        runNumber: runContext.runNumber,
        workoutType: data.workoutType,
        distanceText: '$_distance2 $_unit',
        rpe: data.rpe,
        isPersonalBest: data.isPersonalBest,
        isLongestRun: runContext.isLongestRun,
        isRaceDay: plan?.isRaceDay ?? false,
        daysToRace: plan?.daysToRace,
        planWeeks: plan?.totalWeeks,
        isTaper: plan?.phase == TrainingPhase.taper,
        isCutback: plan?.isCutbackWeek ?? false,
      ),
    );
  }

  Widget _buildMaxSaysContent() {
    final acc = _accentOr(const Color(0xFF00E5CC));
    final serif = GoogleFonts.instrumentSerif(
      color: Colors.white,
      shadows: _shadow,
    );
    final label = GoogleFonts.inter(
      fontSize: 12,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.3,
      color: Colors.white,
      shadows: _shadow,
    );
    final value = GoogleFonts.archivo(
      fontSize: 16,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.8,
      color: Colors.white,
      shadows: _shadow,
    );
    Widget stat(String l, String v) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(l, style: label),
        const SizedBox(height: 5),
        Text(v, style: value),
      ],
    );

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 56,
          child: OverflowBox(
            alignment: Alignment.topLeft,
            maxHeight: 160,
            child: Transform.translate(
              offset: const Offset(-4, -22),
              child: Text(
                '“',
                style: serif.copyWith(fontSize: 122, height: 1, color: acc),
              ),
            ),
          ),
        ),
        Text(
          _maxLine,
          style: serif.copyWith(
            fontSize: 31,
            height: 1.2,
            fontStyle: FontStyle.italic,
            letterSpacing: -0.36,
          ),
        ),
        const SizedBox(height: 32),
        Container(
          padding: const EdgeInsets.only(top: 14),
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: Colors.white.withValues(alpha: 0.5),
                width: 1.5,
              ),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _fit(stat('DIST', '$_distance2 $_unitUpper')),
              const SizedBox(width: 8),
              _fit(stat('PACE', '$_pace /$_unitUpper')),
              const SizedBox(width: 8),
              _fit(stat('TIME', _clock)),
            ],
          ),
        ),
        const SizedBox(height: 25),
        Align(child: Text('ENDURA', style: _brandMarkStyle)),
      ],
    );
  }

  // ── Plan Progress — week X of Y, days to race ───────────────────────────

  Widget _buildPlanProgressContent() {
    final acc = _accentOr(const Color(0xFF00E5CC));
    final plan = runContext.plan;
    final heavy = GoogleFonts.archivo(color: Colors.white, shadows: _shadow);
    final small = GoogleFonts.inter(
      fontWeight: FontWeight.w600,
      color: Colors.white,
      shadows: _shadow,
    );
    final bigStyle = heavy.copyWith(
      fontSize: 108,
      fontWeight: FontWeight.w900,
      height: 0.95,
      letterSpacing: -5,
    );
    Widget bigCount(int n, String unit) => Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '$n'),
          TextSpan(
            text: ' $unit',
            style: const TextStyle(fontSize: 25, letterSpacing: 0),
          ),
        ],
      ),
      maxLines: 1,
      style: bigStyle,
    );

    final String top;
    final Widget big;
    final String to;
    final int segCount;
    final int current; // 1-based; segments before it are done
    final bool allDone;
    final (String, String) scale;
    if (plan != null) {
      top =
          'WEEK ${plan.week} OF ${plan.totalWeeks} · '
          '${plan.phase.name.toUpperCase()} PHASE';
      segCount = plan.totalWeeks;
      current = plan.week;
      allDone = plan.isRaceDay;
      scale = ('WK 1', 'WK ${plan.totalWeeks}');
      if (plan.isRaceDay) {
        big = Text(
          'RACE\nDAY',
          style: bigStyle.copyWith(
            fontSize: 79,
            height: 0.9,
            letterSpacing: -3,
          ),
        );
        to = '${plan.raceLabel} · DONE';
      } else {
        big = bigCount(plan.daysToRace, plan.daysToRace == 1 ? 'DAY' : 'DAYS');
        to = 'TO ${plan.raceLabel} DAY';
      }
    } else {
      // No plan covered this run: a running-log view of the year.
      final year = data.date.year;
      final n = math.max(runContext.runNumberThisYear, 1);
      top = '$year · RUNNING LOG';
      segCount = 12;
      current = data.date.month;
      allDone = false;
      scale = ('JAN', 'DEC');
      big = bigCount(n, n == 1 ? 'RUN' : 'RUNS');
      to = 'IN $year SO FAR';
    }

    Widget segment(int i) {
      final n = i + 1;
      final done = allDone || n < current;
      final now = !allDone && n == current;
      return Expanded(
        child: Container(
          height: now ? 19.4 : 11.5,
          margin: EdgeInsets.only(right: i == segCount - 1 ? 0 : 3.6),
          decoration: BoxDecoration(
            color: done || now ? acc : Colors.transparent,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(
              color: now
                  ? Colors.white
                  : done
                  ? acc
                  : Colors.white.withValues(alpha: 0.55),
              width: 1.5,
            ),
            boxShadow: [
              if (now) BoxShadow(color: acc, blurRadius: 9),
              const BoxShadow(
                color: Colors.black26,
                blurRadius: 3,
                offset: Offset(0, 1),
              ),
            ],
          ),
        ),
      );
    }

    final scaleStyle = small.copyWith(
      fontSize: 11,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.2,
    );
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(top, style: small.copyWith(fontSize: 11.9, letterSpacing: 2.9)),
        const SizedBox(height: 11),
        FittedBox(fit: BoxFit.scaleDown, child: big),
        const SizedBox(height: 9),
        Text(
          to,
          style: heavy.copyWith(
            fontSize: 16.6,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 29),
        SizedBox(
          height: 20,
          child: Row(children: [for (var i = 0; i < segCount; i++) segment(i)]),
        ),
        const SizedBox(height: 7),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(scale.$1, style: scaleStyle),
            Text(scale.$2, style: scaleStyle),
          ],
        ),
        const SizedBox(height: 32),
        Text(
          '$_dateShort · $_typeLabel',
          style: small.copyWith(fontSize: 11.5, letterSpacing: 1.1),
        ),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            '$_distance2 $_unitUpper · $_pace /$_unit · $_clock',
            style: heavy.copyWith(
              fontSize: 16.6,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.7,
            ),
          ),
        ),
        const SizedBox(height: 29),
        Text('ENDURA', style: _brandMarkStyle),
      ],
    );
  }

  // ── Elevation Strip — distance over the altitude profile ────────────────

  /// Averages [raw] down to at most [maxPoints] so the ridge line is smooth
  /// and GPS altitude jitter doesn't inflate the climb.
  static List<double> _downsample(List<double> raw, int maxPoints) {
    if (raw.length <= maxPoints) return raw;
    final out = <double>[];
    final step = raw.length / maxPoints;
    for (var i = 0; i < maxPoints; i++) {
      final a = (i * step).floor();
      final b = math.max(a + 1, ((i + 1) * step).floor());
      final chunk = raw.sublist(a, math.min(b, raw.length));
      out.add(chunk.reduce((x, y) => x + y) / chunk.length);
    }
    return out;
  }

  Widget _buildElevationStripContent() {
    final samples = _downsample(data.elevationProfileM, 120);
    if (samples.length < 2) return const SizedBox.shrink();

    final color = _accentOr(Colors.white);
    final heavy = GoogleFonts.archivo(color: Colors.white, shadows: _shadow);
    final small = GoogleFonts.inter(
      fontWeight: FontWeight.w700,
      color: Colors.white,
      shadows: _shadow,
    );
    final lo = samples.reduce(math.min);
    final hi = samples.reduce(math.max);
    final span = math.max(hi - lo, ElevationProfilePainter.minSpan);
    var climb = data.elevationGainM;
    if (climb == null) {
      var sum = 0.0;
      for (var i = 1; i < samples.length; i++) {
        final d = samples[i] - samples[i - 1];
        if (d > 0) sum += d;
      }
      climb = sum;
    }
    String alt(double m) =>
        _miles ? '${(m * 3.28084).round()} FT' : '${m.round()} M';

    const chartW = width - 56;
    const chartH = 122.0;
    final peakX = samples.indexOf(hi) / (samples.length - 1) * chartW;
    final peakY = ElevationProfilePainter.yFor(hi, lo, span, chartH);
    final axis = small.copyWith(fontSize: 11, letterSpacing: 1.2);
    final label = GoogleFonts.inter(
      fontSize: 12,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.3,
      color: Colors.white,
      shadows: _shadow,
    );
    Widget stat(String l, String v) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(l, style: label),
        const SizedBox(height: 6),
        Text(
          v,
          style: heavy.copyWith(fontSize: 19.4, fontWeight: FontWeight.w800),
        ),
      ],
    );

    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: _distance2),
                TextSpan(
                  text: ' $_unitUpper',
                  style: const TextStyle(fontSize: 25, letterSpacing: 0),
                ),
              ],
            ),
            maxLines: 1,
            style: heavy.copyWith(
              fontSize: 79,
              fontWeight: FontWeight.w900,
              height: 0.95,
              letterSpacing: -3.6,
            ),
          ),
        ),
        const SizedBox(height: 11),
        Text(
          '$_typeLabel · $_pace /$_unit · $_clock',
          style: small.copyWith(
            fontSize: 11.9,
            fontWeight: FontWeight.w600,
            letterSpacing: 2.2,
          ),
        ),
        const SizedBox(height: 40),
        SizedBox(
          width: chartW,
          height: chartH,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: CustomPaint(
                  painter: ElevationProfilePainter(
                    samples: samples,
                    color: color,
                  ),
                ),
              ),
              Positioned(
                left: (peakX - 18).clamp(0.0, chartW - 72),
                top: peakY - 22,
                child: Text('▲ ${alt(hi)}', style: axis),
              ),
              Positioned(left: 0, bottom: -18, child: Text('0', style: axis)),
              Positioned(
                right: 0,
                bottom: -18,
                child: Text('$_distance2 $_unitUpper', style: axis),
              ),
            ],
          ),
        ),
        const SizedBox(height: 40),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            children: [
              stat('CLIMB', alt(climb)),
              const SizedBox(width: 22),
              stat('HIGH POINT', alt(hi)),
              const SizedBox(width: 22),
              stat('LOW POINT', alt(lo)),
            ],
          ),
        ),
        const SizedBox(height: 29),
        Text('ENDURA', style: _brandMarkStyle),
      ],
    );
  }

  // ── Full Map Route — watermark, route, telemetry bar ────────────────────

  Widget _buildFullContent() {
    final hasRoute = data.gpsPoints.length > 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text('ENDURA', style: _brandMarkStyle),
        Expanded(
          child: Center(
            child: SizedBox(
              width: 240,
              height: 240,
              child: hasRoute
                  ? CustomPaint(
                      size: Size.infinite,
                      painter: RouteTracePainter(
                        points: data.gpsPoints,
                        color: _accentOr(Colors.white),
                        strokeWidth: 4,
                        dropShadow: true,
                      ),
                    )
                  : null,
            ),
          ),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildMapMetric('DISTANCE', _distanceText),
            _buildMapMetric('PACE', _paceText),
            _buildMapMetric('TIME', _formatDurationWords(data.durationSeconds)),
          ],
        ),
      ],
    );
  }

  /// One of three equal-width telemetry columns; scales down instead of
  /// overflowing on long values (e.g. "3h 42m 10s").
  Widget _buildMapMetric(String label, String value) {
    return Expanded(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: _mapMetricLabelStyle),
            const SizedBox(height: 4),
            Text(value, style: _mapMetricValueStyle.copyWith(fontSize: 20)),
          ],
        ),
      ),
    );
  }

  // ── Overlay Duo — Distance + Pace ───────────────────────────────────────

  Widget _buildOverlayDuoContent() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildOverlayStat('Distance', _distanceTextShort),
                const SizedBox(width: 48),
                _buildOverlayStat('Pace', _paceText),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text('ENDURA', style: _brandMarkStyle),
        ],
      ),
    );
  }

  // ── Overlay Trio — Distance + Pace + Time ───────────────────────────────

  Widget _buildOverlayTrioContent() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildOverlayStat('Distance', _distanceTextShort),
                const SizedBox(width: 32),
                _buildOverlayStat('Pace', _paceText),
                const SizedBox(width: 32),
                _buildOverlayStat(
                  'Time',
                  _formatDurationWords(data.durationSeconds),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text('ENDURA', style: _brandMarkStyle),
        ],
      ),
    );
  }

  /// Label in a clean medium-weight sans-serif, value in an italic serif
  /// display cut.
  Widget _buildOverlayStat(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: Colors.white,
            letterSpacing: 0.8,
            shadows: _shadow,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: TextStyle(
            fontFamily: 'serif',
            fontStyle: FontStyle.italic,
            fontSize: 26,
            fontWeight: FontWeight.w600,
            color: _accentOr(Colors.white),
            shadows: _shadow,
          ),
        ),
      ],
    );
  }

  // ── Vertical Stack — Distance / Time / Pace, ENDURA below ───────────────

  Widget _buildVerticalMetricsContent() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildVerticalMetric('DISTANCE', _distanceText),
          const SizedBox(height: 28),
          _buildVerticalMetric(
            'TIME',
            _formatDurationWords(data.durationSeconds),
          ),
          const SizedBox(height: 28),
          _buildVerticalMetric('PACE', _paceText),
          const SizedBox(height: 36),
          Text('ENDURA', style: _brandMarkStyle),
        ],
      ),
    );
  }

  // ── Vertical Route — Strava-style sticker: stats, route, ENDURA ─────────

  /// Distance / Pace / Time centred with title-case labels, the route trace
  /// under them and a large wordmark, in the shape of Strava's stats sticker.
  /// Transparent like every overlay, so the route sits on the user's photo.
  Widget _buildVerticalRouteContent() {
    Widget metric(String label, String value) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: Colors.white,
            shadows: _shadow,
          ),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            maxLines: 1,
            style: _mapMetricValueStyle.copyWith(fontSize: 48, height: 1.1),
          ),
        ),
      ],
    );

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          metric('Distance', _distanceText),
          const SizedBox(height: 18),
          metric('Pace', _paceText),
          const SizedBox(height: 18),
          metric('Time', _formatDurationShort(data.durationSeconds)),
          const SizedBox(height: 40),
          SizedBox(
            width: 220,
            height: 150,
            child: _route(
              color: _accentOr(Colors.white),
              strokeWidth: 5,
              padding: 6,
            ),
          ),
          const SizedBox(height: 40),
          Text('ENDURA', style: _brandMarkStyle.copyWith(fontSize: 30)),
        ],
      ),
    );
  }

  /// "1h 52m" or "42m 18s" — Strava's sticker drops seconds past an hour.
  String _formatDurationShort(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    if (h > 0) return '${h}h ${m}m';
    return '${m}m ${s}s';
  }

  // ── Vertical Stats — Vertical Stack plus elevation, calories, avg HR ────

  /// Distance / Time / Pace, then Elev Gain, Calories and Avg HR — each extra
  /// only when the run has it (never "0 bpm"). Type and gaps shrink as rows
  /// are added so six metrics still fit the story frame.
  Widget _buildVerticalStatsContent() {
    final elev = data.elevationGainM;
    final cal = data.calories;
    final hr = data.avgHeartRate;
    final metrics = <(String, String)>[
      ('DISTANCE', _distanceText),
      ('TIME', _formatDurationWords(data.durationSeconds)),
      ('PACE', _paceText),
      if (elev != null)
        (
          'ELEV GAIN',
          _miles ? '${(elev * 3.28084).round()} ft' : '${elev.round()} m',
        ),
      if (cal != null && cal > 0) ('CALORIES', '$cal kcal'),
      if (hr != null && hr > 0) ('AVG HR', '$hr bpm'),
    ];
    final (valueSize, gap) = switch (metrics.length) {
      <= 3 => (44.0, 28.0),
      4 => (40.0, 22.0),
      5 => (36.0, 18.0),
      _ => (32.0, 14.0),
    };

    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < metrics.length; i++) ...[
              if (i > 0) SizedBox(height: gap),
              _buildVerticalMetric(
                metrics[i].$1,
                metrics[i].$2,
                valueSize: valueSize,
              ),
            ],
            SizedBox(height: gap + 8),
            Text('ENDURA', style: _brandMarkStyle),
          ],
        ),
      ),
    );
  }

  Widget _buildVerticalMetric(
    String label,
    String value, {
    double valueSize = 44,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: _mapMetricLabelStyle),
        const SizedBox(height: 6),
        Text(
          value,
          style: _mapMetricValueStyle.copyWith(
            fontSize: valueSize,
            color: _accentOr(Colors.white),
          ),
        ),
      ],
    );
  }

  // ── Split Strips / Split Columns — per-km (or mile) pace overlays ───────

  /// Splits as display rows: whole units labelled "1", "2", …, a trailing
  /// partial labelled with its own distance ("0.2"). When there are more
  /// than [maxRows], consecutive splits merge into blocks of the first size
  /// in [blockSizes] that fits ("1–5", "6–10", …) so text never has to
  /// shrink below its floor.
  List<_UnitSplit> _splitRows({
    required int maxRows,
    required List<int> blockSizes,
  }) {
    final raw = _unitSplits();
    final rows = <_UnitSplit>[
      for (var i = 0; i < raw.length; i++)
        _UnitSplit(
          label: raw[i].partial
              ? raw[i].units.toStringAsFixed(raw[i].units < 0.095 ? 2 : 1)
              : '${i + 1}',
          units: raw[i].units,
          seconds: raw[i].seconds,
          partial: raw[i].partial,
        ),
    ];
    if (rows.length <= maxRows) return rows;

    final size = blockSizes.firstWhere(
      (b) => (rows.length / b).ceil() <= maxRows,
      orElse: () => blockSizes.last,
    );
    final out = <_UnitSplit>[];
    for (var i = 0; i < rows.length; i += size) {
      final chunk = rows.sublist(i, math.min(i + size, rows.length));
      final first = i + 1;
      final last = i + chunk.length;
      final endsPartial = chunk.last.partial;
      out.add(
        _UnitSplit(
          label: chunk.length == 1
              ? chunk.first.label
              : '$first–${endsPartial ? 'END' : last}',
          units: chunk.fold(0.0, (a, s) => a + s.units),
          seconds: chunk.fold(0.0, (a, s) => a + s.seconds),
          // A merged block counts as whole unless it is only the partial.
          partial: chunk.length == 1 && chunk.first.partial,
        ),
      );
    }
    return out;
  }

  /// Index of the fastest whole split (first one on a tie), or -1.
  static int _fastestIndex(List<_UnitSplit> rows) {
    var best = -1;
    for (var i = 0; i < rows.length; i++) {
      if (rows[i].partial) continue;
      if (best < 0 || rows[i].pace < rows[best].pace) best = i;
    }
    return best;
  }

  /// Index of the slowest whole split (first one on a tie), or -1.
  static int _slowestIndex(List<_UnitSplit> rows) {
    var worst = -1;
    for (var i = 0; i < rows.length; i++) {
      if (rows[i].partial) continue;
      if (worst < 0 || rows[i].pace > rows[worst].pace) worst = i;
    }
    return worst;
  }

  /// 0 (slowest) → 1 (fastest) across the whole splits; partials clamp in.
  static double Function(double pace) _speedScale(List<_UnitSplit> rows) {
    final whole = [
      for (final r in rows)
        if (!r.partial) r.pace,
    ];
    if (whole.isEmpty) return (_) => 1;
    final slow = whole.reduce(math.max);
    final fast = whole.reduce(math.min);
    final span = slow - fast;
    return (p) => span <= 0 ? 1 : ((slow - p) / span).clamp(0.0, 1.0);
  }

  static const _splitAccent = Color(0xFFFFB300);

  /// Strava-style sticker: "KM Splits", one thin pill per km (longer =
  /// faster) with its pace, the fastest in the accent. Always one column:
  /// rows shrink to fit (a marathon still fits), and past 50 splits they
  /// merge into 5-unit blocks.
  Widget _buildSplitStripsContent() {
    final rows = _splitRows(maxRows: 50, blockSizes: const [5, 10]);
    if (rows.isEmpty) return const SizedBox.shrink();
    final acc = _accentOr(_splitAccent);
    final fastest = _fastestIndex(rows);
    final speed = _speedScale(rows);
    final grouped = rows.any((r) => r.label.contains('–'));

    final rowH = (460 / rows.length).clamp(10.5, 24.0);
    final fs = rowH >= 20
        ? 13.0
        : rowH >= 14
        ? 11.0
        : 10.0;
    final barH = math.max(5.0, (rowH * 0.42).roundToDouble());
    TextStyle text(bool hot) => GoogleFonts.inter(
      fontSize: fs,
      height: 1,
      fontWeight: FontWeight.w700,
      color: hot ? acc : Colors.white,
      fontFeatures: const [FontFeature.tabularFigures()],
      shadows: _shadow,
    );

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _miles ? 'Mile Splits' : 'KM Splits',
            style: GoogleFonts.inter(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              shadows: _shadow,
            ),
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < rows.length; i++)
            SizedBox(
              height: rowH,
              child: Row(
                children: [
                  SizedBox(
                    width: grouped ? 46 : 30,
                    child: Text(
                      rows[i].label,
                      maxLines: 1,
                      style: text(i == fastest),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: 0.35 + 0.65 * speed(rows[i].pace),
                        child: Container(
                          key: i == fastest
                              ? const Key('split-strips-fastest')
                              : null,
                          height: barH,
                          decoration: BoxDecoration(
                            color: i == fastest ? acc : Colors.white,
                            borderRadius: BorderRadius.circular(barH),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x73000000),
                                blurRadius: 2,
                                offset: Offset(0, 1),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 44,
                    child: Text(
                      _mmss(rows[i].pace),
                      maxLines: 1,
                      textAlign: TextAlign.right,
                      style: text(i == fastest),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          Center(child: Text('ENDURA', style: _brandMarkStyle)),
        ],
      ),
    );
  }

  /// Average pace large, then one column per km (taller = faster) with a
  /// dashed line at the run's real average. The AVG label sits in a gutter
  /// right of the chart so it never covers a column. Up to 8 columns each
  /// carry their pace; beyond that a FASTEST / SLOWEST legend replaces them.
  /// Past 50 splits columns merge into 2-unit (then 5-unit) blocks.
  Widget _buildSplitColumnsContent() {
    final rows = _splitRows(maxRows: 50, blockSizes: const [2, 5, 10]);
    if (rows.isEmpty) return const SizedBox.shrink();
    final acc = _accentOr(_splitAccent);
    final fastest = _fastestIndex(rows);
    final slowest = _slowestIndex(rows);
    final speed = _speedScale(rows);
    final n = rows.length;
    final legend = n > 8;
    final unitWord = _miles ? 'MI' : 'KM';

    // The run's real average per display unit — matches the headline.
    final avgPace = _distance > 0 ? data.durationSeconds / _distance : 0.0;

    final small = GoogleFonts.inter(
      fontSize: 11,
      fontWeight: FontWeight.w700,
      color: Colors.white,
      shadows: _shadow,
    );
    final cond = _mapMetricValueStyle;

    Widget meta(String label, String value) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: _mapMetricLabelStyle.copyWith(fontSize: 12)),
        const SizedBox(height: 2),
        Text(value, style: cond.copyWith(fontSize: 22)),
      ],
    );

    Widget legendItem(String label, int i, {required bool right}) => Column(
      crossAxisAlignment: right
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$label · $unitWord ${rows[i].label}',
          style: small.copyWith(letterSpacing: 1),
        ),
        const SizedBox(height: 2),
        Text(
          '${_mmss(rows[i].pace)} /$_unit',
          style: cond.copyWith(
            fontSize: 20,
            color: i == fastest ? acc : Colors.white,
          ),
        ),
      ],
    );

    return Column(
      children: [
        Text('AVG PACE', style: _mapMetricLabelStyle.copyWith(fontSize: 12)),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: _pace),
                TextSpan(text: ' /$_unit', style: cond.copyWith(fontSize: 26)),
              ],
            ),
            maxLines: 1,
            style: cond.copyWith(fontSize: 64, height: 1),
          ),
        ),
        const SizedBox(height: 10),
        // Scales down rather than overflowing with long values / wide fonts.
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              meta('DISTANCE', _distanceText),
              const SizedBox(width: 24),
              meta('TIME', _clock),
            ],
          ),
        ),
        const SizedBox(height: 30),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => _splitChart(
              rows: rows,
              size: box.biggest,
              fastest: fastest,
              speed: speed,
              avgPace: avgPace,
              accent: acc,
              labelEach: !legend,
              small: small,
              cond: cond,
            ),
          ),
        ),
        if (legend && fastest >= 0 && slowest >= 0) ...[
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(child: legendItem('FASTEST', fastest, right: false)),
              const SizedBox(width: 12),
              Flexible(child: legendItem('SLOWEST', slowest, right: true)),
            ],
          ),
        ],
        const SizedBox(height: 14),
        Text('ENDURA', style: _brandMarkStyle),
      ],
    );
  }

  /// The Split Columns chart: bars + dashed average painted, text placed on
  /// top at computed positions (labels may be wider than a 4px column, so
  /// they can't live inside the columns).
  Widget _splitChart({
    required List<_UnitSplit> rows,
    required Size size,
    required int fastest,
    required double Function(double) speed,
    required double avgPace,
    required Color accent,
    required bool labelEach,
    required TextStyle small,
    required TextStyle cond,
  }) {
    const gutter = 46.0; // AVG label lives here, never over a column.
    const tickH = 20.0;
    const topRoom = 20.0; // per-column pace labels above the tallest bar
    final n = rows.length;
    final chartW = math.max(0.0, size.width - gutter);
    final gap = n > 30
        ? 2.0
        : n > 12
        ? 3.0
        : 6.0;
    final colW = math.max(1.5, (chartW - gap * (n - 1)) / n);
    final plotH = math.max(20.0, size.height - tickH - topRoom);
    final minH = plotH * 0.12;
    double barH(double pace) => minH + (plotH - minH) * speed(pace);
    double colX(int i) => i * (colW + gap);

    final tickEvery = n > 30
        ? 10
        : n > 12
        ? 5
        : 1;
    bool showTick(int i) =>
        rows[i].partial ? labelEach : (i == 0 || (i + 1) % tickEvery == 0);

    final avgH = barH(avgPace).clamp(0.0, plotH);

    return SizedBox(
      width: size.width,
      height: size.height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            bottom: tickH,
            width: chartW,
            height: plotH,
            child: CustomPaint(
              painter: _SplitColumnsPainter(
                heights: [for (final r in rows) barH(r.pace)],
                colors: [
                  for (var i = 0; i < n; i++)
                    i == fastest ? accent : Colors.white,
                ],
                colW: colW,
                gap: gap,
                avgHeight: avgH,
                avgOverhang: 6,
              ),
            ),
          ),
          for (var i = 0; i < n; i++)
            if (showTick(i))
              Positioned(
                left: colX(i) + colW / 2 - 22,
                width: 44,
                bottom: 0,
                child: Text(
                  rows[i].label,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  style: small,
                ),
              ),
          if (labelEach)
            for (var i = 0; i < n; i++)
              if (!rows[i].partial)
                Positioned(
                  left: colX(i) + colW / 2 - 24,
                  width: 48,
                  bottom: tickH + barH(rows[i].pace) + 4,
                  child: Text(
                    _mmss(rows[i].pace),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    style: cond.copyWith(
                      fontSize: 14,
                      color: i == fastest ? accent : Colors.white,
                    ),
                  ),
                ),
          if (avgPace > 0)
            Positioned(
              left: chartW + 6,
              width: gutter - 6,
              bottom: tickH + avgH - 30,
              child: Column(
                key: const Key('split-columns-avg'),
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('AVG', style: small.copyWith(letterSpacing: 0.5)),
                  Text(_mmss(avgPace), style: cond.copyWith(fontSize: 15)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // ── Telemetry HUD — monospaced flight-recorder readout ──────────────────
  // Space Mono / Libre Barcode are scoped to these two templates only.

  static const List<String> _months = [
    'JAN',
    'FEB',
    'MAR',
    'APR',
    'MAY',
    'JUN',
    'JUL',
    'AUG',
    'SEP',
    'OCT',
    'NOV',
    'DEC',
  ];

  String get _hudDate =>
      '${data.date.day.toString().padLeft(2, '0')} '
      '${_months[data.date.month - 1]} ${data.date.year}';

  /// Code 39 payload: `*DDMMYYYY*` (asterisks are the start/stop characters).
  String get _barcodeDate =>
      '*${data.date.day.toString().padLeft(2, '0')}'
      '${data.date.month.toString().padLeft(2, '0')}'
      '${data.date.year}*';

  Widget _buildTelemetryHudContent() {
    final ink = _accentOr(Colors.white);
    final style = GoogleFonts.spaceMono(
      fontSize: 15,
      fontWeight: FontWeight.w700,
      color: ink,
      shadows: _shadow,
    );
    Widget row(String key, String value) => Row(
      children: [
        SizedBox(width: 78, child: Text('$key:', style: style)),
        Expanded(child: Text(value.toUpperCase(), style: style)),
      ],
    );

    return Align(
      alignment: Alignment.centerLeft,
      child: SizedBox(
        width: 260,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            row('DATE', _hudDate),
            Divider(
              color: ink.withValues(alpha: 0.54),
              thickness: 1,
              height: 22,
            ),
            row('DIST', _distanceTextShort),
            const SizedBox(height: 8),
            row('PACE', _paceText),
            const SizedBox(height: 8),
            row('TIME', _formatDurationWords(data.durationSeconds)),
            const SizedBox(height: 16),
            Text(
              'ENDURA',
              style: GoogleFonts.spaceMono(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                letterSpacing: 2.5,
                color: ink,
                shadows: _shadow,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Race Ticket — barcode, compact metrics row, footer ──────────────────

  Widget _buildRaceTicketContent() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: double.infinity,
            child: FittedBox(
              fit: BoxFit.fitWidth,
              child: Text(
                _barcodeDate,
                style: GoogleFonts.libreBarcode39(
                  fontSize: 54,
                  color: _accentOr(Colors.white),
                  shadows: _shadow,
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildMapMetric('DISTANCE', _distanceText),
              _buildMapMetric('PACE', _paceText),
              _buildMapMetric(
                'TIME',
                _formatDurationWords(data.durationSeconds),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                'SHARED BY',
                style: _mapMetricLabelStyle.copyWith(
                  fontSize: 11,
                  letterSpacing: 1.8,
                ),
              ),
              const SizedBox(width: 8),
              Text('ENDURA', style: _brandMarkStyle),
            ],
          ),
        ],
      ),
    );
  }
}

/// One split in the card's display unit (km or mile).
class _UnitSplit {
  final String label;
  final double units;
  final double seconds;
  final bool partial;

  const _UnitSplit({
    required this.label,
    required this.units,
    required this.seconds,
    this.partial = false,
  });

  /// Seconds per display unit.
  double get pace => seconds / units;
}

/// Split Columns' bars (bottom-aligned, soft shadow) and the dashed average
/// line, which runs a few px past the last column into the AVG gutter.
class _SplitColumnsPainter extends CustomPainter {
  final List<double> heights;
  final List<Color> colors;
  final double colW;
  final double gap;
  final double avgHeight;
  final double avgOverhang;

  const _SplitColumnsPainter({
    required this.heights,
    required this.colors,
    required this.colW,
    required this.gap,
    required this.avgHeight,
    required this.avgOverhang,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final shadow = Paint()
      ..color = const Color(0x66000000)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2);
    final radius = Radius.circular(math.min(2.0, colW / 2));
    for (var i = 0; i < heights.length; i++) {
      final x = i * (colW + gap);
      final rect = RRect.fromRectAndCorners(
        Rect.fromLTWH(x, size.height - heights[i], colW, heights[i]),
        topLeft: radius,
        topRight: radius,
      );
      canvas.drawRRect(rect.shift(const Offset(0, 1)), shadow);
      canvas.drawRRect(rect, Paint()..color = colors[i]);
    }

    if (avgHeight > 0) {
      final y = size.height - avgHeight;
      final line = Paint()
        ..color = Colors.white
        ..strokeWidth = 1.5;
      final lineShadow = Paint()
        ..color = const Color(0x59000000)
        ..strokeWidth = 2.5
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5);
      final end = size.width + avgOverhang;
      for (var x = 0.0; x < end; x += 7) {
        final x2 = math.min(x + 4, end);
        canvas.drawLine(Offset(x, y + 1), Offset(x2, y + 1), lineShadow);
        canvas.drawLine(Offset(x, y), Offset(x2, y), line);
      }
    }
  }

  @override
  bool shouldRepaint(_SplitColumnsPainter old) =>
      old.heights != heights ||
      old.colors != colors ||
      old.colW != colW ||
      old.gap != gap ||
      old.avgHeight != avgHeight;
}

/// Small solid triangle pointing up — Blueprint's north arrow.
class _NorthArrowPainter extends CustomPainter {
  const _NorthArrowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(size.width / 2, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawShadow(path, Colors.black, 2, false);
    canvas.drawPath(path, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_NorthArrowPainter oldDelegate) => false;
}

/// Grey checkerboard shown behind transparent previews so the user can see
/// which parts of the export have no background.
class _CheckerboardPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    const cell = 16.0;
    final light = Paint()..color = const Color(0xFF3A3A3C);
    final dark = Paint()..color = const Color(0xFF2C2C2E);
    for (double y = 0; y < size.height; y += cell) {
      for (double x = 0; x < size.width; x += cell) {
        final isLight = ((x / cell).floor() + (y / cell).floor()) % 2 == 0;
        canvas.drawRect(
          Rect.fromLTWH(x, y, cell, cell),
          isLight ? light : dark,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_CheckerboardPainter oldDelegate) => false;
}

/// "Your photo" chooser when the run has photos: pick one of them, or fall
/// back to the gallery. Pops a [RunPhotoImage], `'gallery'`, or null.
class _RunPhotoChooserSheet extends StatelessWidget {
  final List<RunPhotoImage> images;
  const _RunPhotoChooserSheet({required this.images});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: c.divider,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Choose a background',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: c.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Photos from this run',
              style: TextStyle(fontSize: 12, color: c.textSecondary),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final image in images)
                  RunPhotoTile(
                    key: ValueKey('share-run-photo-${image.photo.id}'),
                    image: image,
                    size: 92,
                    onTap: () => Navigator.pop(context, image),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            ListTile(
              key: const Key('share-photo-from-gallery'),
              contentPadding: EdgeInsets.zero,
              leading: Icon(PhosphorIconsRegular.images, color: c.chartAccent),
              title: Text(
                'Choose from gallery',
                style: TextStyle(color: c.textPrimary, fontSize: 14),
              ),
              onTap: () => Navigator.pop(context, 'gallery'),
            ),
          ],
        ),
      ),
    );
  }
}
