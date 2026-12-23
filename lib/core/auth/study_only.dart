import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Age, kept on this phone only (user decision 2026-12-23): an under-18 gets no account and we store nothing about
/// them (DPDP Act 2023, Section 9). They answer "When were you born?" here, the answer never leaves the phone, and
/// the app switches to studying without an account (`/study`), which only fetches content. The same rules as the
/// website's lib/age.ts.
bool isAdult(DateTime dob, [DateTime? now]) => ageAtLeast(18, dob, now);

bool ageAtLeast(int years, DateTime dob, [DateTime? now]) {
  final n = now ?? DateTime.now();
  final before = n.month < dob.month || (n.month == dob.month && n.day < dob.day);
  return n.year - dob.year - (before ? 1 : 0) >= years;
}

/// True while this phone studies without an account. Loaded together with the session (AuthController.build).
final studyOnlyProvider = NotifierProvider<StudyOnly, bool>(StudyOnly.new);

class StudyOnly extends Notifier<bool> {
  static const _dob = 'study_only_dob'; // the switch opens by itself on their 18th birthday
  static const _prefs = 'study_only_prefs';
  static const _known = 'signed_in_before'; // someone signed in here: don't ask again before Google / a code

  /// Finished exams of this mode; never uploaded (see PendingAttempts).
  static const attemptsKey = 'study_only_attempts_v1';

  /// The same as the provider, for code without a ref (stores, menus).
  static bool active = false;

  /// Active and 13 or older: the outside AI apps (ask_other_ai.dart) don't take anyone younger.
  static bool teen = false;

  /// Language, exam and theme picked in this mode.
  Map<String, dynamic> prefs = {};

  /// The birth date an adult just gave, for the request that may create their account. Memory only.
  DateTime? adultDob;

  @override
  bool build() => active;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    final dob = DateTime.tryParse(p.getString(_dob) ?? '');
    if (dob == null) return _set(false);
    if (isAdult(dob)) return leave();
    try {
      prefs = jsonDecode(p.getString(_prefs) ?? '{}') as Map<String, dynamic>;
    } catch (_) {}
    _set(true, dob);
  }

  void _set(bool on, [DateTime? dob]) {
    active = on;
    teen = on && dob != null && ageAtLeast(13, dob);
    state = on;
  }

  Future<void> enter(DateTime dob) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_dob, dob.toIso8601String().substring(0, 10));
    await p.remove(_known);
    adultDob = null;
    _set(true, dob);
  }

  Future<void> savePrefs(Map<String, dynamic> next) async {
    prefs = next;
    await (await SharedPreferences.getInstance()).setString(_prefs, jsonEncode(next));
  }

  /// Someone else uses this phone now, or they turned 18: forget the birth date and everything saved with it.
  Future<void> leave() async {
    final p = await SharedPreferences.getInstance();
    if (p.containsKey(_dob)) await p.remove('exam_session_v1'); // their unfinished exam
    for (final k in [_dob, _prefs, attemptsKey]) {
      await p.remove(k);
    }
    prefs = {};
    _set(false);
  }

  /// Ask before a sign-in that could make a new account?
  Future<bool> mustAskAge() async =>
      adultDob == null && (await SharedPreferences.getInstance()).getBool(_known) != true;

  Future<void> signedIn() async {
    adultDob = null;
    if (active) await leave();
    await (await SharedPreferences.getInstance()).setBool(_known, true);
  }
}
