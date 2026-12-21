/// Shapes of the AI tutor endpoints (`docs/api.md`, outstagram-web `examApi.ts`).
library;

import 'package:outstagram/core/l10n/tr.dart';

/// Server timestamps are naive UTC unless they carry `Z` / an offset.
DateTime? parseServerTime(Object? v) {
  if (v is! String || v.isEmpty) return null;
  final hasZone = v.endsWith('Z') || RegExp(r'[+-]\d\d:?\d\d$').hasMatch(v);
  return DateTime.tryParse(hasZone ? v : '${v}Z')?.toLocal();
}

Map<String, dynamic> _map(Object? o) => o is Map ? Map<String, dynamic>.from(o) : const {};

class Citation {
  const Citation({this.n, this.doc, this.section});

  factory Citation.fromJson(Map<String, dynamic> j) =>
      Citation(n: (j['n'] as num?)?.toInt(), doc: j['doc'] as String?, section: j['section'] as String?);

  final int? n;
  final String? doc;
  final String? section;

  /// "Book › Section". Headings come from the books' LaTeX sources, so trailing `\` row breaks are dropped
  /// (inline `$…$` is left for MathText).
  String get title {
    String tidy(String? s) => (s ?? '').replaceAll(RegExp(r'(\s*\\+)+\s*$'), '').trim();
    final d = tidy(doc), sec = tidy(section);
    return sec.isEmpty ? d : '$d › $sec';
  }
}

/// Citations that share a title (several passages of one section) as one line: ("9, 13–16", title), in order of
/// first appearance. Numbers stay the ones the answer cites; runs of 3+ consecutive numbers collapse to "a–b".
List<(String, String)> groupCitations(List<Citation> cs) {
  final order = <String>[];
  final nums = <String, List<int>>{};
  for (final (j, c) in cs.indexed) {
    final t = c.title;
    if (!nums.containsKey(t)) order.add(t);
    (nums[t] ??= []).add(c.n ?? j + 1);
  }
  String label(List<int> ns) {
    final s = ns.toSet().toList()..sort();
    final parts = <String>[];
    for (var i = 0; i < s.length;) {
      var k = i;
      while (k + 1 < s.length && s[k + 1] == s[k] + 1) {
        k++;
      }
      parts.add(k - i >= 2 ? '${s[i]}–${s[k]}' : [for (var x = i; x <= k; x++) '${s[x]}'].join(', '));
      i = k + 1;
    }
    return parts.join(', ');
  }
  return [for (final t in order) (label(nums[t]!), t)];
}

List<Citation> _citations(Object? v) =>
    v is List ? [for (final c in v) if (c is Map) Citation.fromJson(_map(c))] : const [];

class ChatMessage {
  ChatMessage({required this.role, required this.content, this.citations = const [], DateTime? sentAt, this.id, this.model})
    : sentAt = sentAt ?? DateTime.now();

  factory ChatMessage.fromJson(Map<String, dynamic> j) => ChatMessage(
    id: (j['id'] as num?)?.toInt(),
    role: '${j['role'] ?? 'assistant'}',
    content: '${j['content'] ?? ''}',
    citations: _citations(j['citations']),
    sentAt: parseServerTime(j['datetime_sent']),
  );

  /// Server id (null while streaming); saved equations point at it.
  int? id;

  /// What answered when it wasn't the default model ("Gemini Flash", "Your key · gpt-…").
  String? model;
  final String role;
  String content;
  List<Citation> citations;
  final DateTime sentAt;

  bool get isUser => role == 'user';
}

class Quota {
  const Quota({
    required this.limit,
    required this.used,
    required this.remaining,
    this.resetsAt,
    this.plan,
    this.unlimited = false,
    this.byok = false,
  });

  factory Quota.fromJson(Map<String, dynamic> j) {
    final unlimited = j['unlimited'] == true || (j.containsKey('limit') && j['limit'] == null);
    return Quota(
      limit: (j['limit'] as num?)?.toInt() ?? 0,
      used: (j['used'] as num?)?.toInt() ?? 0,
      remaining: (j['remaining'] as num?)?.toInt() ?? 0,
      resetsAt: parseServerTime(j['resets_at']),
      plan: j['plan'] as String?,
      unlimited: unlimited,
      byok: j['byok'] == true,
    );
  }

  final int limit; // 0 when [unlimited]
  final int used;
  final int remaining;
  final DateTime? resetsAt;
  final String? plan;
  final bool unlimited; // Contributor

