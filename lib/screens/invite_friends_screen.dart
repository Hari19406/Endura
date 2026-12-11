// lib/screens/invite_friends_screen.dart
//
// The referral programme's one screen: one code to share at the top, the friends
// who used a code below, then the rewards earned. Older unused codes stay folded
// away. Works the same for free and paid users. Nothing here decides anything;
// the server owns every rule.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../models/referral_models.dart';
import '../services/referral_service.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_scaffold.dart';
import '../widgets/glass_card.dart';
import '../widgets/redeem_referral_code_sheet.dart';
import '../widgets/tappable.dart';

String _shortDate(DateTime date) => DateFormat('d MMM y').format(date);

class InviteFriendsScreen extends StatefulWidget {
  /// Test and Dev Launcher seam; the app uses [ReferralService.instance].
  final ReferralService? service;

  const InviteFriendsScreen({super.key, this.service});

  @override
  State<InviteFriendsScreen> createState() => _InviteFriendsScreenState();
}

class _InviteFriendsScreenState extends State<InviteFriendsScreen> {
  late final ReferralService _service =
      widget.service ?? ReferralService.instance;

  ReferralOverview? _overview;
  bool _failed = false;
  bool _generating = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_failed) setState(() => _failed = false);
    try {
      final overview = await _service.loadOverview();
      if (mounted) setState(() => _overview = overview);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _generate() async {
    if (_generating) return;
    HapticFeedback.lightImpact();
    final hadCode = _overview?.unusedCodes.isNotEmpty ?? false;
    setState(() => _generating = true);
    final result = await _service.generateCode();
    if (!mounted) return;
    if (result.ok) {
      await _load();
      if (hadCode && mounted) {
        _toast('New code ready. Your earlier one still works.');
      }
    } else {
      _toast(referralFailureMessage(result.reason, limit: result.limit));
    }
    if (mounted) setState(() => _generating = false);
  }

  Future<void> _copy(String code) async {
    HapticFeedback.selectionClick();
    await Clipboard.setData(ClipboardData(text: code));
    if (mounted) _toast('Code copied');
  }

  Future<void> _share(String code, int rewardDays) async {
    HapticFeedback.selectionClick();
    try {
      await _service.shareCode(code, rewardDays: rewardDays);
    } catch (_) {
      if (mounted) _toast("Couldn't open sharing. Copy the code instead.");
    }
  }

  Future<void> _enterCode(int rewardDays) async {
    final redeemed = await showRedeemReferralCodeSheet(
      context,
      service: _service,
    );
    if (!redeemed || !mounted) return;
    _toast("You're in. Your $rewardDays days of Endura Pro are on the way.");
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AmbientScaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: Text(
          'Invite Friends',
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
          tooltip: 'Back',
          icon: Icon(PhosphorIconsRegular.arrowLeft, color: c.textPrimary),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: _body(),
    );
  }

  Widget _body() {
    final overview = _overview;
    if (overview == null) {
      return _failed
          ? RefreshIndicator(
              color: context.colors.accent,
              onRefresh: _load,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _LoadFailure(onRetry: _load),
                  ),
                ],
              ),
            )
          : const _InviteSkeleton();
    }
    final c = context.colors;
    final activeUntil = overview.activeRewardUntil(DateTime.now());
    final unused = overview.unusedCodes;
    final friends = overview.redeemedCodes;
    return RefreshIndicator(
      color: c.accent,
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          Text(
            'Run together. Grow together.',
            style: TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.6,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Invite your friends to Endura. They get ${overview.rewardDays} '
            'days of Endura Pro. You get the same, ${overview.holdDays} days '
            'after they subscribe.',
            style: TextStyle(fontSize: 14, height: 1.4, color: c.textSecondary),
          ),
          const SizedBox(height: 20),
          if (!overview.enabled)
            Text(
              referralFailureMessage('program_disabled'),
              style: TextStyle(fontSize: 14, color: c.textTertiary),
            )
          else if (unused.isEmpty) ...[
            _PrimaryPill(
              key: const Key('referral-generate'),
              label: 'Generate referral code',
              busy: _generating,
              onTap: _generate,
            ),
            const SizedBox(height: 10),
            const _EmptyNote('Each code works for one friend.'),
          ] else ...[
            _InviteCard(
              code: unused.first,
              generating: _generating,
              onCopy: () => _copy(unused.first.code),
              onShare: () => _share(unused.first.code, overview.rewardDays),
              onInviteAnother: _generate,
            ),
            if (unused.length > 1) ...[
              const SizedBox(height: 10),
              _OlderCodes(
                codes: unused.sublist(1),
                onCopy: _copy,
                onShare: (code) => _share(code, overview.rewardDays),
              ),
            ],
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _StatCard(
                  key: const Key('referral-stat-successful'),
                  value: '${overview.successfulReferrals}',
                  label: 'Successful referrals',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _StatCard(
                  key: const Key('referral-stat-days'),
                  value: '${overview.daysEarned}',
                  label: 'Pro days earned',
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '${overview.usedThisYear} of ${overview.yearlyLimit} referrals '
            'used this year',
            key: const Key('referral-yearly-count'),
            style: TextStyle(fontSize: 12, color: c.textTertiary),
          ),
          if (overview.canRedeem) ...[
            const SizedBox(height: 12),
            _HaveCodeRow(onTap: () => _enterCode(overview.rewardDays)),
          ],
          const SizedBox(height: 24),
          const _SectionHeader('FRIENDS'),
          const SizedBox(height: 12),
          if (friends.isEmpty)
            const _EmptyNote('Friends who use your codes will show up here.')
          else
            for (final code in friends) ...[
              _FriendRow(
                code: code,
                rewardDays: overview.rewardDays,
                holdDays: overview.holdDays,
              ),
              const SizedBox(height: 10),
            ],
          const SizedBox(height: 14),
          const _SectionHeader('REWARDS'),
          const SizedBox(height: 12),
          if (activeUntil != null) ...[
            _ActiveRewardCard(until: activeUntil),
            const SizedBox(height: 10),
          ],
          if (overview.rewards.isEmpty)
            _EmptyNote('Your rewards will show up here.')
          else
            for (final reward in overview.rewards) ...[
              _RewardRow(reward: reward),
              const SizedBox(height: 10),
            ],
          const SizedBox(height: 14),
          Text(
            'Each code works once and expires after '
            '${overview.codeExpiryDays} days. If you already subscribe, your '
            'free days are added after your current period, and your billing '
            "isn't paused.",
            key: const Key('referral-fine-print'),
            style: TextStyle(fontSize: 12, height: 1.4, color: c.textTertiary),
          ),
        ],
      ),
    );
  }
}

