// lib/services/referral_service.dart
//
// The app's only door into the referral programme. It passes a code string to
// the server and shows the answer: every rule and reward lives server-side, so
// nothing here can grant anything. See docs/referrals.md.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/referral_models.dart';
import 'analytics_service.dart';
import 'revenue_cat_service.dart';

typedef ReferralRpc =
    Future<dynamic> Function(String function, {Map<String, dynamic>? params});

const _kPlayStoreUrl =
    'https://play.google.com/store/apps/details?id=com.hari.endura';

/// Master switch for the referral programme's entry points (Settings, You,
/// onboarding). OFF until the referral database changes
/// (supabase/migrations/20261106182631_referral_system.sql) are applied to
/// production: without them every referral call fails. Turn it on when they
/// are.
bool referralsLive = false;

/// Android only for now: Apple bars apps from using their own codes to unlock
/// content (guideline 3.1.1), so check with App Review before opening this on
/// iOS. Gates the entry points; the server rules don't depend on it.
bool get referralsAvailableOnThisPlatform =>
    referralsLive && defaultTargetPlatform == TargetPlatform.android;

/// The invitation people send. The first-person voice is the referrer's own,
/// since they're the one sending it.
String referralInviteMessage(
  String code, {
  required int rewardDays,
  bool? includePlayLink,
}) {
  final withLink =
      includePlayLink ?? defaultTargetPlatform == TargetPlatform.android;
  return "Hey! I've been using Endura to improve my running. "
      'Join me and get $rewardDays days of Endura Pro for free.\n\n'
      'Use my referral code: $code\n\n'
      'Start running smarter with Endura!'
      '${withLink ? '\n$_kPlayStoreUrl' : ''}';
}

class ReferralService {
  ReferralService({
    ReferralRpc? rpc,
    String? Function()? currentUserId,
    Future<void> Function()? refreshEntitlements,
    Future<void> Function(String message)? shareText,
    List<Duration>? postRedeemChecks,
  }) : _rpc = rpc ?? _supabaseRpc,
       _currentUserId = currentUserId ?? _supabaseUserId,
       _refreshEntitlements =
           refreshEntitlements ?? RevenueCatService.refreshEntitlements,
       _shareText = shareText ?? _shareWithSystemSheet,
       _postRedeemChecks = postRedeemChecks ?? _defaultPostRedeemChecks;

  static final ReferralService instance = ReferralService();

  static const _timeout = Duration(seconds: 15);

  // The reward normally lands within seconds of redeeming; later launches catch
  // anything slower.
  static const _defaultPostRedeemChecks = [
    Duration(seconds: 3),
    Duration(seconds: 10),
    Duration(seconds: 30),
  ];

  final ReferralRpc _rpc;
  final String? Function() _currentUserId;
  final Future<void> Function() _refreshEntitlements;
  final Future<void> Function(String message) _shareText;
  final List<Duration> _postRedeemChecks;

  static Future<dynamic> _supabaseRpc(
    String function, {
    Map<String, dynamic>? params,
  }) => Supabase.instance.client.rpc(function, params: params);

  static String? _supabaseUserId() =>
      Supabase.instance.client.auth.currentUser?.id;

  static Future<void> _shareWithSystemSheet(String message) =>
      SharePlus.instance.share(ShareParams(text: message));

  Future<Map<String, dynamic>> _call(
    String function, {
    Map<String, dynamic>? params,
  }) async {
    final result = await _rpc(function, params: params).timeout(_timeout);
    return Map<String, dynamic>.from(result as Map);
  }

  /// Throws when it can't load, so the screen can offer a retry.
  Future<ReferralOverview> loadOverview() async {
    final json = await _call('get_my_referrals');
    if (json['ok'] != true) {
      throw StateError('get_my_referrals: ${json['reason']}');
    }
    final overview = ReferralOverview.fromJson(json);
    unawaited(_refreshIfNewGrant(overview));
    return overview;
  }

  Future<GenerateCodeResult> generateCode() async {
    try {
      final result = GenerateCodeResult.fromJson(
        await _call('generate_referral_code'),
      );
      if (result.ok) {
        unawaited(Analytics.referralCodeGenerated());
      }
      return result;
    } catch (e) {
      debugPrint('[Referrals] generate failed: $e');
      return const GenerateCodeResult(reason: kReferralFailureNetwork);
    }
  }

  Future<RedeemCodeResult> redeem(String code) async {
    RedeemCodeResult result;
    try {
      result = RedeemCodeResult.fromJson(
        await _call('redeem_referral_code', params: {'p_code': code}),
      );
    } catch (e) {
      debugPrint('[Referrals] redeem failed: $e');
      result = const RedeemCodeResult(
        ok: false,
        reason: kReferralFailureNetwork,
      );
    }

    if (result.ok) {
      unawaited(Analytics.referralCodeRedeemed());
      unawaited(_checkForGrantAfterRedeem());
    } else {
      unawaited(Analytics.referralCodeRejected(result.reason ?? 'unknown'));
    }
    return result;
  }

  Future<void> shareCode(String code, {required int rewardDays}) async {
    await _shareText(referralInviteMessage(code, rewardDays: rewardDays));
    unawaited(Analytics.referralCodeShared());
  }

  /// Picks up a reward granted while the app was closed. Never throws.
  Future<void> syncEntitlementIfNeeded() async {
    try {
      await loadOverview();
    } catch (e) {
      debugPrint('[Referrals] sync skipped: $e');
    }
  }

  Future<void> _checkForGrantAfterRedeem() async {
    for (final delay in _postRedeemChecks) {
      await Future<void>.delayed(delay);
      try {
        final overview = await loadOverview();
        if (overview.rewards.any((r) => r.isGranted)) return;
      } catch (e) {
        debugPrint('[Referrals] post-redeem check failed: $e');
      }
    }
  }

  /// RevenueCat only tells the app about a server-side grant when asked, so
  /// refresh once for each new grant rather than on every load.
  Future<void> _refreshIfNewGrant(ReferralOverview overview) async {
    final latest = overview.latestGrantedAt;
    final userId = _currentUserId();
    if (latest == null || userId == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = 'referral_last_granted_$userId';
      final stamp = latest.toUtc().toIso8601String();
      if (prefs.getString(key) == stamp) return;
      await _refreshEntitlements();
      await prefs.setString(key, stamp);
    } catch (e) {
      debugPrint('[Referrals] entitlement refresh failed: $e');
    }
  }
}
