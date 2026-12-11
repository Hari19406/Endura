// lib/screens/auth_screen.dart

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:url_launcher/url_launcher.dart';
import '../utils/legal_links.dart';
import '../services/analytics_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Shown when Sign up is used with an email that already has an account.
const existingAccountMessage =
    'An account with this email already exists. Sign in instead, or use '
    'Continue with Google if you signed up with Google.';

/// True when a sign-up "succeeded" only on paper: with email confirmation
/// on, Supabase returns a fake user with an empty identities list for an
/// already-registered email (no error, no email sent). A real new account
/// always has one identity.
bool isExistingAccountSignUp(AuthResponse response) {
  final identities = response.user?.identities;
  return identities != null && identities.isEmpty;
}

/// What a sign-in / sign-up error looks like to the person. Known server
/// messages get plain wording, a lost connection says so, and anything else
/// becomes a generic line (the raw text is only logged).
String friendlyAuthError(String message, {required bool signUp}) {
  final m = message.toLowerCase();
  if (message.contains('Invalid login')) return 'Wrong email or password.';
  if (message.contains('Email not confirmed')) {
    return 'Please confirm your email before signing in.';
  }
  if (message.contains('already registered') ||
      message.contains('already been registered')) {
    return existingAccountMessage;
  }
  if (message.contains('Password should be')) {
    return 'Password must be at least 8 characters.';
  }
  if (m.contains('rate limit') || m.contains('too many requests')) {
    return 'Too many attempts. Please wait a few minutes and try again.';
  }
  if (m.contains('socketexception') ||
      m.contains('failed host lookup') ||
      m.contains('clientexception') ||
      m.contains('timed out') ||
      m.contains('network') ||
      m.contains('connection')) {
    return 'No connection. Check your internet and try again.';
  }
  debugPrint('[Auth] unmapped error: $message');
  return signUp
      ? "Couldn't create your account. Try again."
      : "Couldn't sign you in. Try again.";
}

class AuthScreen extends StatefulWidget {
  final VoidCallback onAuthenticated;

  const AuthScreen({super.key, required this.onAuthenticated});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  bool _isSignUp = true; // default to sign-up to match reference
  bool _isLoading = false;
  bool _obscurePassword = true;
  String? _errorMessage;
  bool _submitLocked = false;

  /// The Google flow is the one running (so only its button spins).
  bool _googleLoading = false;

  /// Show "Resend confirmation email" under the error.
  bool _showResend = false;
  int _resendIn = 0;
  Timer? _resendTimer;

  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  // ── Legal URLs (shared with Settings and the paywall) ──────────────────
  static const _termsUrl = kTermsOfServiceUrl;
  static const _privacyUrl = kPrivacyPolicyUrl;

  // ── Theme tokens ──────────────────────────────────────────────────────────
  static const _bg = Color(0xFF000000);
  static const _fieldFill = Color(0xFF1A1A1A);
  // Field outlines are 3:1+ against the black page so the boxes are visible.
  static const _fieldBorder = Color(0xFF707070);
  static const _divider = Color(0xFF2A2A2A);
  static const _fieldFocused = Color(0xFFFFFFFF);
  // 4.5:1+ on both black and the field fill.
  static const _hintColor = Color(0xFF8F8F8F);
  static const _subtleText = Color(0xFF9A9A9A);
  static const _errorRed = Color(0xFFFF6B6B);
  static const _errorBg = Color(0xFF2A1414);
  static const _errorBorder = Color(0xFF4A2020);

  @override
  void dispose() {
    _resendTimer?.cancel();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  // ── Auth actions ───────────────────────────────────────────────

  Future<void> _submit() async {
    if (_submitLocked) return;
    if (!_formKey.currentState!.validate()) return;
    _submitLocked = true;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _showResend = false;
    });

