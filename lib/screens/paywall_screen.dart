import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../utils/legal_links.dart';
import '../services/offering_result.dart';
import '../services/revenue_cat_service.dart';
import '../services/user_name_service.dart';
import '../services/analytics_service.dart';
import '../theme/app_colors.dart';
import '../utils/trial_period.dart';
import '../engines/plan/materialized_plan.dart';
import '../engines/plan/plan_store.dart';
import '../utils/plan_access.dart';
import '../utils/plan_calendar.dart';
import '../utils/unit_utils.dart';
import 'plan_overview_screen.dart' show MaterializedWeekStrip;
import '../widgets/ambient_scaffold.dart';

// Cards on this page: 10px radius, 1px border (Night Ultra). The primary CTA
// is the one deliberate exception — a 28px pill.
const double _kCardRadius = 10;
const double _kCtaRadius = 28;
const _kTermsUrl = kTermsOfServiceUrl;
const _kPrivacyUrl = kPrivacyPolicyUrl;
const _kTimeoutMessage =
    'This is taking longer than expected. Check your connection and try again.';

/// Split-clock numerals — every price, day count and percentage on this page
/// reads like a runner's stopwatch: tabular monospaced digits instead of the
/// default proportional font, so figures line up the way splits do on a
/// pace band.
TextStyle _numeralStyle(
  Color color, {
  required double fontSize,
  FontWeight fontWeight = FontWeight.bold,
}) {
  return TextStyle(
    color: color,
    fontSize: fontSize,
    fontWeight: fontWeight,
    fontFamily: 'monospace',
    fontFeatures: const [FontFeature.tabularFigures()],
    letterSpacing: 0.2,
  );
}

class PaywallScreen extends StatefulWidget {
  /// Preview/test-only override — skips the RevenueCat network call and
  /// renders these packages directly. Never set in production code paths.
  final ({Package? annual, Package? monthly})? debugOffering;

  /// Test-only: the failure to show when [debugOffering] has no packages.
  final OfferingFailure? debugFailure;

  /// Entry point that opened the paywall (e.g. 'home_workout_card'), sent
  /// with every paywall analytics event so the funnel shows what converts.
  final String source;

  const PaywallScreen({
    super.key,
    this.debugOffering,
    this.debugFailure,
    this.source = 'unknown',
  });

  @override
  State<PaywallScreen> createState() => _PaywallScreenState();
}

class _PaywallScreenState extends State<PaywallScreen> {
  Package? _annualPackage;
  Package? _monthlyPackage;
  Package? _selected;
  bool _loadingOffering = true;
  OfferingFailure? _failure;
  String? _purchasingId;
  String _userName = '';

  /// Set once a purchase/restore unlocks Pro, so closing afterwards isn't
  /// counted as a dismissal.
  bool _converted = false;

  @override
  void initState() {
    super.initState();
    Analytics.paywallViewed(source: widget.source);
    _loadOffering();
    _loadUserName();
    _loadPlanPreview();
  }

  Future<void> _loadUserName() async {
    try {
      final name = await UserNameService.refresh();
      if (mounted) setState(() => _userName = name);
    } catch (e) {
      debugPrint('[Paywall] load name error: $e');
    }
  }

  Future<void> _loadOffering() async {
    setState(() => _loadingOffering = true);
    final debug = widget.debugOffering;
    final OfferingResult offering = debug != null
        ? OfferingResult(
            annual: debug.annual,
            monthly: debug.monthly,
            failure: (debug.annual ?? debug.monthly) == null
                ? (widget.debugFailure ?? OfferingFailure.network)
                : null,
          )
        : await RevenueCatService.fetchOffering();
    if (mounted) {
      setState(() {
        _annualPackage = offering.annual;
        _monthlyPackage = offering.monthly;
        _failure = offering.failure;
        // Default to the annual plan — the trial-led path.
        _selected = offering.annual ?? offering.monthly;
        _loadingOffering = false;
      });
    }
  }

  bool get _offeringUnavailable =>
      !_loadingOffering && _annualPackage == null && _monthlyPackage == null;

  @override
  void dispose() {
    if (!_converted) Analytics.paywallDismissed(source: widget.source);
    super.dispose();
  }

