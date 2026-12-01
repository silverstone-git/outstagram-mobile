// App text in the user's language (languages plan Phase 3: docs/i18n.md). The English text is the key:
// tr('Save'), tr('{n} answered', {'n': n}). Translations are pre-made into assets/i18n/<code>.json by
// tool/l10n_translate (outstagram-server forge/translate/ui.py); a missing key shows English.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/account/account_api.dart';
import '../../features/i18n/languages.dart';

/// Languages with a bundled assets/i18n/<code>.json (keep in step with the server registry).
const uiLanguages = ['en', 'hi-Latn', 'hi', 'ml', 'ta', 'te', 'bn', 'es', 'fr', 'zh-Hans'];

Map<String, String> _strings = const {};
String _lang = 'en';
final _arg = RegExp(r'\{(\w+)\}');

/// The language the app text is in now.
String get currentUiLang => _lang;

/// The `intl` locale for dates and weekday names in the app's language (Hinglish: English).
String? get intlLocale => switch (_lang) {
  'hi-Latn' || 'en' => null, // intl's built-in default (English), no locale data to load
  'zh-Hans' => 'zh',
  _ => _lang,
};

/// Wide letter spacing for small-caps style labels, only where the script has separate letters: in Devanagari,
/// Tamil, Bengali... it breaks up conjuncts, and Chinese has no letters to space.
double spacing(double v) => latinUi ? v : 0;

/// The app text is in a Latin-script language (other scripts run wider or need different typography).
bool get latinUi => const {'en', 'hi-Latn', 'es', 'fr'}.contains(_lang);

/// [en] in the app's language, with `{name}` placeholders filled from [args].
String tr(String en, [Map<String, Object?> args = const {}]) {
  final s = _strings[en] ?? en;
  if (args.isEmpty) return s;
  return s.replaceAllMapped(_arg, (m) => args.containsKey(m[1]) ? '${args[m[1]]}' : m[0]!);
}

/// Material/Cupertino locale for a language code: Hinglish has no framework strings, so it uses English there.
Locale materialLocale(String code) => switch (code) {
  'zh-Hans' => const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
  'hi-Latn' || 'en' => const Locale('en'),
  _ => Locale(code),
};

const supportedMaterialLocales = [
  Locale('en'),
  Locale('hi'),
  Locale('ml'),
  Locale('ta'),
  Locale('te'),
  Locale('bn'),
  Locale('es'),
  Locale('fr'),
  Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
];

const _cacheKey = 'ui_lang';

Future<void> _load(String code) async {
  if (code == 'en' || !uiLanguages.contains(code)) {
    _strings = const {};
    _lang = 'en';
    return;
  }
  try {
    final raw = await rootBundle.loadString('assets/i18n/$code.json');
    _strings = Map<String, String>.from(jsonDecode(raw) as Map);
    _lang = code;
  } catch (e) {
    debugPrint('ui strings $code: $e');
    _strings = const {};
    _lang = 'en';
  }
}

/// Before runApp: the last app language used on this phone, so the first frame is already in it.
Future<void> initUiLang() async {
  final sp = await SharedPreferences.getInstance();
  await _load(sp.getString(_cacheKey) ?? 'en');
}

/// The app's language. Follows the synced preferences (ui_lang, else lang) when signed in; [set] picks one
/// directly (onboarding, before sign-in). Watching it rebuilds the app when it changes.
final uiLangProvider = NotifierProvider<UiLangController, String>(UiLangController.new);

class UiLangController extends Notifier<String> {
  @override
  String build() {
    final prefs = ref.watch(prefsProvider);
    final signedIn = ref.watch(meProvider).value != null;
    if (signedIn && prefs['lang'] == null && prefs['ui_lang'] == null && _lang != 'en') {
      // picked on the first-run screen before signing in: save it to the account
      Future.microtask(() => ref.read(prefsProvider.notifier).save({'lang': _lang}).catchError((_) {}));
      return _lang;
    }
    final synced = (prefs['ui_lang'] ?? prefs['lang']) as String?;
    if (synced != null && synced != _lang && uiLanguages.contains(synced)) {
      Future.microtask(() => set(synced));
    }
    return _lang;
  }

  Future<void> set(String code) async {
    await _load(code);
    (await SharedPreferences.getInstance()).setString(_cacheKey, _lang);
    state = _lang;
  }
}