    try {
      if (_isSignUp) {
        final response = await Supabase.instance.client.auth.signUp(
          email: _emailController.text.trim(),
          password: _passwordController.text,
          emailRedirectTo: 'com.hari.endura://auth-callback',
        );

        // With email confirmation on, Supabase answers a sign-up for an
        // already-registered email with a fake success (no error, no email
        // sent) whose user has NO identities. Send them to sign in instead.
        if (isExistingAccountSignUp(response)) {
          if (mounted) {
            setState(() {
              _isSignUp = false;
              _errorMessage = existingAccountMessage;
            });
          }
          return;
        }

        await Analytics.signup('email');
        TextInput.finishAutofillContext();
        if (mounted) _showEmailConfirmationDialog();
      } else {
        await Supabase.instance.client.auth.signInWithPassword(
          email: _emailController.text.trim(),
          password: _passwordController.text,
        );
        await Analytics.login('email');
        TextInput.finishAutofillContext();
        if (mounted) widget.onAuthenticated();
      }
    } on AuthException catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = friendlyAuthError(e.message, signUp: _isSignUp);
          _showResend = e.message.contains('Email not confirmed');
          if (e.message.contains('already registered') ||
              e.message.contains('already been registered')) {
            _isSignUp = false;
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _errorMessage =
              'No connection. Check your internet and try again.',
        );
      }
    } finally {
      _submitLocked = false;
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// Saves the Google first name. There is no `last_name` column (writing one
  /// made this upsert fail every time). The display name is left to the
  /// server's `profiles_default_display_name` trigger, which fills it from
  /// the Google full name only when it's empty, so a name the athlete chose
  /// is never overwritten.
  Future<void> _saveNameToProfile({
    required String userId,
    required String firstName,
  }) async {
    try {
      await Supabase.instance.client.from('profiles').upsert({
        'id': userId,
        'first_name': firstName,
      });
    } catch (e) {
      // Non-fatal: auth succeeded; the trigger still names the profile.
      debugPrint('[Auth] save Google name failed: $e');
    }
  }

  bool _validEmail(String v) =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v.trim());

  void _snack(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _forgotPassword() async {
    final email = _emailController.text.trim();
    if (!_validEmail(email)) {
      setState(() => _errorMessage = 'Enter your email above first.');
      return;
    }
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _showResend = false;
    });
    try {
      await Supabase.instance.client.auth.resetPasswordForEmail(
        email,
        redirectTo: 'com.hari.endura://reset-password',
      );
      if (mounted) {
        _snack("If $email has an account, we've sent a reset link.");
      }
    } on AuthException catch (e) {
      if (!mounted) return;
      final friendly = friendlyAuthError(e.message, signUp: false);
      // Only a lost connection or a rate limit is worth telling; anything
      // else gets the same line as success, so it never reveals accounts.
      if (friendly.startsWith('No connection') ||
          friendly.startsWith('Too many')) {
        setState(() => _errorMessage = friendly);
      } else {
        _snack("If $email has an account, we've sent a reset link.");
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _errorMessage =
              'No connection. Check your internet and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// Sends the sign-up confirmation email again (30 s between sends).
  Future<void> _resendConfirmation() async {
    final email = _emailController.text.trim();
    if (_resendIn > 0 || !_validEmail(email)) {
      if (!_validEmail(email)) {
        setState(() => _errorMessage = 'Enter your email above first.');
      }
      return;
    }
    try {
      await Supabase.instance.client.auth.resend(
        type: OtpType.signup,
        email: email,
        emailRedirectTo: 'com.hari.endura://auth-callback',
      );
      if (!mounted) return;
      _snack('We sent another confirmation email to $email.');
      setState(() => _resendIn = 30);
      _resendTimer?.cancel();
      _resendTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted || _resendIn <= 1) {
          t.cancel();
          if (mounted) setState(() => _resendIn = 0);
        } else {
          setState(() => _resendIn--);
        }
      });
    } on AuthException catch (e) {
      if (mounted) {
        setState(
          () => _errorMessage = friendlyAuthError(e.message, signUp: true),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _errorMessage =
              'No connection. Check your internet and try again.',
        );
      }
    }
  }

  void _showEmailConfirmationDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1A),
        title: const Text(
          'Check your email',
          style: TextStyle(color: Colors.white),
        ),
        content: Text(
          'We sent a confirmation link to ${_emailController.text.trim()}. '
          'Click it to activate your account, then sign in.',
          style: const TextStyle(color: _subtleText),
        ),
        actions: [
          TextButton(
            key: const Key('resend-confirmation'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => _resendConfirmation(),
            child: const Text(
              'Resend email',
              style: TextStyle(color: _subtleText),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () {
              Navigator.pop(context);
              setState(() => _isSignUp = false);
            },
            child: const Text(
              'OK, take me to sign in',
              style: TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _signInWithGoogle() async {
    if (_submitLocked) return;
    _submitLocked = true;
    setState(() {
      _isLoading = true;
      _googleLoading = true;
      _errorMessage = null;
      _showResend = false;
    });

    try {
      const webClientId = String.fromEnvironment('GOOGLE_WEB_CLIENT_ID');

      final GoogleSignIn googleSignIn = GoogleSignIn(
        serverClientId: webClientId,
      );
      await googleSignIn
          .signOut(); // clear cached account so picker always shows
      final googleUser = await googleSignIn.signIn();

      if (googleUser == null) {
        _submitLocked = false;
        if (mounted) {
          setState(() {
            _isLoading = false;
            _googleLoading = false;
          });
        }
        return;
      }

      final googleAuth = await googleUser.authentication;
      final accessToken = googleAuth.accessToken;
      final idToken = googleAuth.idToken;

      if (idToken == null) {
        _submitLocked = false;
        if (mounted) {
          setState(() {
            _isLoading = false;
            _googleLoading = false;
            _errorMessage = 'Google sign in failed. Try again.';
          });
        }
        return;
      }

      final response = await Supabase.instance.client.auth.signInWithIdToken(
        provider: OAuthProvider.google,
        idToken: idToken,
        accessToken: accessToken,
      );

      // Save name from Google profile to profiles table (best-effort).
      final userId = response.user?.id;
      final displayName = googleUser.displayName ?? '';
      if (userId != null && displayName.isNotEmpty) {
        final parts = displayName.trim().split(RegExp(r'\s+'));
        final first = parts.isNotEmpty ? parts.first : '';
        await _saveNameToProfile(userId: userId, firstName: first);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('first_name', first);
      }

      _submitLocked = false;
      await Analytics.signup('google');
      if (mounted) widget.onAuthenticated();
    } on AuthException catch (e) {
      _submitLocked = false;
      if (mounted) {
        setState(() {
          _isLoading = false;
          _googleLoading = false;
          _errorMessage = friendlyAuthError(e.message, signUp: _isSignUp);
        });
      }
    } catch (e) {
      _submitLocked = false;
      if (mounted) {
        setState(() {
          _isLoading = false;
          _googleLoading = false;
          _errorMessage = 'Google sign in failed. Try again.';
        });
      }
    }
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  // ── Build ──────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
          // Lets password managers fill and offer to save the pair.
          child: AutofillGroup(
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 32),

                  Semantics(
                    header: true,
                    child: Text(
                      _isSignUp ? 'Create your account' : 'Welcome back',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    _isSignUp
                        ? 'Save your plan and runs in one place.'
                        : 'Sign in to access your training history.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 13,
                      color: _subtleText,
                      height: 1.4,
                    ),
                  ),

                  const SizedBox(height: 32),

                  // Google button — full width
                  SizedBox(
                    height: 52,
                    child: OutlinedButton(
                      key: const Key('google-button'),
                      onPressed: _isLoading ? null : _signInWithGoogle,
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: _fieldBorder),
                        backgroundColor: _fieldFill,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: _googleLoading
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                ExcludeSemantics(
                                  child: Image.asset(
                                    'assets/google_logo.png',
                                    width: 20,
                                    height: 20,
                                    fit: BoxFit.contain,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                const Flexible(
                                  child: Text(
                                    'Continue with Google',
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),

                  const SizedBox(height: 20),

                  // OR divider
                  Row(
                    children: [
                      const Expanded(child: Divider(color: _divider)),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          'Or',
                          style: TextStyle(fontSize: 13, color: _hintColor),
                        ),
                      ),
                      const Expanded(child: Divider(color: _divider)),
                    ],
                  ),

                  const SizedBox(height: 20),

                  // Email — label and field read as one item.
                  MergeSemantics(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _label('Email'),
                        const SizedBox(height: 8),
                        TextFormField(
                          key: const Key('auth-email'),
                          controller: _emailController,
                          keyboardType: TextInputType.emailAddress,
                          autocorrect: false,
                          autofillHints: const [AutofillHints.email],
                          textInputAction: TextInputAction.next,
                          style: const TextStyle(color: Colors.white),
                          decoration: _inputDecoration('you@example.com'),
                          validator: (v) {
                            if (v == null || v.isEmpty) {
                              return 'Email is required';
                            }
                            if (!_validEmail(v)) return 'Enter a valid email';
                            return null;
                          },
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),

                  // Password
                  _label('Password'),
                  const SizedBox(height: 8),
                  Semantics(
                    container: true,
                    label: 'Password',
                    child: TextFormField(
                      key: const Key('auth-password'),
                      controller: _passwordController,
                      obscureText: _obscurePassword,
                      autofillHints: [
                        _isSignUp
                            ? AutofillHints.newPassword
                            : AutofillHints.password,
                      ],
                      textInputAction: TextInputAction.done,
                      onFieldSubmitted: (_) => _submit(),
                      style: const TextStyle(color: Colors.white),
                      decoration:
                          _inputDecoration(
                            _isSignUp ? 'Enter your password' : '••••••••',
                          ).copyWith(
                            suffixIcon: IconButton(
                              key: const Key('toggle-password'),
                              tooltip: _obscurePassword
                                  ? 'Show password'
                                  : 'Hide password',
                              icon: Icon(
                                _obscurePassword
                                    ? PhosphorIconsRegular.eyeSlash
                                    : PhosphorIconsRegular.eye,
                                color: _hintColor,
                                size: 20,
                              ),
                              onPressed: () => setState(
                                () => _obscurePassword = !_obscurePassword,
                              ),
                            ),
                          ),
                      validator: (v) {
                        if (v == null || v.isEmpty) {
                          return 'Password is required';
                        }
                        if (_isSignUp && v.length < 8) {
                          return 'Password must be at least 8 characters';
                        }
                        return null;
                      },
                    ),
                  ),

                  // Helper / forgot password row
                  if (_isSignUp) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Must be at least 8 characters.',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey.shade500,
                      ),
                    ),
                  ] else ...[
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        key: const Key('forgot-password'),
                        onPressed: _isLoading ? null : _forgotPassword,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        child: const Text(
                          'Forgot password?',
                          style: TextStyle(fontSize: 13, color: _subtleText),
                        ),
                      ),
                    ),
                  ],

                  // Error banner (read out when it appears)
                  if (_errorMessage != null) ...[
                    const SizedBox(height: 16),
                    Semantics(
                      liveRegion: true,
                      child: Container(
                        key: const Key('auth-error'),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _errorBg,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: _errorBorder),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const ExcludeSemantics(
                              child: Icon(
                                PhosphorIconsRegular.warningCircle,
                                color: _errorRed,
                                size: 18,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _errorMessage!,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: _errorRed,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_showResend)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          key: const Key('resend-from-error'),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: _resendIn > 0 ? null : _resendConfirmation,
                          child: Text(
                            _resendIn > 0
                                ? 'Resend email in ${_resendIn}s'
                                : 'Resend confirmation email',
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                      ),
                  ],

                  const SizedBox(height: 28),

                  // Primary button — white with black text
                  SizedBox(
                    height: 52,
                    child: ElevatedButton(
                      key: const Key('auth-submit'),
                      onPressed: _isLoading ? null : _submit,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        disabledBackgroundColor: Colors.grey.shade700,
                        disabledForegroundColor: Colors.grey.shade400,
                      ),
                      child: _isLoading && !_googleLoading
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.black,
                              ),
                            )
                          : Text(
                              _isSignUp ? 'Sign Up' : 'Sign In',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                    ),
                  ),

                  const SizedBox(height: 12),

                  // Toggle sign in / sign up — wraps at large text sizes.
                  Center(
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          _isSignUp
                              ? 'Already have an account?'
                              : "Don't have an account?",
                          style: const TextStyle(
                            fontSize: 14,
                            color: _subtleText,
                          ),
                        ),
                        TextButton(
                          key: const Key('auth-toggle'),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          onPressed: () => setState(() {
                            _isSignUp = !_isSignUp;
                            _errorMessage = null;
                            _showResend = false;
                          }),
                          child: Text(
                            _isSignUp ? 'Log in' : 'Sign up',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 8),

                  // Terms + Privacy
                  Center(
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text(
                          'By continuing, you agree to our',
                          style: TextStyle(
                            fontSize: 12,
                            color: _hintColor,
                            height: 1.5,
                          ),
                        ),
                        _linkButton('Terms of Service', _termsUrl),
                        const Text(
                          'and',
                          style: TextStyle(fontSize: 12, color: _hintColor),
                        ),
                        _linkButton('Privacy Policy', _privacyUrl),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── Helpers ────────────────────────────────────────────────────

  Widget _linkButton(String text, String url) => Semantics(
    link: true,
    child: TextButton(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 6),
      ),
      onPressed: () => _openUrl(url),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          color: _subtleText,
          decoration: TextDecoration.underline,
        ),
      ),
    ),
  );

  Widget _label(String text) => Text(
    text,
    style: const TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: Colors.white,
    ),
  );

  InputDecoration _inputDecoration(String hint) => InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(color: _hintColor, fontSize: 14),
    filled: true,
    fillColor: _fieldFill,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: _fieldBorder),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: _fieldBorder),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: _fieldFocused, width: 1.5),
    ),
    errorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: _errorRed),
    ),
    focusedErrorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: _errorRed),
    ),
    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
  );
}
