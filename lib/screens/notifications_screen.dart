import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../models/athlete_profile.dart';
import '../services/social_service.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_scaffold.dart';
import 'athlete_list_screen.dart' show AthleteAvatar;
import 'athlete_profile_screen.dart';

/// Notifications: follow requests to confirm or delete (a private account
/// receives these), otherwise the all-caught-up state.
class NotificationsScreen extends StatefulWidget {
  /// Test seam: replaces [SocialService.followRequests].
  @visibleForTesting
  final Future<List<AthleteProfile>> Function()? requestsLoader;

  const NotificationsScreen({super.key, this.requestsLoader});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<AthleteProfile>? _requests;
  bool _failed = false;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_failed) setState(() => _failed = false);
    try {
      final requests = widget.requestsLoader != null
          ? await widget.requestsLoader!()
          : await SocialService.instance.followRequests();
      if (mounted) setState(() => _requests = requests);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _respond(AthleteProfile a, {required bool accept}) async {
    if (_busy.contains(a.id)) return;
    HapticFeedback.lightImpact();
    setState(() => _busy.add(a.id));
    final ok = accept
        ? await SocialService.instance.acceptRequest(a.id)
        : await SocialService.instance.removeFollower(a.id);
    if (!mounted) return;
    setState(() {
      _busy.remove(a.id);
      if (ok) _requests?.removeWhere((r) => r.id == a.id);
    });
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Couldn't update the request. Try again."),
        ),
      );
    }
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
          'Notifications',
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
        leading: IconButton(
          icon: Icon(PhosphorIconsRegular.arrowLeft, color: c.textPrimary),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    final c = context.colors;
    final requests = _requests;
    if (requests == null && !_failed) {
      return const Center(child: CircularProgressIndicator());
    }
    if (requests == null || requests.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          children: [
            SizedBox(
              height: MediaQuery.of(context).size.height * 0.7,
              child: _failed ? _Failure(onRetry: _load) : const _AllCaughtUp(),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            child: Text(
              'FOLLOW REQUESTS · ${requests.length}',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: c.textTertiary,
                letterSpacing: 1.2,
              ),
            ),
          ),
          for (final a in requests) _requestRow(context, a),
        ],
      ),
    );
  }

  Widget _requestRow(BuildContext context, AthleteProfile a) {
    final c = context.colors;
    final busy = _busy.contains(a.id);
    return ListTile(
      key: ValueKey('request-${a.id}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => AthleteProfileScreen(athleteId: a.id),
        ),
      ),
      leading: AthleteAvatar(athlete: a, radius: 20),
      title: Text(
        a.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontWeight: FontWeight.w600, color: c.textPrimary),
      ),
      subtitle: Text(
        'wants to follow you',
        style: TextStyle(fontSize: 12, color: c.textTertiary),
      ),
      trailing: busy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _pill(
                  context,
                  key: ValueKey('confirm-${a.id}'),
                  label: 'Confirm',
                  filled: true,
                  onTap: () => _respond(a, accept: true),
                ),
                const SizedBox(width: 8),
                _pill(
                  context,
                  key: ValueKey('delete-${a.id}'),
                  label: 'Delete',
                  filled: false,
                  onTap: () => _respond(a, accept: false),
                ),
              ],
            ),
    );
  }

  Widget _pill(
    BuildContext context, {
    required Key key,
    required String label,
    required bool filled,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    return GestureDetector(
      key: key,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: filled ? c.accent : c.surface,
          border: Border.all(color: filled ? c.accent : c.border),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: filled ? c.onAccent : c.textPrimary,
          ),
        ),
      ),
    );
  }
}

class _AllCaughtUp extends StatelessWidget {
  const _AllCaughtUp();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: c.surface,
                border: Border.all(color: c.border),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(
                PhosphorIconsRegular.bell,
                size: 32,
                color: c.textFaint,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              "You're all caught up",
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: c.textPrimary,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Max will let you know when something needs your attention.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: c.textTertiary,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Failure extends StatelessWidget {
  final VoidCallback onRetry;
  const _Failure({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            "Couldn't load notifications.",
            style: TextStyle(color: c.textTertiary),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: onRetry,
            child: Text(
              'Retry',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: c.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
