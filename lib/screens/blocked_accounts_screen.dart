// Settings → Blocked accounts: everyone you've blocked, with Unblock.

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../models/athlete_profile.dart';
import '../services/social_service.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_scaffold.dart';
import 'athlete_list_screen.dart' show AthleteAvatar;

class BlockedAccountsScreen extends StatefulWidget {
  @visibleForTesting
  final SocialService? service;

  const BlockedAccountsScreen({super.key, this.service});

  @override
  State<BlockedAccountsScreen> createState() => _BlockedAccountsScreenState();
}

class _BlockedAccountsScreenState extends State<BlockedAccountsScreen> {
  SocialService get _svc => widget.service ?? SocialService.instance;

  List<AthleteProfile>? _people;
  bool _failed = false;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _failed = false);
    try {
      final people = await _svc.blockedAthletes();
      if (mounted) setState(() => _people = people);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _unblock(AthleteProfile a) async {
    if (_busy.contains(a.id)) return;
    setState(() => _busy.add(a.id));
    final done = await _svc.unblockAthlete(a.id);
    if (!mounted) return;
    setState(() {
      _busy.remove(a.id);
      if (done) _people = [...?_people]..removeWhere((p) => p.id == a.id);
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            done
                ? '${a.name} is unblocked.'
                : "Couldn't unblock ${a.name}. Try again.",
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AmbientScaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Text(
          'Blocked accounts',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: c.textPrimary,
            fontSize: 18,
          ),
        ),
      ),
      body: _body(c),
    );
  }

  Widget _message(AppColors c, String text, {VoidCallback? onRetry}) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(PhosphorIconsRegular.prohibit, size: 36, color: c.textTertiary),
          const SizedBox(height: 12),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: c.textSecondary),
          ),
          if (onRetry != null)
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(96, 48)),
              onPressed: onRetry,
              child: Text('Try again', style: TextStyle(color: c.textPrimary)),
            ),
        ],
      ),
    ),
  );

  Widget _body(AppColors c) {
    if (_failed) {
      return _message(c, "Couldn't load blocked accounts.", onRetry: _load);
    }
    final people = _people;
    if (people == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (people.isEmpty) {
      return _message(c, "You haven't blocked anyone.");
    }
    return ListView(
      padding: const EdgeInsets.only(top: 8, bottom: 24),
      children: [
        for (final a in people)
          ListTile(
            key: ValueKey('blocked-${a.id}'),
            leading: AthleteAvatar(athlete: a, radius: 20),
            title: Text(
              a.name,
              style: TextStyle(
                color: c.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
            trailing: OutlinedButton(
              key: ValueKey('unblock-${a.id}'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(96, 44),
                side: BorderSide(color: c.border),
              ),
              onPressed: _busy.contains(a.id) ? null : () => _unblock(a),
              child: Text('Unblock', style: TextStyle(color: c.textPrimary)),
            ),
          ),
      ],
    );
  }
}
