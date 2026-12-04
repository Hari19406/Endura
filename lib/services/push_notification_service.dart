// lib/services/push_notification_service.dart
//
// FCM device-token lifecycle for social pushes (new follower, reaction,
// comment — sent server-side by the `send-social-push` Edge Function).
//
//   • Login / app start: save the token only if notifications are ALREADY
//     allowed — never prompt here.
//   • After the user's first saved run: one explainer dialog, then the system
//     permission prompt (Android 13+ / iOS).
//   • Token rotation: onTokenRefresh re-saves it.
//   • Sign-out: the token is removed from the profile and deleted on-device so
//     the previous user's notifications stop reaching this phone.

import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/app_colors.dart';
import 'profile_service.dart';

class PushNotificationService {
  PushNotificationService._();
  static final PushNotificationService instance = PushNotificationService._();

  static const _promptShownKey = 'push_permission_prompt_shown';

  /// Settings → Notifications → "Social notifications". Off = this phone's
  /// token is removed from the profile, so the server sends nothing.
  static const socialEnabledKey = 'social_push_enabled';

  Future<bool> isSocialEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(socialEnabledKey) ?? true;
  }

  /// Whether the phone currently allows Endura's notifications.
  Future<bool> isPermitted() async {
    try {
      final s = await FirebaseMessaging.instance.getNotificationSettings();
      return _isAllowed(s.authorizationStatus);
    } catch (_) {
      return false;
    }
  }

  /// Turns social pushes on/off for this account on this phone.
  Future<void> setSocialEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(socialEnabledKey, enabled);
    try {
      if (enabled) {
        await syncTokenIfPermitted();
      } else {
        await ProfileService.instance.updateField('push_token', null);
      }
    } catch (e) {
      debugPrint('[Push] setSocialEnabled($enabled) failed: $e');
    }
  }

  StreamSubscription<String>? _refreshSub;

  bool _isAllowed(AuthorizationStatus s) =>
      s == AuthorizationStatus.authorized ||
      s == AuthorizationStatus.provisional;

  /// Saves the current token if notifications are already permitted, and
  /// keeps it fresh. Safe to call on every sign-in / app start.
  Future<void> syncTokenIfPermitted() async {
    final messaging = FirebaseMessaging.instance;
    _refreshSub ??= messaging.onTokenRefresh.listen((token) async {
      if (await isSocialEnabled()) {
        await ProfileService.instance.updateField('push_token', token);
      }
    }, onError: (Object e) => debugPrint('[Push] token refresh error: $e'));
    final settings = await messaging.getNotificationSettings();
    if (!_isAllowed(settings.authorizationStatus)) return;
    await _saveToken();
  }

  Future<void> _saveToken() async {
    // Switched off in Settings: never upload a token.
    if (!await isSocialEnabled()) return;
    final token = await FirebaseMessaging.instance.getToken();
    if (token != null) {
      await ProfileService.instance.updateField('push_token', token);
      debugPrint('[Push] token saved');
    }
  }

  /// Call after a run is saved. Shows the explainer + system prompt once per
  /// install; later runs are a no-op.
  Future<void> maybeAskAfterRun(BuildContext context) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_promptShownKey) ?? false) return;

    final messaging = FirebaseMessaging.instance;
    final current = await messaging.getNotificationSettings();
    if (current.authorizationStatus != AuthorizationStatus.notDetermined) {
      // Already decided (or pre-Android 13, where it's granted by default).
      await prefs.setBool(_promptShownKey, true);
      if (_isAllowed(current.authorizationStatus)) await _saveToken();
      return;
    }
    if (!context.mounted) return;

    await prefs.setBool(_promptShownKey, true);
    final wants = await showDialog<bool>(
      context: context,
      builder: (ctx) => _PushExplainerDialog(),
    );
    if (wants != true) return;

    final result = await messaging.requestPermission();
    if (_isAllowed(result.authorizationStatus)) await _saveToken();
  }

  /// Call BEFORE signing out (needs the session to update the profile).
  Future<void> clearOnSignOut() async {
    try {
      await ProfileService.instance.updateField('push_token', null);
      await FirebaseMessaging.instance.deleteToken();
    } catch (e) {
      debugPrint('[Push] clearOnSignOut failed: $e');
    }
  }
}

class _PushExplainerDialog extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return AlertDialog(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      title: Text(
        'Nice run! Stay in the loop?',
        style: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: c.textPrimary,
        ),
      ),
      content: Text(
        'Get notified when someone follows you, reacts to your run or leaves '
        'a comment.',
        style: TextStyle(fontSize: 14, color: c.textSecondary, height: 1.5),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text('Not now', style: TextStyle(color: c.textSecondary)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          style: TextButton.styleFrom(foregroundColor: c.textPrimary),
          child: const Text(
            'Turn on',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}
