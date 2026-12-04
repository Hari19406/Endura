// lib/models/referral_models.dart
//
// What the referral functions return. The server owns every rule; these only
// describe the answer for the Invite Friends screen.

/// Where one code has got to, for the activity list.
enum ReferralCodeStage {
  /// Not used yet, ready to share.
  ready,

  /// A friend redeemed it and has their free days; nothing paid yet.
  awaitingPayment,

  /// The friend paid; the referrer's reward waits out the refund hold.
  rewardPending,

  /// The referrer has received their days.
  successful,

  /// Ran out before anyone used it.
  expired,

  /// Disabled by us, or cancelled because the friend's payment was refunded.
  rejected,
}

class ReferralCode {
  final String code;
  final String status;
  final DateTime? createdAt;
  final DateTime? expiresAt;
  final DateTime? redeemedAt;
  final String? friendStatus;
  final String? rewardStatus;
  final DateTime? rewardAvailableAt;

  const ReferralCode({
    required this.code,
    required this.status,
    this.createdAt,
    this.expiresAt,
    this.redeemedAt,
    this.friendStatus,
    this.rewardStatus,
    this.rewardAvailableAt,
  });

  factory ReferralCode.fromJson(Map<String, dynamic> json) => ReferralCode(
    code: json['code'] as String? ?? '',
    status: json['status'] as String? ?? 'active',
    createdAt: _date(json['created_at']),
    expiresAt: _date(json['expires_at']),
    redeemedAt: _date(json['redeemed_at']),
    friendStatus: json['friend_status'] as String?,
    rewardStatus: json['reward_status'] as String?,
    rewardAvailableAt: _date(json['reward_available_at']),
  );

  ReferralCodeStage get stage {
    if (status == 'disabled') return ReferralCodeStage.rejected;
    return switch (friendStatus) {
      'awaiting_payment' => ReferralCodeStage.awaitingPayment,
      'cancelled' => ReferralCodeStage.rejected,
      'qualified' => switch (rewardStatus) {
        'granted' => ReferralCodeStage.successful,
        'cancelled' => ReferralCodeStage.rejected,
        _ => ReferralCodeStage.rewardPending,
      },
      _ =>
        status == 'expired'
            ? ReferralCodeStage.expired
            : ReferralCodeStage.ready,
    };
  }
}

class ReferralReward {
  final String role;
  final int rewardDays;
  final String status;
  final DateTime? grantedAt;
  final DateTime? expiresAt;
  final DateTime? createdAt;

  const ReferralReward({
    required this.role,
    required this.rewardDays,
    required this.status,
    this.grantedAt,
    this.expiresAt,
    this.createdAt,
  });

  factory ReferralReward.fromJson(Map<String, dynamic> json) => ReferralReward(
    role: json['role'] as String? ?? 'friend',
    rewardDays: _int(json['reward_days']),
    status: json['reward_status'] as String? ?? 'pending',
    grantedAt: _date(json['granted_at']),
    expiresAt: _date(json['expires_at']),
    createdAt: _date(json['created_at']),
  );

  bool get isGranted => status == 'granted';

  /// Pending, or being retried after a RevenueCat failure: still on its way.
  bool get isOnItsWay =>
      status == 'pending' || status == 'processing' || status == 'failed';

  bool get isCancelled => status == 'cancelled';
}

class ReferralOverview {
  final bool enabled;
  final int rewardDays;
  final int holdDays;
  final int codeExpiryDays;
  final int yearlyLimit;
  final int usedThisYear;
  final int maxActiveCodes;
  final bool canRedeem;
  final int successfulReferrals;
  final int daysEarned;
  final DateTime? latestGrantedAt;
  final List<ReferralCode> codes;
  final List<ReferralReward> rewards;

  const ReferralOverview({
    required this.enabled,
    required this.rewardDays,
    required this.holdDays,
    required this.codeExpiryDays,
    required this.yearlyLimit,
    required this.usedThisYear,
    required this.maxActiveCodes,
    required this.canRedeem,
    required this.successfulReferrals,
    required this.daysEarned,
    this.latestGrantedAt,
    this.codes = const [],
    this.rewards = const [],
  });