  /// The separate cap of prompts answered with the student's own API key.
  final bool byok;

  bool get isOut => !unlimited && remaining <= 0;
  bool get isPro => plan == 'pro' || plan == 'contributor';

  /// The plan that would lift this limit (paywall highlight), or null on the top plan.
  String? get upgradeTo => switch (plan) { 'contributor' => null, 'pro' => 'contributor', _ => 'pro' };

  /// "7/10 AI prompts left this hour · Pro" or "Unlimited AI prompts · Contributor".
  String get pill {
    if (unlimited) return tr('Unlimited AI prompts · Contributor');
    final tag = plan == 'pro' ? ' · Pro' : '';
    return '$remaining/$limit AI prompts left this hour$tag${isOut ? '.$resetHint' : ''}';
  }

  /// " Next prompt in ~12 min." or "" (mirrors the web).
  String get resetHint {
    final r = resetsAt;
    if (r == null) return '';
    final mins = (r.difference(DateTime.now()).inSeconds / 60).ceil().clamp(1, 1 << 20);
    return tr(' Next prompt in ~{mins} min.', {'mins': mins});
  }
}

class Skill {
  const Skill({required this.skill, required this.title});

  factory Skill.fromJson(Map<String, dynamic> j) =>
      Skill(skill: '${j['skill']}', title: '${j['title'] ?? j['skill']}');

  final String skill;
  final String title;
}

/// The tutor's book chips: the chosen books first, then books of the same subject (same first word of the
/// skill id: physics -> physics-senior-secondary, upsc-polity -> upsc-economy), and only with [all] the rest.
/// Before this every KB book was listed, so a physics chat offered "Accountancy Senior Secondary" (QA 12-18).
({List<Skill> shown, int hidden}) relatedSkills(List<Skill> skills, List<String> chosen, {bool all = false}) {
  String stem(String s) => s.split('-').first;
  final stems = chosen.map(stem).toSet();
  final first = [for (final s in skills) if (chosen.contains(s.skill)) s];
  final near = [for (final s in skills) if (!chosen.contains(s.skill) && stems.contains(stem(s.skill))) s];
  final rest = [for (final s in skills) if (!chosen.contains(s.skill) && !stems.contains(stem(s.skill))) s];
  if (all || stems.isEmpty) return (shown: [...first, ...near, ...rest], hidden: 0);
  return (shown: [...first, ...near], hidden: rest.length);
}

class SkillList {
  const SkillList(this.skills, this.defaultSkill, {this.defaults = const []});
  final List<Skill> skills;
  final String defaultSkill;

  /// The server's skills for the question's topic (GET /ai/skills?topic=); empty from older servers.
  final List<String> defaults;

  /// What the tutor searches when the student picks nothing: the server's defaults, else the name guess.
  List<String> pick(String? topic) => defaults.isNotEmpty ? defaults : [guess(topic)];

  /// The skill whose name appears in the question's topic, else the default (same rule as the web).
  String guess(String? topic) {
    final t = (topic ?? '').toLowerCase();
    for (final s in skills) {
      if (t.contains(s.skill.replaceAll('-', ' '))) return s.skill;
    }
    return defaultSkill;
  }
}

class ChatThread {
  const ChatThread({
    required this.attemptId,
    required this.questionId,
    required this.examTitle,
    required this.question,
    this.topic,
    required this.messages,
    required this.bytes,
    this.lastAt,
    required this.lastPreview,
    this.pending = false,
  });

  factory ChatThread.fromJson(Map<String, dynamic> j) => ChatThread(
    attemptId: '${j['attempt_id']}',
    questionId: '${j['question_id']}',
    examTitle: '${j['exam_title'] ?? ''}',
    question: '${j['question'] ?? ''}',
    topic: j['topic'] as String?,
    messages: (j['messages'] as num?)?.toInt() ?? 0,
    bytes: (j['bytes'] as num?)?.toInt() ?? 0,
    lastAt: parseServerTime(j['last_at']),
    lastPreview: '${j['last_preview'] ?? ''}',
    pending: j['pending'] == true,
  );

  final String attemptId;
  final String questionId;
  final String examTitle;
  final String question;
  final String? topic;
  final int messages;
  final int bytes;
  final DateTime? lastAt;
  final String lastPreview;

  /// The student's last question is still being answered (it carries on after they leave the chat).
  final bool pending;
}

class ThreadUsage {
  const ThreadUsage({required this.threads, required this.bytes, required this.maxThreads, required this.maxBytes, required this.plan});

