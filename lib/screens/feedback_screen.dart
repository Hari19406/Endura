import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_scaffold.dart';

const _bugReportUrl = 'https://form.typeform.com/to/E0c0vC59';
const _featureRequestUrl = 'https://form.typeform.com/to/a2Icpu0I';
const _supportEmail = 'support.endura@gmail.com';

/// The support email we open: subject plus the app and phone versions, which
/// is what support asks for first. The person can edit it before sending.
Uri supportEmailUri(String info) {
  String enc(String s) => Uri.encodeComponent(s);
  return Uri.parse(
    'mailto:$_supportEmail?subject=${enc('Support Request')}'
    '&body=${enc('\n\n---\n$info')}',
  );
}

Future<String> _defaultSupportInfo() async {
  try {
    final p = await PackageInfo.fromPlatform();
    return 'Endura ${p.version} (${p.buildNumber})\n'
        '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
  } catch (_) {
    return Platform.operatingSystem;
  }
}

class FeedbackScreen extends StatelessWidget {
  /// Test seams: how links open, and the app / phone line added to emails.
  @visibleForTesting
  final Future<bool> Function(Uri uri)? launch;
  @visibleForTesting
  final Future<String> Function()? supportInfo;

  const FeedbackScreen({super.key, this.launch, this.supportInfo});

  Future<bool> _open(Uri uri) async {
    try {
      return await (launch ?? _launchExternal)(uri);
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _launchExternal(Uri uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);

  Future<void> _openUrl(BuildContext context, String url) async {
    if (await _open(Uri.parse(url))) return;
    if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text("Couldn't open the link. Try again in a moment."),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  Future<void> _openEmail(BuildContext context) async {
    final info = await (supportInfo ?? _defaultSupportInfo)();
    if (await _open(supportEmailUri(info))) return;
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text(
            "No email app found. We'll copy our address for you.",
          ),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: 'Copy',
            onPressed: () =>
                Clipboard.setData(const ClipboardData(text: _supportEmail)),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AmbientScaffold(
      // Glow runs behind the transparent header; the default SafeArea still
      // keeps content below it (Scaffold adds the bar height to the inset).
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: Text(
          'Feedback & Support',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: c.textPrimary,
            fontSize: 18,
            letterSpacing: -0.5,
          ),
        ),
        centerTitle: false,
        elevation: 0,
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        iconTheme: IconThemeData(color: c.textSecondary),
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          24,
          24,
          24,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                'HOW CAN WE HELP?',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: c.textTertiary,
                  letterSpacing: 1.2,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              decoration: BoxDecoration(
                color: c.surface,
                border: Border.all(color: c.border),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  _FeedbackTile(
                    key: const Key('feedback-bug'),
                    icon: PhosphorIconsRegular.bug,
                    title: 'Report a Bug',
                    subtitle: 'Something not working as expected?',
                    external: true,
                    onTap: () => _openUrl(context, _bugReportUrl),
                    showDivider: true,
                  ),
                  _FeedbackTile(
                    key: const Key('feedback-feature'),
                    icon: PhosphorIconsRegular.lightbulb,
                    title: 'Request a Feature',
                    subtitle: 'Got an idea to make the app better?',
                    external: true,
                    onTap: () => _openUrl(context, _featureRequestUrl),
                    showDivider: true,
                  ),
                  _FeedbackTile(
                    key: const Key('feedback-email'),
                    icon: PhosphorIconsRegular.envelopeSimple,
                    title: 'Contact Support',
                    subtitle: _supportEmail,
                    onTap: () => _openEmail(context),
                    showDivider: false,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'The bug and feature forms open in your browser. Support emails '
              'include your app and phone version so we can help faster; you '
              'can delete that line before sending.',
              style: TextStyle(
                fontSize: 12,
                color: c.textTertiary,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FeedbackTile extends StatelessWidget {
  const _FeedbackTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    required this.showDivider,
    this.external = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool showDivider;

  /// Opens the browser rather than something in the app.
  final bool external;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      children: [
        Semantics(
          button: true,
          link: external,
          label:
              '$title. $subtitle${external ? '. Opens in your browser' : ''}',
          excludeSemantics: true,
          onTap: onTap,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Row(
                children: [
                  Icon(icon, color: c.textSecondary, size: 22),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: c.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: TextStyle(fontSize: 12, color: c.textTertiary),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    external
                        ? PhosphorIconsRegular.arrowSquareOut
                        : PhosphorIconsRegular.caretRight,
                    color: c.textTertiary,
                    size: 20,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (showDivider)
          Divider(height: 1, color: c.divider, indent: 58, endIndent: 0),
      ],
    );
  }
}