  factory ReferralOverview.fromJson(Map<String, dynamic> json) =>
      ReferralOverview(
        enabled: json['enabled'] as bool? ?? false,
        rewardDays: _int(json['reward_days'], fallback: 30),
        holdDays: _int(json['hold_days'], fallback: 14),
        codeExpiryDays: _int(json['code_expiry_days'], fallback: 30),
        yearlyLimit: _int(json['yearly_limit'], fallback: 20),
        usedThisYear: _int(json['used_this_year']),
        maxActiveCodes: _int(json['max_active_codes'], fallback: 10),
        canRedeem: json['can_redeem'] as bool? ?? false,
        successfulReferrals: _int(json['successful_referrals']),
        daysEarned: _int(json['days_earned']),
        latestGrantedAt: _date(json['latest_granted_at']),
        codes: _list(json['codes'], ReferralCode.fromJson),
        rewards: _list(json['rewards'], ReferralReward.fromJson),
      );

  /// Codes still waiting for a friend, newest first (the server's order).
  List<ReferralCode> get unusedCodes =>
      codes.where((c) => c.stage == ReferralCodeStage.ready).toList();

  /// Codes a friend actually redeemed. Expired or disabled codes nobody used
  /// aren't people, so they stay out of the friends list.
  List<ReferralCode> get redeemedCodes =>
      codes.where((c) => c.friendStatus != null).toList();

  /// When free Pro from referrals runs out, or null if none is active.
  DateTime? activeRewardUntil(DateTime now) {
    DateTime? latest;
    for (final reward in rewards) {
      final expiry = reward.expiresAt;
      if (reward.isGranted &&
          expiry != null &&
          expiry.isAfter(now) &&
          (latest == null || expiry.isAfter(latest))) {
        latest = expiry;
      }
    }
    return latest;
  }
}

/// Answer from generating a code: the code, or why not.
class GenerateCodeResult {
  final String? code;
  final String? reason;
  final int? limit;

  const GenerateCodeResult({this.code, this.reason, this.limit});

  factory GenerateCodeResult.fromJson(Map<String, dynamic> json) =>
      json['ok'] == true
      ? GenerateCodeResult(code: json['code'] as String?)
      : GenerateCodeResult(
          reason: json['reason'] as String? ?? kReferralFailureUnknown,
          limit: json['limit'] == null ? null : _int(json['limit']),
        );

  bool get ok => code != null;
}

/// Answer from redeeming a code.
class RedeemCodeResult {
  final bool ok;
  final String? reason;
  final int rewardDays;

  const RedeemCodeResult({required this.ok, this.reason, this.rewardDays = 30});

  factory RedeemCodeResult.fromJson(Map<String, dynamic> json) =>
      RedeemCodeResult(
        ok: json['ok'] == true,
        reason: json['ok'] == true
            ? null
            : json['reason'] as String? ?? kReferralFailureUnknown,
        rewardDays: _int(json['reward_days'], fallback: 30),
      );
}

/// The request never got an answer.
const kReferralFailureNetwork = 'network';
const kReferralFailureUnknown = 'try_again';

/// Plain words for each reason the server can give.
String referralFailureMessage(String? reason, {int? limit}) => switch (reason) {
  'invalid_code' => "We can't find that code. Check it and try again.",
  'already_used' =>
    'That code has already been used. Ask your friend for a new one.',
  'expired' => 'That code has expired. Ask your friend for a new one.',
  'code_unavailable' =>
    "That code can't be used right now. Ask your friend for a new one.",
  'own_code' => "You can't use your own code.",
  'already_referred' => "You've already used a referral code.",
  'already_claimed' => 'This email has already used a referral code.',
  'account_not_eligible' => 'Referral codes are only for new accounts.',
  'not_verified' => 'Verify your email first, then try again.',
  'not_eligible' => "This account can't use referrals.",
  'too_many_attempts' => 'Too many tries. Please wait an hour and try again.',
  'program_disabled' => 'Referrals are paused right now.',
  'not_authenticated' => 'Sign in to use referrals.',
  'too_many_active_codes' =>
    'You have ${limit ?? 'too many'} unused codes. Share those first.',
  'yearly_limit_reached' =>
    limit == null
        ? "You've reached this year's referral limit."
        : "You've reached this year's limit of $limit referrals.",
  kReferralFailureNetwork => 'Check your connection and try again.',
  _ => 'Something went wrong. Please try again.',
};

DateTime? _date(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toLocal() : null;

int _int(Object? value, {int fallback = 0}) =>
    value is num ? value.toInt() : fallback;

List<T> _list<T>(Object? value, T Function(Map<String, dynamic>) parse) =>
    value is List
    ? value
          .whereType<Map>()
          .map((e) => parse(Map<String, dynamic>.from(e)))
          .toList()
    : <T>[];
