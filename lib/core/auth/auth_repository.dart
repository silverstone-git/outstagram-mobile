import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';

import '../config/env.dart';
import '../net/api_error.dart';
import 'google_auth.dart';
import 'session.dart';
import 'package:outstagram/core/l10n/tr.dart';

/// Sign-in calls. Uses a bare Dio (no auth interceptor) so refreshing can never recurse.
class AuthRepository {
  AuthRepository(this._dio);

  final Dio _dio;

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  /// `date_of_birth`: only for a new account (the server refuses to create one for under-18s or without it).
  static Map<String, dynamic> _withDob(DateTime? dob, Map<String, dynamic> body) => {
    ...body,
    'date_of_birth': ?dob?.toIso8601String().substring(0, 10),
  };

  Future<Session> _session(Future<Response<dynamic>> req) =>
      _call(() async => Session.fromAuthResponse((await req).data as Map<String, dynamic>));

  Future<Session> login(String username, String password) => _session(
    _dio.post(
      '/login',
      data: {'username': username, 'password': password},
      options: Options(contentType: Headers.formUrlEncodedContentType),
    ),
  );

  Future<void> register({
    required String fullname,
    required String username,
    required String email,
    required String password,
    required DateTime dateOfBirth,
    String? bio,
  }) => _call(
    () => _dio.post(
      '/register',
      data: {
        'fullname': fullname,
        'username': username,
        'email': email,
        'password': password,
        'bio': bio ?? '',
        'date_of_birth': dateOfBirth.toIso8601String().substring(0, 10),
      },
    ),
  );

  /// Native: Google ID token -> POST /auth/google.
  Future<Session> googleNative([DateTime? dob]) async {
    final idToken = await GoogleAuth.idToken();
    return _session(_dio.post('/auth/google', data: _withDob(dob, {'id_token': idToken, 'nonce': GoogleAuth.rawNonce})));
  }

  /// Fallback: the web's Supabase PKCE flow in a Custom Tab, back via `<scheme>://auth-callback`.
  /// Needs that callback URL in the Supabase project's Auth redirect allow-list.
  Future<Session> googleBrowser([DateTime? dob]) async {
    final providers = await _call(() => _dio.get('/auth/providers'));
    final supabaseUrl = (providers.data as Map)['supabase_url'] as String?;
    if (supabaseUrl == null) throw ApiException(tr('Google sign-in is not available right now'));

    final verifier = randomUrlSafe(32);
    final challenge = base64Url.encode(sha256.convert(utf8.encode(verifier)).bytes).replaceAll('=', '');
    final callback = '${Env.authScheme}://auth-callback';
    final url = Uri.parse('$supabaseUrl/auth/v1/authorize').replace(
      queryParameters: {
        'provider': 'google',
        'redirect_to': callback,
        'code_challenge': challenge,
        'code_challenge_method': 's256',
      },
    );

    final String result;
    try {
      result = await FlutterWebAuth2.authenticate(url: url.toString(), callbackUrlScheme: Env.authScheme);
    } on PlatformException catch (e) {
      if (e.code == 'CANCELED') throw const SignInCancelled();
      rethrow;
    }
    final back = Uri.parse(result);
    final params = {...back.queryParameters, ...Uri.splitQueryString(back.fragment)};
    final error = params['error_description'] ?? params['error'];
    if (error != null) throw ApiException(error);
    final code = params['code'];
    if (code == null) throw ApiException(tr('Sign-in did not complete, please try again'));
    return _session(_dio.post('/auth/supabase', data: _withDob(dob, {'auth_code': code, 'code_verifier': verifier})));
  }

  // --- emailed 6-digit codes (outsie asks Supabase to send and check them) ---

  /// `{enabled, code_length}`; older servers don't have it.
  Future<int> emailCodeLength() async {
    try {
      final r = await _dio.get('/auth/email/config');
      return ((r.data as Map)['code_length'] as num?)?.toInt() ?? 6;
    } catch (_) {
      return 6;
    }
  }

  Future<void> emailStart(String email) => _call(() => _dio.post('/auth/email/start', data: {'email': email}));

  /// Signs in (or creates an account for a new address). `created` is true for a new account.
  Future<(Session, bool)> emailVerify(String email, String code, [DateTime? dob]) => _call(() async {
    final d =
        (await _dio.post('/auth/email/verify', data: _withDob(dob, {'email': email, 'code': code}))).data
            as Map<String, dynamic>;
    return (Session.fromAuthResponse(d), d['created'] == true);
  });

  /// Magic link from the code email (`…/signin/?h=<token hash>`, opened here via App Links).
  Future<EmailLinkResult> emailLink(String tokenHash, [DateTime? dob]) => _call(() async {
    final d =
        (await _dio.post('/auth/email/link', data: _withDob(dob, {'token_hash': tokenHash}))).data
            as Map<String, dynamic>;
    return EmailLinkResult(
      session: d['access_token'] != null ? Session.fromAuthResponse(d) : null,
      resetToken: d['next'] == 'password' ? d['reset_token'] as String? : null,
      changedEmail: d['changed_email'] as String?,
    );
  });

  /// After a forgot-password link: sets the new password, signs other devices out, returns this session.
  Future<Session> resetPasswordWithLink(String resetToken, String newPassword) => _session(
    _dio.post('/auth/password/reset-link', data: {'reset_token': resetToken, 'new_password': newPassword}),
  );

  Future<void> forgotPassword(String email) => _call(() => _dio.post('/auth/password/forgot', data: {'email': email}));

  /// Sets the new password, signs every other device out, and returns a session for this one.
  Future<Session> resetPassword(String email, String code, String newPassword) =>
      _session(_dio.post('/auth/password/reset', data: {'email': email, 'code': code, 'new_password': newPassword}));

  Future<Session> refresh(String refreshToken) =>
      _session(_dio.post('/auth/refresh', data: {'refresh_token': refreshToken}));

  Future<void> logout(String refreshToken) async {
    try {
      await _dio.post('/auth/logout', data: {'refresh_token': refreshToken});
    } catch (_) {
      // Best effort: the local sign-out happens regardless.
    }
  }
}

/// What a magic link did: signed in ([session]; after a forgot-password email also a [resetToken] for
/// the new password), or changed an account's email to [changedEmail] (no session).
class EmailLinkResult {
  const EmailLinkResult({this.session, this.resetToken, this.changedEmail});

  final Session? session;
  final String? resetToken;
  final String? changedEmail;
}
