/// Sign up with an already-registered email must route to sign in: Supabase
/// returns a fake success whose user has no identities.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:run_app/screens/auth_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

AuthResponse _response({List<Map<String, dynamic>>? identities}) =>
    AuthResponse.fromJson({
      'id': '11111111-2222-3333-4444-555555555555',
      'aud': 'authenticated',
      'email': 'runner@example.com',
      'app_metadata': <String, dynamic>{},
      'user_metadata': <String, dynamic>{},
      'created_at': '2026-10-25T00:00:00Z',
      'identities': ?identities,
    });

void main() {
  test('empty identities = existing account', () {
    expect(isExistingAccountSignUp(_response(identities: [])), isTrue);
  });

  test('a real new account has an identity', () {
    final r = _response(
      identities: [
        {
          'id': 'id-1',
          'identity_id': 'identity-1',
          'user_id': '11111111-2222-3333-4444-555555555555',
          'identity_data': {'email': 'runner@example.com'},
          'provider': 'email',
          'created_at': '2026-10-25T00:00:00Z',
          'last_sign_in_at': '2026-10-25T00:00:00Z',
          'updated_at': '2026-10-25T00:00:00Z',
        },
      ],
    );
    expect(isExistingAccountSignUp(r), isFalse);
  });

  test('no identities field at all is not treated as existing', () {
    expect(isExistingAccountSignUp(_response()), isFalse);
  });
}
