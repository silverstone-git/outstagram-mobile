import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/auth/study_only.dart';
import '../../core/net/json_cache.dart';
import '../../core/net/api_client.dart';
import '../account/account_api.dart';

/// A language from `GET /languages` (registry: outstagram-server lib/languages.py). Plan: docs/i18n.md.
class Language {
  const Language({required this.code, required this.name, required this.native, this.disclaimer = const {}});

  factory Language.fromJson(Map<String, dynamic> j) => Language(
    code: '${j['code']}',
    name: '${j['name'] ?? j['code']}',
    native: '${j['native'] ?? j['name'] ?? j['code']}',
    disclaimer: {
      for (final e in (j['disclaimer'] as Map? ?? const {}).entries) '${e.key}': '${e.value}',
    },
  );

  final String code;
  final String name;
  final String native;

  /// Texts for the "AI-translated" badge and its sheet, in this language: badge, title, body, show_original, report.
  final Map<String, String> disclaimer;

  /// Short label for chips: "EN", "Hinglish".
  String get short => code == 'en' ? 'EN' : nativeShort;

  /// The native name without its explanation: "Hinglish (Hindi in English letters)" -> "Hinglish".
  String get nativeShort => native.split(' (').first;
}

const english = Language(
  code: 'en',
  name: 'English',
  native: 'English',
  disclaimer: {
    'badge': 'AI-translated',
    'title': 'Translated by AI',
    'body':
        'This text was translated by AI from the official English paper. Some meaning, terms or numbers can get '
        'lost in translation. The English original is what counts in the exam.',
    'show_original': 'Show original',
    'report': 'Report translation',
  },
);

/// Enabled languages, English first. Falls back to English only when offline.
final languagesProvider = FutureProvider<List<Language>>((ref) async {
  try {
    // Kept for offline: without it the exam language button read "EN" for a Hinglish exam (QA 2026-12-09).
    final j = Map<String, dynamic>.from(
        await JsonCache.fetchOrCached('/languages', () => ref.read(apiProvider).get<Map<String, dynamic>>('/languages'))
            as Map);
    final list = [
      for (final l in (j['languages'] as List? ?? const [])) Language.fromJson(Map<String, dynamic>.from(l as Map)),
    ];
    return list.isEmpty ? const [english] : list;
  } catch (_) {
    return const [english];
  }
});

Language languageOf(List<Language>? all, String code) =>
    (all ?? const [english]).firstWhere((l) => l.code == code, orElse: () => english);

/// Where a language applies; each can have its own default, else the main `lang` is used.
enum LangSurface {
  exam('exam_lang'),
  explain('explain_lang'),
  tutor('tutor_lang'),
  ui('ui_lang');

  const LangSurface(this.key);
  final String key;
}

/// The signed-in user's synced preferences (`GET /me` → `prefs`, `PATCH /me/preferences`). Languages, the theme
/// and the reminder time live on the server so the web and other phones get them too.
final prefsProvider = NotifierProvider<PrefsController, Map<String, dynamic>>(PrefsController.new);

/// Profile → Exams → "Show hints during exams" (synced `exam_hints`, off by default).
final examHintsProvider = Provider<bool>((ref) => ref.watch(prefsProvider)['exam_hints'] == true);

class PrefsController extends Notifier<Map<String, dynamic>> {
  @override
  Map<String, dynamic> build() {
    final me = ref.watch(meProvider).value;
    final guest = ref.watch(studyOnlyProvider); // no account: kept on this phone
    final p = Map<String, dynamic>.from(
      me?.prefs ?? (guest ? ref.read(studyOnlyProvider.notifier).prefs : const {}),
    );
    final theme = p['theme'];
    if (theme is String && ThemeMode.values.any((m) => m.name == theme)) {
      // the server's theme wins on sign-in / on another device's change
      Future.microtask(() => ref.read(themeModeProvider.notifier).apply(ThemeMode.values.byName(theme)));
    }
    return p;
  }

  String get lang => '${state['lang'] ?? 'en'}';

  String langFor(LangSurface s) => '${state[s.key] ?? state['lang'] ?? 'en'}';

  /// Saves one or more preferences (null removes a key: back to the main language / default). Optimistic.
  Future<void> save(Map<String, dynamic> patch) async {
    final before = state;
    state = {...state, ...patch}..removeWhere((_, v) => v == null);
    if (ref.read(meProvider).value == null) {
      // signed out: local only
      if (StudyOnly.active) await ref.read(studyOnlyProvider.notifier).savePrefs(state);
      return;
    }
    try {
      final r = await ref.read(apiProvider).patch<Map<String, dynamic>>('/me/preferences', data: patch);
      state = Map<String, dynamic>.from(r['prefs'] as Map? ?? state);
      // The exam can open or close social features while the age is unknown; onboarding ends with the age question.
      if (patch.containsKey('exam_track') || patch.containsKey('onboarded')) ref.invalidate(meProvider);
    } catch (_) {
      state = before;
      rethrow;
    }
  }
}
