import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/net/api_client.dart';
import '../../core/net/api_error.dart';

/// One question's text in a language, from `POST /i18n/questions`. Fields the server has no current translation
/// for come back in English and aren't in [translated].
class QuestionText {
  const QuestionText({
    required this.lang,
    this.question,
    this.options = const [],
    this.explanation,
    this.hints = const [],
    this.translated = const {},
    this.aiTranslated = false,
    this.optionLabels = const [],
  });

  factory QuestionText.fromJson(Map<String, dynamic> j) {
    final f = Map<String, dynamic>.from(j['fields'] as Map? ?? const {});
    return QuestionText(
      lang: '${j['lang'] ?? 'en'}',
      question: f['question'] as String?,
      options: [for (final o in (f['options'] as List? ?? const [])) '$o'],
      explanation: f['explanation'] as String?,
      hints: [for (final h in (f['hints'] as List? ?? const [])) '$h'],
      translated: {for (final t in (j['translated'] as List? ?? const [])) '$t'},
      aiTranslated: j['ai_translated'] == true,
      optionLabels: [for (final l in (j['option_labels'] as List? ?? const [])) (l as num?)?.toInt() ?? 0],
    );
  }

  final String lang;
  final String? question;
  final List<String> options;
  final String? explanation;
  final List<String> hints;
  final Set<String> translated;

  /// A translation of an official paper: show the "AI-translated" badge.
  final bool aiTranslated;

  /// The label of each entry of [options] (clients shuffle options, so texts are matched by label).
  final List<int> optionLabels;

  bool isTranslated(String field) => translated.contains(field);

  /// Translated text of the option with [label], or null (not translated, or the lists don't line up).
  String? optionText(int label) {
    if (!isTranslated('options') || optionLabels.length != options.length) return null;
    final i = optionLabels.indexOf(label);
    return i < 0 ? null : options[i];
  }
}

/// Key for [questionTextsProvider]: question ids (in order), language, fields.
typedef QuestionTextsKey = ({String ids, String lang, String fields});

QuestionTextsKey questionTextsKey(
  Iterable<String> ids,
  String lang, {
  List<String> fields = const ['explanation', 'hints'],
}) => (ids: ids.where((i) => i.isNotEmpty).join(','), lang: lang, fields: fields.join(','));

/// Texts for many questions at once (chunks of 300, the server's limit). English needs no call.
final questionTextsProvider = FutureProvider.autoDispose.family<Map<String, QuestionText>, QuestionTextsKey>((
  ref,
  key,
) async {
  if (key.lang == 'en' || key.ids.isEmpty) return const {};
  final ids = key.ids.split(',');
  try {
    final raw = await fetchQuestionTexts(ref.read(apiProvider), ids, key.lang, key.fields.split(','));
    unawaited(QuestionTextStore.instance.merge(key.lang, raw));
    return {for (final e in raw.entries) e.key: QuestionText.fromJson(e.value)};
  } catch (e) {
    // Offline: whatever was fetched or saved with a pack before.
    if (!ApiException.from(e).isNetwork) rethrow;
    return QuestionTextStore.instance.get(key.lang, ids);
  }
});

/// `POST /i18n/questions` in chunks of 300 (the server's limit): raw JSON per question id.
Future<Map<String, Map<String, dynamic>>> fetchQuestionTexts(Api api, List<String> ids, String lang, List<String> fields) async {
  final out = <String, Map<String, dynamic>>{};
  for (var i = 0; i < ids.length; i += 300) {
    final chunk = ids.sublist(i, i + 300 > ids.length ? ids.length : i + 300);
    final r = await api.post<Map<String, dynamic>>(
      '/i18n/questions',
      data: {'ids': chunk, 'lang': lang, 'fields': fields},
    );
    for (final e in (r['questions'] as Map? ?? const {}).entries) {
      out['${e.key}'] = Map<String, dynamic>.from(e.value as Map);
    }
  }
  return out;
}

/// Translations kept on the phone, one file per language (`<documents>/question_texts/<lang>.json`, id -> the
/// server's JSON with fields merged across calls). Filled by every online fetch and by saving packs, read offline.
class QuestionTextStore {
  QuestionTextStore._();
  static final instance = QuestionTextStore._();
  static const _maxPerLang = 20000;

  final _mem = <String, Map<String, Map<String, dynamic>>>{};
  Future<void> _writing = Future.value();

  Future<File> _file(String lang) async {
    final d = Directory('${(await getApplicationDocumentsDirectory()).path}/question_texts');
    if (!d.existsSync()) d.createSync(recursive: true);
    return File('${d.path}/${lang.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}.json');
  }

  Future<Map<String, Map<String, dynamic>>> _load(String lang) async {
    final m = _mem[lang];
    if (m != null) return m;
    final out = <String, Map<String, dynamic>>{};
    try {
      final f = await _file(lang);
      if (f.existsSync()) {
        for (final e in (jsonDecode(await f.readAsString()) as Map).entries) {
          out['${e.key}'] = Map<String, dynamic>.from(e.value as Map);
        }
      }
    } catch (e) {
      debugPrint('unreadable question texts $lang: $e');
    }
    return _mem[lang] = out;
  }

  Future<Map<String, QuestionText>> get(String lang, Iterable<String> ids) async {
    final m = await _load(lang);
    return {
      for (final id in ids)
        if (m[id] != null) id: QuestionText.fromJson(m[id]!),
    };
  }

  /// Adds [raw] (from [fetchQuestionTexts]); a question's fields from earlier calls are kept.
  Future<void> merge(String lang, Map<String, Map<String, dynamic>> raw) async {
    if (raw.isEmpty) return;
    final m = await _load(lang);
    for (final e in raw.entries) {
      final old = m.remove(e.key); // re-inserted last: the newest survive trimming
      if (old == null) {
        m[e.key] = e.value;
        continue;
      }
      m[e.key] = {
        ...old,
        ...e.value,
        'fields': {...?old['fields'] as Map?, ...?e.value['fields'] as Map?},
        'translated': {...?old['translated'] as List?, ...?e.value['translated'] as List?}.toList(),
      };
    }
    if (m.length > _maxPerLang) m.keys.take(m.length - _maxPerLang).toList().forEach(m.remove);
    final json = jsonEncode(m);
    _writing = _writing.then((_) async => (await _file(lang)).writeAsString(json)).catchError((Object e) {
      debugPrint('question texts save $lang: $e');
      return File('');
    });
    await _writing;
  }

  /// Saves every field of [ids] in [lang] for offline use (packs, papers, attempts). Errors propagate.
  Future<void> prefetch(Api api, List<String> ids, String lang) async {
    ids = ids.where((i) => i.isNotEmpty).toList();
    if (lang == 'en' || ids.isEmpty) return;
    await merge(lang, await fetchQuestionTexts(api, ids, lang, const ['question', 'options', 'explanation', 'hints']));
  }
}

/// `POST /translations/report`: three different users reporting the same translation hide it until reviewed.
Future<bool> reportTranslation(Api api, String entityId, String lang, {String? field, String? note}) async {
  final r = await api.post<Map<String, dynamic>>(
    '/translations/report',
    data: {
      'entity_id': entityId,
      'lang': lang,
      'field': ?field,
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
    },
  );
  return r['reported'] == true;
}
