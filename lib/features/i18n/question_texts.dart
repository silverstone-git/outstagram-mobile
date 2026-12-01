import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/net/api_client.dart';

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
  final out = <String, QuestionText>{};
  for (var i = 0; i < ids.length; i += 300) {
    final chunk = ids.sublist(i, i + 300 > ids.length ? ids.length : i + 300);
    final r = await ref
        .read(apiProvider)
        .post<Map<String, dynamic>>(
          '/i18n/questions',
          data: {'ids': chunk, 'lang': key.lang, 'fields': key.fields.split(',')},
        );
    for (final e in (r['questions'] as Map? ?? const {}).entries) {
      out['${e.key}'] = QuestionText.fromJson(Map<String, dynamic>.from(e.value as Map));
    }
  }
  return out;
});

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
