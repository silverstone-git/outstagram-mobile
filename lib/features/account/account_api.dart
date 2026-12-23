import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/net/json_cache.dart';
import '../../core/net/api_client.dart';

/// `GET /me`: the signed-in account, with its email and whether it's confirmed.
class Me {
  const Me({
    required this.userId,
    required this.username,
    required this.email,
    required this.emailVerified,
    this.verificationRequired = true,
    this.avatar,
    this.prefs = const {},
    this.social = true,
    this.socialOffReason,
    this.needsBirthDate = false,
  });

  factory Me.fromJson(Map<String, dynamic> j) => Me(
    userId: (j['user_id'] as num).toInt(),
    username: '${j['username']}',
    email: '${j['email'] ?? ''}',
    emailVerified: j['email_verified'] == true,
    verificationRequired: j['verification_required'] != false,
    avatar: j['avatar_url'] as String?,
    prefs: j['prefs'] is Map ? Map<String, dynamic>.from(j['prefs'] as Map) : const {},
    social: (j['social'] as Map?)?['enabled'] != false,
    socialOffReason: (j['social'] as Map?)?['reason'] as String?,
    needsBirthDate: j['needs_birth_date'] == true,
  );

  final int userId;
  final String username;
  final String email;
  final bool emailVerified;
  final String? avatar;

  /// Synced preferences (`lang`, `explain_lang`, `tutor_lang`, `theme`, ...): see features/i18n/prefs.dart.
  final Map<String, dynamic> prefs;

  /// Posts, follows, groups and leaderboards. Off for under-18 accounts (studying only) and, for school exams and
  /// new accounts, until the birth date is known ([socialOffReason]: `under_18` | `age_needed`).
  final bool social;
  final String? socialOffReason;

  /// Ask "When were you born?" (Google sign-ups, or the date the website used to pre-fill).
  final bool needsBirthDate;

  /// The server refuses posting / uploads / the tutor until the email is confirmed.
  final bool verificationRequired;

  /// Show the warning badge and banners.
  bool get needsVerification => verificationRequired && !emailVerified;
}

/// Re-fetched per signed-in user. Null while signed out.
final meProvider = FutureProvider<Me?>((ref) async {
  final uid = ref.watch(authControllerProvider.select((s) => s.value?.user.userId));
  if (uid == null) return null;
  // Offline, the last known profile: its prefs hold the exam/explanation languages (an offline exam fell back to
  // English: QA 2026-12-08).
  final raw = await JsonCache.fetchOrCached('/me:$uid', () => ref.read(apiProvider).get<Map<String, dynamic>>('/me'),
      onLate: ref.invalidateSelf);
  return Me.fromJson(Map<String, dynamic>.from(raw as Map));
});

/// Whether to show anything social. True until `GET /me` says otherwise (the server enforces it anyway).
final socialProvider = Provider<bool>((ref) => ref.watch(meProvider).value?.social ?? true);

/// Under 18: whether a parent was asked, and what they said (`none`, `pending`, `approved`, `expired`, ...).
typedef ParentConsent = ({String status, String? email});

/// Null when it isn't needed (18 or older) or can't be loaded.
final parentConsentProvider = FutureProvider.autoDispose<ParentConsent?>((ref) async {
  if (ref.watch(meProvider).value?.socialOffReason != 'under_18') return null;
  final r = await ref.read(apiProvider).get<Map<String, dynamic>>('/me/parent-consent');
  if (r['needed'] != true) return null;
  return (status: r['status'] as String? ?? 'none', email: r['parent_email'] as String?);
});

final accountApiProvider = Provider<AccountApi>((ref) => AccountApi(ref));

class AccountApi {
  AccountApi(this._ref);

  final Ref _ref;
  Api get _api => _ref.read(apiProvider);

  /// Emails a code to the account's current address.
  Future<void> sendVerifyCode() => _api.post<dynamic>('/me/email/verify/start');

  Future<Me> verify(String code) async {
    final me = Me.fromJson(await _api.post<Map<String, dynamic>>('/me/email/verify', data: {'code': code}));
    _ref.invalidate(meProvider);
    return me;
  }

  /// Answers [Me.needsBirthDate]. Once only: later changes go through support.
  Future<void> setBirthDate(DateTime date) async {
    await _api.put<dynamic>('/me/birth-date', data: {'date_of_birth': date.toIso8601String().substring(0, 10)});
    _ref.invalidate(meProvider);
  }

  /// Under 18: emails a parent the link to their page (outstagram-web /parent/).
  Future<void> askParent(String email) async {
    await _api.post<dynamic>('/me/parent-consent', data: {'parent_email': email.trim()});
    _ref.invalidate(parentConsentProvider);
  }

  /// Emails a code to the new address (409 if another account has it).
  Future<void> sendChangeCode(String email) =>
      _api.post<dynamic>('/me/email/change/start', data: {'email': email.trim().toLowerCase()});

  Future<Me> changeEmail(String email, String code) async {
    final me = Me.fromJson(
      await _api.post<Map<String, dynamic>>(
        '/me/email/change',
        data: {'email': email.trim().toLowerCase(), 'code': code},
      ),
    );
    _ref.invalidate(meProvider);
    return me;
  }
}