class _PrimaryPill extends StatelessWidget {
  final String label;
  final bool busy;
  final VoidCallback onTap;

  const _PrimaryPill({
    super.key,
    required this.label,
    required this.onTap,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tappable(
      onTap: busy ? null : onTap,
      semanticLabel: busy ? 'Working' : label,
      minHeight: 52,
      borderRadius: BorderRadius.circular(28),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: c.heroGradient,
        borderRadius: BorderRadius.circular(28),
      ),
      child: busy
          ? SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: c.onAccent,
              ),
            )
          : Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: c.onAccent,
              ),
            ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final String value;
  final String label;

  const _StatCard({super.key, required this.value, required this.label});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: glassCardDecoration(c),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: c.textPrimary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(fontSize: 12, color: c.textTertiary)),
        ],
      ),
    );
  }
}

class _HaveCodeRow extends StatelessWidget {
  final VoidCallback onTap;

  const _HaveCodeRow({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return InkWell(
      key: const Key('referral-have-code'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: glassCardDecoration(c),
        child: Row(
          children: [
            Icon(PhosphorIconsRegular.ticket, size: 20, color: c.textSecondary),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Have a referral code?',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: c.textPrimary,
                ),
              ),
            ),
            Icon(PhosphorIconsRegular.caretRight, size: 20, color: c.textFaint),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String text;

  const _SectionHeader(this.text);

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: context.colors.textTertiary,
      letterSpacing: 1.2,
    ),
  );
}

class _EmptyNote extends StatelessWidget {
  final String text;