  Future<void> _purchase(Package package) async {
    HapticFeedback.mediumImpact();
    setState(() => _purchasingId = package.identifier);
    final product = package.storeProduct;
    final plan = package.packageType.name;
    final hasTrial = product.introductoryPrice != null;
    Analytics.purchaseStarted(
      source: widget.source,
      plan: plan,
      price: product.price,
      currency: product.currencyCode,
      hasTrial: hasTrial,
    );
    try {
      final nowPro = await RevenueCatService.purchasePackage(package);
      if (nowPro) {
        _converted = true;
        await Analytics.subscriptionStarted(
          source: widget.source,
          plan: plan,
          price: product.price,
          currency: product.currencyCode,
          hasTrial: hasTrial,
        );
        if (mounted) Navigator.pop(context, true);
      } else {
        Analytics.purchaseFailed(
          source: widget.source,
          plan: plan,
          reason: 'no_entitlement',
        );
      }
    } on TimeoutException catch (e) {
      debugPrint('[Paywall] purchase timed out: $e');
      Analytics.purchaseFailed(
        source: widget.source,
        plan: plan,
        reason: 'timeout',
      );
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text(_kTimeoutMessage)));
      }
    } on PlatformException catch (e) {
      final code = PurchasesErrorHelper.getErrorCode(e);
      if (code == PurchasesErrorCode.purchaseCancelledError) {
        Analytics.purchaseCancelled(source: widget.source, plan: plan);
        return;
      }
      debugPrint('[Paywall] purchase error: $code');
      Analytics.purchaseFailed(
        source: widget.source,
        plan: plan,
        reason: code.name,
      );
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_friendlyError(code))));
      }
    } catch (e) {
      debugPrint('[Paywall] purchase error: $e');
      Analytics.purchaseFailed(
        source: widget.source,
        plan: plan,
        reason: 'unknown',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Something went wrong. Try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _purchasingId = null);
    }
  }

  Future<void> _restore() async {
    HapticFeedback.lightImpact();
    setState(() => _purchasingId = 'restore');
    try {
      final nowPro = await RevenueCatService.restorePurchases();
      if (nowPro) _converted = true;
      Analytics.restoreAttempted(
        source: widget.source,
        result: nowPro ? 'restored' : 'none_found',
      );
      if (mounted) {
        if (nowPro) {
          Navigator.pop(context, true);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No active subscription found.')),
          );
        }
      }
    } on TimeoutException catch (e) {
      debugPrint('[Paywall] restore timed out: $e');
      Analytics.restoreAttempted(source: widget.source, result: 'failed');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text(_kTimeoutMessage)));
      }
    } catch (e) {
      debugPrint('[Paywall] restore error: $e');
      Analytics.restoreAttempted(source: widget.source, result: 'failed');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Something went wrong. Try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _purchasingId = null);
    }
  }

  String _friendlyError(PurchasesErrorCode code) {
    switch (code) {
      case PurchasesErrorCode.networkError:
        return 'No internet. Check your connection and try again.';
      case PurchasesErrorCode.purchaseNotAllowedError:
        return 'Purchases are not enabled on this device.';
      case PurchasesErrorCode.paymentPendingError:
        return 'Payment is pending — check your App Store account.';
      default:
        return 'Something went wrong. Try again or restore purchases.';
    }
  }

  // ---- Trial helpers (driven off the selected package) -------------------

  // Shared with the free-trial page — see lib/utils/trial_period.dart.
  IntroductoryPrice? _introOf(Package? pkg) => freeTrialOf(pkg);

  int? _trialDays(IntroductoryPrice intro) => trialDaysOf(intro);

  /// Effective monthly cost of an annual plan. Prefers the store-provided
  /// `pricePerMonthString` (already localized and rounded by the store);
  /// falls back to price / 12 rounded to a whole unit.
  String _monthlyEquivalent(Package pkg) {
    final product = pkg.storeProduct;
    final monthly = product.price / 12;
    try {
      return NumberFormat.simpleCurrency(
        name: product.currencyCode,
      ).format(monthly);
    } catch (_) {
      // Unknown/empty currency code — fall back to the store's own string.
      final provided = product.pricePerMonthString;
      return (provided != null && provided.trim().isNotEmpty)
          ? provided.trim()
          : product.priceString;
    }
  }

  int? _savingsPercent() {
    final a = _annualPackage, m = _monthlyPackage;
    if (a == null || m == null) return null;
    final annualPrice = a.storeProduct.price;
    final monthlyPrice = m.storeProduct.price;
    if (monthlyPrice <= 0) return null;
    final pct = ((1.0 - (annualPrice / (monthlyPrice * 12.0))) * 100).round();
    return pct > 0 ? pct : null;
  }

  static String get _storeName => defaultTargetPlatform == TargetPlatform.iOS
      ? 'the App Store'
      : 'Google Play';

  /// The athlete's own week 3 (first paid week) for the locked preview; null
  /// without a plan or when the plan is two weeks or shorter.
  MaterializedWeek? _previewWeek;
  DateTime? _previewMonday;

  Future<void> _loadPlanPreview() async {
    try {
      final plan = await PlanStore.instance.load();
      final week = plan?.weekByNumber(kFreePlanWeeks + 1);
      if (plan == null || week == null || !mounted) return;
      setState(() {
        _previewWeek = week;
        _previewMonday = PlanCalendar.dateFor(plan.builtAt, week.weekNumber, 0);
      });
    } catch (e) {
      debugPrint('[Paywall] plan preview unavailable: $e');
    }
  }

  bool get _selectedIsAnnual =>
      _selected != null && _selected == _annualPackage;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final busy = _purchasingId != null;
    final intro = _introOf(_selected);
    final hasTrial = intro != null;
    final trialDays = intro != null ? _trialDays(intro) : null;

    return AmbientScaffold(
      safeArea: false,
      body: SafeArea(
        child: Column(
          children: [
            // ---- Header: close + centered title --------------------------
            SizedBox(
              height: 44,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Text(
                    'PREMIUM SUBSCRIPTION',
                    style: TextStyle(
                      color: c.textTertiary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.2,
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: IconButton(
                        key: const Key('paywall-close'),
                        tooltip: 'Close',
                        icon: Icon(
                          PhosphorIconsRegular.x,
                          color: c.textTertiary,
                        ),
                        onPressed: () {
                          HapticFeedback.lightImpact();
                          Navigator.pop(context, false);
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loadingOffering
                  ? Center(
                      child: CircularProgressIndicator(
                        color: c.heroGradientStart,
                      ),
                    )
                  : SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_selected != null)
                            _TopPriceBar(
                              colors: c,
                              selected: _selected!,
                              isAnnual: _selectedIsAnnual,
                              monthlyEquivalent: _selectedIsAnnual
                                  ? _monthlyEquivalent(_selected!)
                                  : null,
                            ),
                          if (_selected != null) const SizedBox(height: 28),
                          _Hero(colors: c, userName: _userName),
                          const SizedBox(height: 32),
                          const _RouteMarker(1, 'CHOOSE YOUR PLAN'),
                          const SizedBox(height: 16),
                          if (_annualPackage != null || _monthlyPackage != null)
                            _InlinePlanSelector(
                              colors: c,
                              annual: _annualPackage,
                              monthly: _monthlyPackage,
                              selected: _selected,
                              savingsPercent: _savingsPercent(),
                              monthlyEquivalent: _annualPackage != null
                                  ? _monthlyEquivalent(_annualPackage!)
                                  : null,
                              introOf: _introOf,
                              trialDaysOf: _trialDays,
                              onPick: (pkg) {
                                HapticFeedback.selectionClick();
                                setState(() => _selected = pkg);
                              },
                            )
                          else if (_offeringUnavailable)
                            _OfferingUnavailableCard(
                              colors: c,
                              failure: _failure ?? OfferingFailure.unknown,
                              onRetry: _loadOffering,
                            ),
                          const SizedBox(height: 36),
                          const _RouteMarker(2, 'WHY ENDURA'),
                          const SizedBox(height: 16),
                          const _FeatureTable(),
                          const SizedBox(height: 24),
                          const _TrainingProofRow(),
                          const SizedBox(height: 36),
                          const _RouteMarker(3, 'WHAT YOU UNLOCK'),
                          const SizedBox(height: 16),
                          if (_previewWeek != null &&
                              _previewMonday != null) ...[
                            _PlanPreviewCard(
                              week: _previewWeek!,
                              weekMonday: _previewMonday!,
                            ),
                            const SizedBox(height: 20),
                          ],
                          _TrustRow(colors: c),
                        ],
                      ),
                    ),
            ),
            // ---- Footer: price summary + CTA --------------------------------
            Container(
              decoration: BoxDecoration(
                color: c.background,
                border: Border(top: BorderSide(color: c.divider)),
              ),
              child: SafeArea(
                top: false,
                child: _offeringUnavailable
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(24, 14, 24, 14),
                        child: SizedBox(
                          width: double.infinity,
                          height: 56,
                          child: OutlinedButton(
                            onPressed: _loadOffering,
                            style: OutlinedButton.styleFrom(
                              backgroundColor: c.surface,
                              side: BorderSide(color: c.border),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  _kCardRadius,
                                ),
                              ),
                            ),
                            child: Text(
                              'Retry',
                              style: TextStyle(
                                color: c.textPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      )
                    : (!_loadingOffering && _selected != null)
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(24, 14, 24, 8),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _PriceSummary(
                              colors: c,
                              selected: _selected!,
                              isAnnual: _selectedIsAnnual,
                              hasTrial: hasTrial,
                              trialDays: trialDays,
                            ),
                            const SizedBox(height: 12),
                            Opacity(
                              opacity: busy ? 0.6 : 1.0,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: c.heroGradient,
                                  borderRadius: BorderRadius.circular(
                                    _kCtaRadius,
                                  ),
                                ),
                                child: SizedBox(
                                  width: double.infinity,
                                  height: 56,
                                  child: ElevatedButton(
                                    onPressed: busy
                                        ? null
                                        : () => _purchase(_selected!),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.transparent,
                                      disabledBackgroundColor:
                                          Colors.transparent,
                                      shadowColor: Colors.transparent,
                                      foregroundColor: c.onAccent,
                                      disabledForegroundColor: c.onAccent,
                                      elevation: 0,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(
                                          _kCtaRadius,
                                        ),
                                      ),
                                    ),
                                    child:
                                        _purchasingId == _selected!.identifier
                                        ? SizedBox(
                                            width: 22,
                                            height: 22,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: c.onAccent,
                                            ),
                                          )
                                        : Text(
                                            hasTrial
                                                ? (trialDays != null
                                                      ? 'Start $trialDays-day free trial'
                                                      : 'Start free trial')
                                                : (_selectedIsAnnual
                                                      ? 'Continue with Annual'
                                                      : 'Continue with Monthly'),
                                            style: const TextStyle(
                                              fontSize: 17,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            // The one "cancel anytime" on the page, next to
                            // the button, naming this phone's store.
                            Text(
                              hasTrial
                                  ? 'No commitment. Cancel anytime in $_storeName before your trial ends.'
                                  : 'Auto-renews. Cancel anytime in $_storeName.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: c.textTertiary,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 6),
                            TextButton(
                              onPressed: busy ? null : _restore,
                              child: _purchasingId == 'restore'
                                  ? SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: c.textTertiary,
                                      ),
                                    )
                                  : Text(
                                      'Restore purchases',
                                      style: TextStyle(
                                        color: c.textTertiary,
                                        fontSize: 13,
                                      ),
                                    ),
                            ),
                            Wrap(
                              alignment: WrapAlignment.center,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _LegalLink(
                                  'Terms of Use',
                                  _kTermsUrl,
                                  c.textFaint,
                                ),
                                Text(
                                  '  ·  ',
                                  style: TextStyle(
                                    color: c.textFaint,
                                    fontSize: 11,
                                  ),
                                ),
                                _LegalLink(
                                  'Privacy Policy',
                                  _kPrivacyUrl,
                                  c.textFaint,
                                ),
                              ],
                            ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---- Route marker: km-marker-style section divider -------------------------
//
// The page reads like a route from sign-up to race day — each section is a
// marker along that course, numbered the way distance markers are painted
// on a race route, with a lane-line rule running out from it.

class _RouteMarker extends StatelessWidget {
  final int index;
  final String label;
  const _RouteMarker(this.index, this.label);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Row(
      children: [
        Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: c.textPrimary.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(7),
          ),
          child: Text(
            index.toString().padLeft(2, '0'),
            style: _numeralStyle(c.textSecondary, fontSize: 11),
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            label,
            style: TextStyle(
              color: c.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.bold,
              letterSpacing: 1.0,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(child: Divider(color: c.divider, height: 1)),
      ],
    );
  }
}

// ---- Top price bar: always-visible plan + price summary -------------------

class _TopPriceBar extends StatelessWidget {
  final AppColors colors;
  final Package selected;
  final bool isAnnual;
  final String? monthlyEquivalent;

  const _TopPriceBar({
    required this.colors,
    required this.selected,
    required this.isAnnual,
    required this.monthlyEquivalent,
  });

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(_kCardRadius),
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: [
          Flexible(
            child: Text(
              isAnnual ? 'Annual price' : 'Monthly price',
              style: TextStyle(
                color: c.textSecondary,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 12),
          // Long prices (IDR, large text scale) shrink to fit instead of
          // overflowing; the suffix shares the price's baseline.
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    selected.storeProduct.priceString,
                    style: _numeralStyle(c.textPrimary, fontSize: 19),
                  ),
                  if (isAnnual && monthlyEquivalent != null) ...[
                    const SizedBox(width: 6),
                    Text(
                      '($monthlyEquivalent/mo)',
                      style: _numeralStyle(
                        c.textTertiary,
                        fontSize: 12,
                        fontWeight: FontWeight.normal,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---- Hero: app icon mark + personalized greeting ---------------------------
//
// The icon's glow breathes on a slow, quiet cycle — a resting-heart-rate cue
// for a running app, not a decorative flourish. It's the one deliberate
// motion moment on the page; everything else on screen holds still. Skipped
// entirely when the OS has "reduce motion" on.

class _Hero extends StatefulWidget {
  final AppColors colors;
  final String userName;

  const _Hero({required this.colors, required this.userName});

  @override
  State<_Hero> createState() => _HeroState();
}

class _HeroState extends State<_Hero> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started && !MediaQuery.of(context).disableAnimations) {
      _started = true;
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.colors;
    final greeting = widget.userName.isNotEmpty
        ? '${widget.userName}, your training\nstarts now'
        : 'Your training\nstarts now';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        AnimatedBuilder(
          animation: _pulse,
          builder: (_, child) {
            final t = MediaQuery.of(context).disableAnimations
                ? 0.0
                : _pulse.value;
            return Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                boxShadow: [
                  BoxShadow(
                    color: c.heroGradientStart.withValues(
                      alpha: 0.28 + (t * 0.16),
                    ),
                    blurRadius: 20 + (t * 10),
                    spreadRadius: 1 + (t * 2),
                  ),
                ],
              ),
              child: child,
            );
          },
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Image.asset(
              'assets/icon2.png',
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(
                color: c.heroGradientStart,
                child: Icon(
                  PhosphorIconsRegular.personSimpleRun,
                  color: c.onAccent,
                  size: 30,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          greeting,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: c.textPrimary,
            fontSize: 26,
            fontWeight: FontWeight.bold,
            height: 1.15,
            letterSpacing: -0.4,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'A plan built around your goal race, adjusted every week to keep you on track.',
          textAlign: TextAlign.center,
          style: TextStyle(color: c.textSecondary, fontSize: 14, height: 1.4),
        ),
      ],
    );
  }
}

// ---- Inline plan selector (Annual / Monthly cards) ------------------------

class _InlinePlanSelector extends StatelessWidget {
  final AppColors colors;
  final Package? annual;
  final Package? monthly;
  final Package? selected;
  final int? savingsPercent;
  final String? monthlyEquivalent;
  final IntroductoryPrice? Function(Package?) introOf;
  final int? Function(IntroductoryPrice) trialDaysOf;
  final ValueChanged<Package> onPick;

  const _InlinePlanSelector({
    required this.colors,
    required this.annual,
    required this.monthly,
    required this.selected,
    required this.savingsPercent,
    required this.monthlyEquivalent,
    required this.introOf,
    required this.trialDaysOf,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Column(
      children: [
        if (annual != null)
          _PlanCard(
            colors: c,
            title: 'Annual',
            price: monthlyEquivalent != null
                ? '$monthlyEquivalent/month'
                : annual!.storeProduct.priceString,
            priceCaption: monthlyEquivalent != null
                ? '${annual!.storeProduct.priceString}/year'
                : null,
            subtitle: 'Billed annually',
            highlight: 'Best for staying on track to race day',
            badge: savingsPercent != null
                ? 'SAVE $savingsPercent%'
                : 'BEST VALUE',
            trialTag: _trialTag(annual),
            isSelected: selected == annual,
            onTap: () => onPick(annual!),
          ),
        if (annual != null && monthly != null) const SizedBox(height: 12),
        if (monthly != null)
          _PlanCard(
            colors: c,
            title: 'Monthly',
            price: '${monthly!.storeProduct.priceString}/month',
            subtitle: 'Billed monthly',
            badge: null,
            trialTag: _trialTag(monthly),
            isSelected: selected == monthly,
            onTap: () => onPick(monthly!),
          ),
      ],
    );
  }

  String? _trialTag(Package? pkg) {
    final intro = introOf(pkg);
    if (intro == null) return null;
    final d = trialDaysOf(intro);
    return d != null ? '$d-day free trial' : 'Free trial';
  }
}

class _PlanCard extends StatelessWidget {
  final AppColors colors;
  final String title;
  final String price;
  final String? priceCaption;
  final String subtitle;
  final String? highlight;
  final String? badge;
  final String? trialTag;
  final bool isSelected;
  final VoidCallback onTap;

  const _PlanCard({
    required this.colors,
    required this.title,
    required this.price,
    this.priceCaption,
    required this.subtitle,
    this.highlight,
    required this.badge,
    required this.trialTag,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Semantics(
      button: true,
      selected: isSelected,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          decoration: BoxDecoration(
            color: isSelected
                ? c.goldAccent.withValues(alpha: 0.08)
                : c.surface,
            borderRadius: BorderRadius.circular(_kCardRadius),
            border: Border.all(
              color: isSelected ? c.goldAccent : c.border,
              width: 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (badge != null) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: c.goldAccent.withValues(alpha: 0.15),
                    border: Border.all(color: c.goldAccent),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        PhosphorIconsFill.sparkle,
                        color: c.goldAccent,
                        size: 12,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        badge!,
                        style: TextStyle(
                          color: c.goldAccent,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.3,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              Row(
                children: [
                  Icon(
                    isSelected
                        ? PhosphorIconsFill.checkCircle
                        : PhosphorIconsRegular.circle,
                    color: isSelected ? c.goldAccent : c.textTertiary,
                    size: 24,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            color: c.textPrimary,
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: TextStyle(color: c.textTertiary, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          price,
                          style: _numeralStyle(c.textPrimary, fontSize: 17),
                        ),
                        if (priceCaption != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            priceCaption!,
                            style: _numeralStyle(
                              c.textTertiary,
                              fontSize: 11,
                              fontWeight: FontWeight.normal,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              if (trialTag != null) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Icon(
                      PhosphorIconsRegular.clockCountdown,
                      color: c.goldAccent,
                      size: 14,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        trialTag!,
                        style: TextStyle(
                          color: c.goldAccent,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (highlight != null) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Icon(
                      PhosphorIconsFill.sparkle,
                      color: c.goldAccent,
                      size: 14,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        highlight!,
                        style: TextStyle(
                          color: c.goldAccent,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ---- Fallback shown when the store offering fails to load -----------------

/// User-facing copy per failure. "Check your connection" is only said when
/// the connection is actually the problem — otherwise Retry looks broken.
@visibleForTesting
({String title, String message}) offeringFailureCopy(OfferingFailure f) {
  switch (f) {
    case OfferingFailure.network:
      return (
        title: "Couldn't load pricing",
        message: 'Check your connection and try again.',
      );
    case OfferingFailure.storeUnavailable:
      return (
        title: 'App store unavailable',
        message:
            "Your device's app store isn't responding. Make sure it's "
            'installed and signed in, then try again.',
      );
    case OfferingFailure.invalidKey:
    case OfferingFailure.storeConfig:
    case OfferingFailure.noCurrentOffering:
    case OfferingFailure.packagesMissing:
      return (
        title: 'Pricing is unavailable right now',
        message: "This isn't a connection problem — we've been notified.",
      );
    case OfferingFailure.notConfigured:
    case OfferingFailure.unknown:
      return (
        title: "Couldn't load pricing",
        message: 'Something went wrong. Please try again.',
      );
  }
}

class _OfferingUnavailableCard extends StatelessWidget {
  final AppColors colors;
  final OfferingFailure failure;
  final VoidCallback onRetry;

  const _OfferingUnavailableCard({
    required this.colors,
    required this.failure,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final copy = offeringFailureCopy(failure);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(_kCardRadius),
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: [
          Icon(
            PhosphorIconsRegular.cloudSlash,
            color: c.textTertiary,
            size: 22,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  copy.title,
                  style: TextStyle(
                    color: c.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  copy.message,
                  style: TextStyle(color: c.textTertiary, fontSize: 12),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: onRetry,
            child: Text(
              'Retry',
              style: TextStyle(
                color: c.textPrimary,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---- Feature comparison table ----------------------------------------------

class _FeatureRow {
  final String label;
  final bool free;
  const _FeatureRow(this.label, {required this.free});
}

/// What each tier really gets. Pro's only gate is plan access from week 3
/// ([isPlanWeekLocked]); everything else is free and listed as such.
const _kFeatureRows = [
  _FeatureRow('Run tracking, GPS and splits', free: true),
  _FeatureRow('Friends feed, cheers and comments', free: true),
  _FeatureRow('Voice coaching', free: true),
  _FeatureRow('Your plan, weeks 1–2', free: true),
  _FeatureRow('Your plan, week 3 to race day', free: false),
  _FeatureRow('Guided workouts after week 2', free: false),
];

class _FeatureTable extends StatelessWidget {
  const _FeatureTable();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(_kCardRadius),
        border: Border.all(color: c.border),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Feature',
                    style: TextStyle(
                      color: c.textTertiary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                SizedBox(
                  width: 48,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'FREE',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: c.textTertiary,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 56,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          PhosphorIconsFill.sparkle,
                          color: c.goldAccent,
                          size: 13,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          'PRO',
                          style: TextStyle(
                            color: c.goldAccent,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: c.divider),
          for (int i = 0; i < _kFeatureRows.length; i++) ...[
            Semantics(
              label:
                  '${_kFeatureRows[i].label}: '
                  '${_kFeatureRows[i].free ? 'free and Pro' : 'Pro only'}',
              excludeSemantics: true,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _kFeatureRows[i].label,
                        style: TextStyle(color: c.textPrimary, fontSize: 14),
                      ),
                    ),
                    SizedBox(
                      width: 48,
                      // ✓ / ✗ — shape, not just colour, says included.
                      child: _kFeatureRows[i].free
                          ? Icon(
                              PhosphorIconsBold.check,
                              color: c.textSecondary,
                              size: 18,
                            )
                          : Icon(
                              PhosphorIconsBold.x,
                              color: c.textFaint,
                              size: 16,
                            ),
                    ),
                    SizedBox(
                      width: 56,
                      child: Icon(
                        PhosphorIconsBold.check,
                        color: c.goldAccent,
                        size: 18,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (i != _kFeatureRows.length - 1)
              Divider(height: 1, color: c.divider),
          ],
        ],
      ),
    );
  }
}

// ---- Training proof row: core training pillars --------------------------
//
// A lightweight, honest alternative to testimonials — three compact cards
// stating what the product actually does, with the gold "premium" accent
// on the icons only.

class _TrainingPillar {
  final IconData icon;
  final String title;
  final String subtitle;
  const _TrainingPillar(this.icon, this.title, this.subtitle);
}

const _kTrainingPillars = [
  _TrainingPillar(
    PhosphorIconsRegular.flagCheckered,
    'Full plan',
    'Every week to race day',
  ),
  _TrainingPillar(
    PhosphorIconsRegular.personSimpleRun,
    'Guided runs',
    'Step-by-step paces',
  ),
  _TrainingPillar(
    PhosphorIconsRegular.lightning,
    'Adaptive',
    'Paces matched to your fitness',
  ),
];

class _TrainingProofRow extends StatelessWidget {
  const _TrainingProofRow();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // Row sits inside the paywall's SingleChildScrollView, which hands it
    // unbounded height — plain `CrossAxisAlignment.stretch` there tries to
    // stretch every card to infinite height and crashes layout. IntrinsicHeight
    // gives the Row a real (content-derived) height first, so "stretch" has
    // something finite to stretch to — the three cards still match height.
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (int i = 0; i < _kTrainingPillars.length; i++) ...[
            if (i != 0) const SizedBox(width: 10),
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 16,
                ),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(_kCardRadius),
                  border: Border.all(color: c.border),
                ),
                child: Column(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: c.goldAccent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        _kTrainingPillars[i].icon,
                        color: c.goldAccent,
                        size: 18,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _kTrainingPillars[i].title,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: c.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _kTrainingPillars[i].subtitle,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: c.textTertiary,
                        fontSize: 12,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ---- Trust row (no fabricated stats/testimonials) --------------------------

class _TrustChip {
  final IconData icon;
  final String label;
  const _TrustChip(this.icon, this.label);
}

const _kTrustChips = [
  _TrustChip(PhosphorIconsRegular.slidersHorizontal, 'No generic templates'),
  _TrustChip(PhosphorIconsRegular.arrowsClockwise, 'Adapts every week'),
  _TrustChip(PhosphorIconsRegular.flagCheckered, 'Built for your race'),
];

class _TrustRow extends StatelessWidget {
  final AppColors colors;
  const _TrustRow({required this.colors});

  @override
  Widget build(BuildContext context) {
    final c = colors;
    return Row(
      children: _kTrustChips
          .map(
            (t) => Expanded(
              child: Column(
                children: [
                  Icon(t.icon, color: c.textSecondary, size: 20),
                  const SizedBox(height: 6),
                  Text(
                    t.label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: c.textSecondary,
                      fontSize: 12,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
          )
          .toList(),
    );
  }
}

// ---- Price summary above the CTA -----------------------------------------

class _PriceSummary extends StatelessWidget {
  final AppColors colors;
  final Package selected;
  final bool isAnnual;
  final bool hasTrial;
  final int? trialDays;

  const _PriceSummary({
    required this.colors,
    required this.selected,
    required this.isAnnual,
    required this.hasTrial,
    required this.trialDays,
  });

  @override
  Widget build(BuildContext context) {
    final c = colors;
    final price = selected.storeProduct.priceString;
    final period = isAnnual ? 'year' : 'month';

    final headline = hasTrial
        ? (trialDays != null
              ? '$trialDays days free, then $price/$period'
              : 'Free trial, then $price/$period')
        : '$price/$period · auto-renews';

    return Text(
      headline,
      textAlign: TextAlign.center,
      style: TextStyle(color: c.textSecondary, fontSize: 13),
    );
  }
}

class _LegalLink extends StatelessWidget {
  final String label;
  final String url;
  final Color color;

  const _LegalLink(this.label, this.url, this.color);

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      link: true,
      child: GestureDetector(
        onTap: () {
          HapticFeedback.lightImpact();
          launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
        },
        child: Text(
          label,
          style: TextStyle(
            color: color,
            fontSize: 11,
            decoration: TextDecoration.underline,
            decorationColor: color,
          ),
        ),
      ),
    );
  }
}

// ---- Locked preview of the athlete's own week 3 ---------------------------

/// Their real week 3 (first paid week), blurred behind a lock — so it's clear
/// what the subscription unlocks.
class _PlanPreviewCard extends StatelessWidget {
  final MaterializedWeek week;
  final DateTime weekMonday;

  const _PlanPreviewCard({required this.week, required this.weekMonday});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      label:
          'Preview of your week ${week.weekNumber}, locked. '
          'Endura Pro unlocks it.',
      excludeSemantics: true,
      child: Container(
        key: const Key('paywall-plan-preview'),
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(_kCardRadius),
          border: Border.all(color: c.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(PhosphorIconsRegular.lock, size: 16, color: c.goldAccent),
                const SizedBox(width: 6),
                Text(
                  'Your week ${week.weekNumber} is ready',
                  style: TextStyle(
                    color: c.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Built from your plan. Pro unlocks every workout from here to race day.',
              style: TextStyle(color: c.textSecondary, fontSize: 13),
            ),
            const SizedBox(height: 14),
            IgnorePointer(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 4, sigmaY: 4),
                child: Opacity(
                  opacity: 0.7,
                  child: MaterializedWeekStrip(
                    week: week,
                    weekMonday: weekMonday,
                    now: weekMonday.subtract(const Duration(days: 1)),
                    useMiles: UnitUtils.useMilesNotifier.value,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