  factory ThreadUsage.fromJson(Map<String, dynamic> j) => ThreadUsage(
    threads: (j['threads'] as num?)?.toInt() ?? 0,
    bytes: (j['bytes'] as num?)?.toInt() ?? 0,
    maxThreads: (j['max_threads'] as num?)?.toInt() ?? 10,
    maxBytes: (j['max_bytes'] as num?)?.toInt() ?? 100000,
    plan: '${j['plan'] ?? 'free'}',
  );

  final int threads;
  final int bytes;
  final int maxThreads;
  final int maxBytes;
  final String plan;

  double get fill {
    final a = maxThreads > 0 ? threads / maxThreads : 0.0;
    final b = maxBytes > 0 ? bytes / maxBytes : 0.0;
    return (a > b ? a : b).clamp(0.0, 1.0);
  }
}

class ThreadList {
  const ThreadList(this.threads, this.usage);
  final List<ChatThread> threads;
  final ThreadUsage usage;
}

class FavoriteEquation {
  const FavoriteEquation({
    required this.id,
    required this.latex,
    required this.display,
    this.skill,
    this.context,
    this.attemptId,
    this.questionId,
    this.messageId,
    this.postId,
    this.source,
  });

  factory FavoriteEquation.fromJson(Map<String, dynamic> j) => FavoriteEquation(
    id: (j['id'] as num).toInt(),
    latex: '${j['latex']}',
    display: j['display'] == true,
    skill: j['skill'] as String?,
    context: j['context'] as String?,
    attemptId: j['attempt_id'] as String?,
    questionId: j['question_id'] as String?,
    messageId: (j['message_id'] as num?)?.toInt(),
    postId: j['post_id'] as String?,
    source: j['source'] as String?,
  );

  final int id;
  final String latex;
  final bool display;
  final String? skill;
  final String? context;
  final String? attemptId;
  final String? questionId;

  /// Where it was saved: a tutor reply ([messageId]), the question / an option / the explanation of an
  /// exam review, or a post ([postId]). Old favourites have no source; with an attempt they're tutor ones.
  final int? messageId;
  final String? postId;
  final String? source;

  String get from => switch (source) {
    'tutor' => tr('AI tutor'),
    'explanation' => tr('Explanation'),
    'question' => tr('Question'),
    'option' => tr('Answer option'),
    'post' => tr('Post'),
    _ => attemptId != null ? tr('AI tutor') : '',
  };
}

/// One event of `POST /exam-attempts/{id}/chat/stream`.
sealed class TutorEvent {
  const TutorEvent();
}

class TutorStatus extends TutorEvent {
  const TutorStatus(this.text);
  final String text;
}

class TutorMeta extends TutorEvent {
  const TutorMeta(this.citations, {this.model});
  final List<Citation> citations;
  final String? model;
}

/// A drawing tool failed ("couldn't draw that"); the text answer still comes.
class TutorNotice extends TutorEvent {
  const TutorNotice(this.text);
  final String text;
}

class TutorDelta extends TutorEvent {
  const TutorDelta(this.text);
  final String text;
}

class TutorDone extends TutorEvent {
  const TutorDone(this.message, this.quota, {this.model});
  final ChatMessage message;
  final Quota? quota;
  final String? model;
}

/// Maps a decoded SSE event to a [TutorEvent]. `error` events throw [TutorStreamError].
TutorEvent? tutorEventFrom(String event, Map<String, dynamic> data) => switch (event) {
  'status' => TutorStatus('${data['text'] ?? ''}'),
  'meta' => TutorMeta(_citations(data['citations']), model: data['model'] as String?),
  'delta' => TutorDelta('${data['text'] ?? ''}'),
  'notice' => TutorNotice('${data['text'] ?? ''}'),
  'done' => TutorDone(
    ChatMessage.fromJson(_map(data['message'])),
    data['quota'] is Map ? Quota.fromJson(_map(data['quota'])) : null,
    model: data['model'] as String?,
  ),
  'error' => throw TutorStreamError(
    data['status'] == 502
        ? ('${data['detail'] ?? ''}'.startsWith('Your API provider')
            ? tr('{p0}. Your prompt was not counted.', {'p0': data['detail']})
            : tr('The AI tutor is unavailable right now. Your prompt was not counted.'))
        : '${data['detail'] ?? 'Something went wrong'}',
  ),
  _ => null,
};

class TutorStreamError implements Exception {
  const TutorStreamError(this.message);
  final String message;
  @override
  String toString() => message;
}