  const _EmptyNote(this.text);

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(fontSize: 13, color: context.colors.textTertiary),
  );
}

/// The newest unused code: the one thing to share.
class _InviteCard extends StatelessWidget {
  final ReferralCode code;
  final bool generating;
  final VoidCallback onCopy;
  final VoidCallback onShare;
  final VoidCallback onInviteAnother;

  const _InviteCard({
    required this.code,
    required this.generating,
    required this.onCopy,
    required this.onShare,
    required this.onInviteAnother,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final expires = code.expiresAt;
    return Container(
      key: const Key('referral-invite-card'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      decoration: glassCardDecoration(c),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    code.code,
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 2,
                      color: c.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Copy code',
                onPressed: onCopy,
                icon: Icon(PhosphorIconsRegular.copy, color: c.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            expires == null
                ? 'Works for one friend.'
                : 'Works for one friend. Expires ${_shortDate(expires)}.',
            style: TextStyle(fontSize: 12, color: c.textTertiary),
          ),
          const SizedBox(height: 14),
          _PrimaryPill(
            key: const Key('referral-share'),
            label: 'Share invite',
            onTap: onShare,
          ),
          const SizedBox(height: 4),
          TextButton(
            key: const Key('referral-invite-another'),
            onPressed: generating ? null : onInviteAnother,
            child: generating
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: c.chartAccent,
                    ),
                  )
                : Text(
                    'Invite another friend',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: c.chartAccent,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Older unused codes, folded away so the screen never reads as a list of
/// codes. They still work, so they stay reachable.
class _OlderCodes extends StatefulWidget {
  final List<ReferralCode> codes;
  final ValueChanged<String> onCopy;
  final ValueChanged<String> onShare;

  const _OlderCodes({
    required this.codes,
    required this.onCopy,
    required this.onShare,
  });

  @override
  State<_OlderCodes> createState() => _OlderCodesState();
}

class _OlderCodesState extends State<_OlderCodes> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final count = widget.codes.length;
    return Container(
      decoration: glassCardDecoration(c),
      child: Column(
        children: [
          Semantics(
            button: true,
            expanded: _open,
            label: count == 1
                ? '1 other unused code'
                : '$count other unused codes',
            onTap: () => setState(() => _open = !_open),
            excludeSemantics: true,
            child: InkWell(
              key: const Key('referral-older-codes'),
              onTap: () => setState(() => _open = !_open),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        count == 1
                            ? '1 other unused code'
                            : '$count other unused codes',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                    Icon(
                      _open
                          ? PhosphorIconsRegular.caretUp
                          : PhosphorIconsRegular.caretDown,
                      size: 20,
                      color: c.textFaint,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_open)
            for (final code in widget.codes)
              _OlderCodeRow(
                code: code,
                onCopy: () => widget.onCopy(code.code),
                onShare: () => widget.onShare(code.code),
              ),
        ],
      ),
    );
  }
}

class _OlderCodeRow extends StatelessWidget {
  final ReferralCode code;
  final VoidCallback onCopy;
  final VoidCallback onShare;

  const _OlderCodeRow({
    required this.code,
    required this.onCopy,
    required this.onShare,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final expires = code.expiresAt;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  code.code,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                    color: c.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (expires != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    'Expires ${_shortDate(expires)}',
                    style: TextStyle(fontSize: 12, color: c.textTertiary),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            tooltip: 'Copy code',
            onPressed: onCopy,
            icon: Icon(PhosphorIconsRegular.copy, color: c.textSecondary),
          ),
          IconButton(
            tooltip: 'Share invitation',
            onPressed: onShare,
            icon: Icon(PhosphorIconsRegular.shareNetwork, color: c.textPrimary),
          ),
        ],
      ),
    );
  }
}

/// One friend who redeemed a code. We don't show who they are, so the code is
/// what tells the referrer which friend this is.
class _FriendRow extends StatelessWidget {
  final ReferralCode code;
  final int rewardDays;
  final int holdDays;

  const _FriendRow({
    required this.code,
    required this.rewardDays,
    required this.holdDays,
  });

  (String, Color) _status(AppColors c) => switch (code.stage) {
    ReferralCodeStage.awaitingPayment => ('Friend joined', c.textPrimary),
    ReferralCodeStage.rewardPending => ('Friend subscribed', c.textPrimary),
    ReferralCodeStage.successful => ('Successful', c.success),
    _ => ('Not eligible', c.danger),
  };

  String _detail() {
    final available = code.rewardAvailableAt;
    return switch (code.stage) {
      ReferralCodeStage.awaitingPayment =>
        'Your reward comes $holdDays days after they subscribe.',
      ReferralCodeStage.rewardPending =>
        available == null
            ? 'Your $rewardDays days are on the way.'
            : 'Your $rewardDays days arrive around ${_shortDate(available)}.',
      ReferralCodeStage.successful => 'You earned $rewardDays days.',
      _ => "This referral didn't qualify.",
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final (status, statusColor) = _status(c);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: glassCardDecoration(c),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  status,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: statusColor,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                code.code,
                style: TextStyle(
                  fontSize: 12,
                  letterSpacing: 0.8,
                  color: c.textTertiary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            _detail(),
            style: TextStyle(fontSize: 12, color: c.textTertiary),
          ),
        ],
      ),
    );
  }
}

class _ActiveRewardCard extends StatelessWidget {
  final DateTime until;

