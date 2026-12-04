// lib/services/push_router.dart
//
// Where a social push leads (payload from the `send-social-push` Edge
// Function: data.type + optional data.run_id, data.actor_id):
//   • reaction / comment → that run's Activity detail
//   • follow / follow_accept → the athlete's profile
//   • follow_request → Notifications (to confirm or decline)
// Handles taps from the background, a cold start from a tap, and shows an
// in-app banner for pushes that arrive while the app is open.

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';

import '../screens/athlete_profile_screen.dart';
import '../screens/notifications_screen.dart';
import '../screens/open_own_run.dart';
import 'notifications_service.dart';

/// App-wide handles so a push can navigate from anywhere.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();
final GlobalKey<ScaffoldMessengerState> appMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

class PushRouter {
  PushRouter._();

  static bool _listening = false;

  /// Call once the app's widget tree is up.
  static Future<void> start() async {
    if (_listening) return;
    _listening = true;
    try {
      FirebaseMessaging.onMessage.listen(_showBanner);
      FirebaseMessaging.onMessageOpenedApp.listen(open);
      // Cold start: the app was launched by tapping a notification.
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) {
        // Let the first screen settle before pushing on top of it.
        await Future<void>.delayed(const Duration(milliseconds: 600));
        open(initial);
      }
    } catch (e) {
      debugPrint('[PushRouter] start failed: $e');
    }
  }

  /// Opens the screen a push points at.
  static Future<void> open(RemoteMessage message) => openData(message.data);

  @visibleForTesting
  static Future<void> openData(Map<String, dynamic> data) async {
    final nav = appNavigatorKey.currentState;
    final ctx = appNavigatorKey.currentContext;
    if (nav == null || ctx == null) return;
    final type = data['type'] as String?;
    final runId = int.tryParse('${data['run_id'] ?? ''}');
    final actorId = data['actor_id'] as String?;
    switch (type) {
      case 'reaction' || 'comment' when runId != null:
        await openOwnRunByCloudId(
          ctx,
          runId,
          navigator: nav,
          messenger: appMessengerKey.currentState,
        );
      case 'follow' || 'follow_accept' when actorId != null:
        nav.push(
          MaterialPageRoute(
            builder: (_) => AthleteProfileScreen(athleteId: actorId),
          ),
        );
      default:
        nav.push(
          MaterialPageRoute(builder: (_) => const NotificationsScreen()),
        );
    }
  }

  /// Foreground push: a banner with View, and the bell badges refresh.
  static void _showBanner(RemoteMessage message) {
    NotificationsService.instance.seenTick.value++;
    final title = message.notification?.title;
    final body = message.notification?.body;
    final text = [title, body].whereType<String>().where((s) => s.isNotEmpty);
    if (text.isEmpty) return;
    appMessengerKey.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text.join(' · '), maxLines: 2),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 5),
          action: SnackBarAction(label: 'View', onPressed: () => open(message)),
        ),
      );
  }
}
