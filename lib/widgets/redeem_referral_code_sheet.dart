// lib/widgets/redeem_referral_code_sheet.dart
//
// Compact sheet for entering a friend's referral code, opened from onboarding
// and the Invite Friends screen. The server decides everything; this only sends
// the code and shows the answer.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/referral_models.dart';
import '../services/referral_service.dart';
import '../theme/app_colors.dart';
import 'tappable.dart';
import 'glass_surface.dart';

/// Opens the sheet. Returns true once a code has been redeemed; the caller shows
/// the confirmation, because the sheet is gone by then.
Future<bool> showRedeemReferralCodeSheet(
  BuildContext context, {
  ReferralService? service,
}) async {
  HapticFeedback.selectionClick();
  final redeemed = await showGlassBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _RedeemSheet(service: service ?? ReferralService.instance),
  );
  return redeemed ?? false;
}

class _RedeemSheet extends StatefulWidget {
  final ReferralService service;

  const _RedeemSheet({required this.service});

  @override
  State<_RedeemSheet> createState() => _RedeemSheetState();
}

class _RedeemSheetState extends State<_RedeemSheet> {
  final _controller = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
  }

  void _onChanged() => setState(() => _error = null);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _canSubmit => !_busy && _controller.text.trim().isNotEmpty;

  Future<void> _submit() async {
    if (!_canSubmit) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await widget.service.redeem(_controller.text);
    if (!mounted) return;
    if (result.ok) {
      HapticFeedback.lightImpact();
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      _busy = false;
      _error = referralFailureMessage(result.reason);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final error = _error;
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 18,
        bottom: MediaQuery.of(context).viewInsets.bottom + 18,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Have a referral code?',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Enter the code your friend sent you to get free Endura Pro.',
            style: TextStyle(fontSize: 13, color: c.textSecondary),
          ),
          const SizedBox(height: 12),
          Semantics(
            label: 'Referral code',
            child: TextField(
              key: const Key('referral-code-field'),
              controller: _controller,
              autofocus: true,
              enabled: !_busy,
              maxLength: 12,
              maxLines: 1,
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: TextCapitalization.characters,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              cursorColor: c.accent,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.5,
                color: c.textPrimary,
              ),
              decoration: InputDecoration(
                isDense: true,
                counterText: '',
                hintText: 'END-K7X92P',
                hintStyle: TextStyle(
                  fontSize: 16,
                  letterSpacing: 1.5,
                  color: c.textFaint,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(
                    color: error == null ? c.border : c.danger,
                  ),
                ),
                disabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: c.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(
                    color: error == null ? c.accent : c.danger,
                  ),
                ),
              ),
            ),
          ),
          if (error != null) ...[
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: Text(
                error,
                key: const Key('referral-code-error'),
                style: TextStyle(fontSize: 12, color: c.danger),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: _busy ? null : () => Navigator.pop(context, false),
                child: Text('Cancel', style: TextStyle(color: c.textSecondary)),
              ),
              const SizedBox(width: 4),
              Opacity(
                opacity: _canSubmit || _busy ? 1 : 0.4,
                child: Tappable(
                  key: const Key('referral-code-apply'),
                  onTap: _canSubmit ? _submit : null,
                  semanticLabel: _busy ? 'Applying' : 'Apply',
                  borderRadius: BorderRadius.circular(28),
                  padding: EdgeInsets.zero,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    gradient: c.heroGradient,
                    borderRadius: BorderRadius.circular(28),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    child: _busy
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: c.onAccent,
                            ),
                          )
                        : Text(
                            'Apply',
                            style: TextStyle(
                              color: c.onAccent,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
