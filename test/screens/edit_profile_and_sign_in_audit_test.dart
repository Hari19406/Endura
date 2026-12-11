/// Edit Profile and Sign-in audit fixes: honest privacy copy, required name,
/// discard prompt, counters, labels, large text, friendly auth errors,
/// autofill hints and accessible controls.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/models/athlete_profile.dart';
import 'package:run_app/screens/auth_screen.dart';
import 'package:run_app/screens/edit_athlete_profile_screen.dart';
import 'package:run_app/theme/app_colors.dart';

const _me = AthleteProfile(
  id: 'me',
  displayName: 'Hari',
  bio: 'Runner',
  isPublic: false,
);

Widget _app(Widget home, {double textScale = 1}) => MaterialApp(
  theme: ThemeData(extensions: const [AppColors.dark]),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: home,
);

void _phone(WidgetTester t) {
  t.view.physicalSize = const Size(375, 1800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

/// Opens [EditAthleteProfileScreen] on top of a host so back can be tested.
Future<void> _openEdit(WidgetTester t, {double textScale = 1}) async {
  _phone(t);
  await t.pumpWidget(
    _app(
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const EditAthleteProfileScreen(profile: _me),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
      textScale: textScale,
    ),
  );
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
}

void main() {
  group('AthleteProfile.withFields', () {
    test('null clears a value (copyWith keeps it)', () {
      const p = AthleteProfile(
        id: 'a',
        displayName: 'A',
        bio: 'hi',
        avatarUrl: 'u',
      );
      final cleared = p.withFields(
        displayName: 'A',
        avatarUrl: null,
        bio: null,
        city: null,
        country: null,
        isPublic: true,
      );
      expect(cleared.bio, isNull);
      expect(cleared.avatarUrl, isNull);
      expect(p.copyWith(bio: null).bio, 'hi');
    });
  });

  group('Edit Profile', () {
    testWidgets('privacy text matches what private really does', (t) async {
      await _openEdit(t);
      expect(
        find.textContaining('Everyone still sees your name, photo and bio'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('going-public-note')), findsNothing);
      await t.tap(find.byType(Switch));
      await t.pumpAndSettle();
      expect(
        find.text('Anyone can see your runs, stats and gear.'),
        findsOneWidget,
      );
      expect(
        find.text('Going public accepts any pending follow requests.'),
        findsOneWidget,
      );
    });

    testWidgets('a blank name is not saved and says why', (t) async {
      await _openEdit(t);
      await t.enterText(find.byType(TextField).first, '   ');
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(
        find.text('Enter a name so runners can find you.'),
        findsOneWidget,
      );
      expect(find.text('Edit Profile'), findsOneWidget); // still here
    });

    testWidgets('leaving with changes asks first; unchanged just leaves', (
      t,
    ) async {
      await _openEdit(t);
      await t.enterText(find.byType(TextField).at(1), 'New bio');
      await t.pump();
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await t.tap(find.text('Keep editing'));
      await t.pumpAndSettle();
      expect(find.text('Edit Profile'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('discard-profile-changes')));
      await t.pumpAndSettle();
      expect(find.text('Edit Profile'), findsNothing);

      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('Discard changes?'), findsNothing);
    });

    testWidgets('a counter appears near the limit only', (t) async {
      await _openEdit(t);
      expect(find.textContaining('/160'), findsNothing);
      await t.enterText(find.byType(TextField).at(1), 'x' * 140);
      await t.pump();
      expect(find.text('140/160'), findsOneWidget);
    });

    testWidgets('fields and the photo have accessible names', (t) async {
      final handle = t.ensureSemantics();
      await _openEdit(t);
      expect(find.bySemanticsLabel('Change profile photo'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('DISPLAY NAME')), findsOneWidget);
      handle.dispose();
    });

    for (final scale in [1.5, 2.0]) {
      testWidgets('no overflow at ${scale}x text', (t) async {
        await _openEdit(t, textScale: scale);
        expect(t.takeException(), isNull);
      });
    }
  });

  group('friendlyAuthError', () {
    test('known, network and unknown messages', () {
      expect(
        friendlyAuthError('Invalid login credentials', signUp: false),
        'Wrong email or password.',
      );
      expect(
        friendlyAuthError('SocketException: Failed host lookup', signUp: false),
        startsWith('No connection'),
      );
      expect(
        friendlyAuthError('{"code":500,"x":"boom"}', signUp: false),
        "Couldn't sign you in. Try again.",
      );
      expect(
        friendlyAuthError('weird', signUp: true),
        "Couldn't create your account. Try again.",
      );
    });
  });

  group('Sign-in', () {
    Future<void> openAuth(WidgetTester t, {double textScale = 1}) async {
      _phone(t);
      await t.pumpWidget(
        _app(AuthScreen(onAuthenticated: () {}), textScale: textScale),
      );
      await t.pumpAndSettle();
    }

    testWidgets('copy, toggle, autofill hints and labelled controls', (
      t,
    ) async {
      await openAuth(t);
      expect(find.text('Create your account'), findsOneWidget);
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(find.text('you@example.com'), findsOneWidget);

      List<String>? hints(String key) => t
          .widget<EditableText>(
            find.descendant(
              of: find.byKey(Key(key)),
              matching: find.byType(EditableText),
            ),
          )
          .autofillHints
          ?.toList();
      expect(hints('auth-email'), [AutofillHints.email]);
      expect(hints('auth-password'), [AutofillHints.newPassword]);

      expect(find.byTooltip('Show password'), findsOneWidget);
      await t.tap(find.byKey(const Key('toggle-password')));
      await t.pump();
      expect(find.byTooltip('Hide password'), findsOneWidget);

      await t.tap(find.byKey(const Key('auth-toggle')));
      await t.pumpAndSettle();
      expect(find.text('Welcome back'), findsOneWidget);
      expect(hints('auth-password'), [AutofillHints.password]);
      expect(find.byKey(const Key('forgot-password')), findsOneWidget);
    });

    testWidgets('forgot password needs a valid email first', (t) async {
      await openAuth(t);
      await t.tap(find.byKey(const Key('auth-toggle')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('forgot-password')));
      await t.pumpAndSettle();
      expect(find.text('Enter your email above first.'), findsOneWidget);
    });

    testWidgets('links and toggle meet the 48 px target', (t) async {
      await openAuth(t);
      for (final f in [
        find.byKey(const Key('auth-toggle')),
        find.widgetWithText(TextButton, 'Terms of Service'),
        find.widgetWithText(TextButton, 'Privacy Policy'),
      ]) {
        expect(t.getSize(f).height, greaterThanOrEqualTo(48));
      }
    });

    testWidgets('labels are tied to the email field', (t) async {
      final handle = t.ensureSemantics();
      await openAuth(t);
      expect(find.bySemanticsLabel(RegExp('Email')), findsWidgets);
      expect(find.bySemanticsLabel('Password'), findsWidgets);
      handle.dispose();
    });

    for (final scale in [1.5, 2.0]) {
      testWidgets('no overflow at ${scale}x text', (t) async {
        await openAuth(t, textScale: scale);
        expect(t.takeException(), isNull);
        await t.tap(find.byKey(const Key('auth-toggle')));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      });
    }
  });
}