  const _ActiveRewardCard({required this.until});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      key: const Key('referral-active-reward'),
      padding: const EdgeInsets.all(16),
      decoration: glassCardDecoration(c, borderColor: c.chartAccent),
      child: Row(
        children: [
          Icon(PhosphorIconsFill.sealCheck, size: 20, color: c.chartAccent),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Free Endura Pro until ${_shortDate(until)}',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: c.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RewardRow extends StatelessWidget {
  final ReferralReward reward;

  const _RewardRow({required this.reward});

  String _status() {
    final expires = reward.expiresAt;
    if (reward.isGranted) {
      return expires == null
          ? '+${reward.rewardDays} days'
          : '+${reward.rewardDays} days, until ${_shortDate(expires)}';
    }
    if (reward.isCancelled) return 'Cancelled';
    return 'On its way';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: glassCardDecoration(c),
      // Stacked, because a full date beside the title overflows narrow phones.
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            reward.role == 'referrer' ? 'Referral reward' : 'Welcome reward',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            _status(),
            style: TextStyle(
              fontSize: 12,
              color: reward.isGranted ? c.success : c.textTertiary,
            ),
          ),
        ],
      ),
    );
  }
}

class _LoadFailure extends StatelessWidget {
  final VoidCallback onRetry;

  const _LoadFailure({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            "We couldn't load your referrals.",
            style: TextStyle(fontSize: 14, color: c.textSecondary),
          ),
          const SizedBox(height: 8),
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(96, 48)),
            onPressed: onRetry,
            child: const Text('Try again'),
          ),
        ],
      ),
    );
  }
}

/// Card-shaped placeholders while the overview loads.
class _InviteSkeleton extends StatelessWidget {
  const _InviteSkeleton();

  @override
  Widget build(BuildContext context) {
    final fill = context.colors.textPrimary.withValues(alpha: 0.07);
    Widget box(double h) => Container(
      height: h,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(12),
      ),
    );
    return Semantics(
      label: 'Loading referrals',
      child: ListView(
        key: const Key('invite-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        children: [
          box(32),
          const SizedBox(height: 16),
          box(150),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: box(76)),
              const SizedBox(width: 12),
              Expanded(child: box(76)),
            ],
          ),
          const SizedBox(height: 24),
          box(64),
          const SizedBox(height: 10),
          box(64),
        ],
      ),
    );
  }
}
