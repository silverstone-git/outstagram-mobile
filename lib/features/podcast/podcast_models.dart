// Mistake Podcast (docs/podcast.md): the server's recap script and how it becomes chapters of audio.
//
// The server (POST /me/podcasts/weekly) sends a script of segments: intro, one per topic (with one part per
// question), outro. The phone turns each chapter into one WAV, so the lock screen's previous/next jump by topic
// (§5c). Music cues come from assets/podcast/cues.json; speech starts over the music's fade at `speech_at_s`.

/// One segment of the script (§2 shape).
class PodcastSegment {
  PodcastSegment({required this.kind, required this.text, this.topic, this.parts = const []});

  final String kind; // intro | topic | outro
  final String text;
  final String? topic;
  final List<PodcastPart> parts;

  factory PodcastSegment.fromJson(Map<String, dynamic> j) => PodcastSegment(
    kind: '${j['kind'] ?? 'topic'}',
    text: '${j['text'] ?? ''}',
    topic: j['topic'] as String?,
    parts: [
      for (final p in (j['parts'] as List? ?? const [])) PodcastPart.fromJson(Map<String, dynamic>.from(p as Map)),
    ],
  );
}

class PodcastPart {
  PodcastPart({required this.text, this.questionId, this.kind = 'question', this.show});

  final String kind;
  final String text; // spoken (maths in words); only for TTS
  final String? questionId;
  final QuestionShow? show; // what the screen shows (original Markdown + LaTeX); null on older scripts

  factory PodcastPart.fromJson(Map<String, dynamic> j) => PodcastPart(
    kind: '${j['kind'] ?? 'question'}',
    text: '${j['text'] ?? ''}',
    questionId: j['question_id'] as String?,
    show: j['show'] is Map ? QuestionShow.fromJson(Map<String, dynamic>.from(j['show'] as Map)) : null,
  );
}

/// A question as the read-along shows it (server `show_part`): rendered with MathText, never spoken.
class QuestionShow {
  QuestionShow(this.raw);
  final Map<String, dynamic> raw;

  factory QuestionShow.fromJson(Map<String, dynamic> j) => QuestionShow(j);

  int get n => (raw['n'] as num?)?.toInt() ?? 0;
  bool get isNat => '${raw['qtype'] ?? ''}'.toUpperCase() == 'NAT';
  String get stem => '${raw['stem'] ?? ''}';
  List<String> get picked => [for (final t in raw['picked'] as List? ?? const []) '$t'];
  String? get pickedValue => raw['picked_value']?.toString();
  List<String> get right => [for (final t in raw['right'] as List? ?? const []) '$t'];
  String? get misconception => raw['misconception'] as String?;
  String get explanation => '${raw['explanation'] ?? ''}';
  List<({String name, String latex})> get equations => [
    for (final e in raw['equations'] as List? ?? const [])
      if (e is Map && '${e['latex'] ?? ''}'.isNotEmpty) (name: '${e['name'] ?? ''}', latex: '${e['latex']}'),
  ];
}

/// One block of a chapter's read-along: a spoken line (intro, topic, outro) or a question with its [show] data.
class ReadItem {
  const ReadItem(this.text, {this.show});
  final String text;
  final QuestionShow? show;

  Map<String, dynamic> toJson() => {'text': text, if (show != null) 'show': show!.raw};

  /// Manifests before 2026-12-19 stored plain strings.
  static ReadItem fromJson(Object? j) => j is Map
      ? ReadItem(
          '${j['text'] ?? ''}',
          show: j['show'] is Map ? QuestionShow.fromJson(Map<String, dynamic>.from(j['show'] as Map)) : null,
        )
      : ReadItem('${j ?? ''}');
}

class PodcastScript {
  PodcastScript({
    required this.title,
    required this.lang,
    required this.voiceLocale,
    required this.segments,
    this.estSeconds = 0,
    this.questions = 0,
  });

  final String title;
  final String lang;
  final String voiceLocale; // en-IN, hi-IN, ...
  final List<PodcastSegment> segments;
  final int estSeconds;
  final int questions;

  factory PodcastScript.fromJson(Map<String, dynamic> j) => PodcastScript(
    title: '${j['title'] ?? 'Weekly recap'}',
    lang: '${j['lang'] ?? 'en'}',
    voiceLocale: '${j['voice_locale'] ?? 'en-IN'}',
    estSeconds: (j['est_seconds'] as num?)?.toInt() ?? 0,
    questions: (j['questions'] as num?)?.toInt() ?? 0,
    segments: [
      for (final s in (j['segments'] as List? ?? const []))
        PodcastSegment.fromJson(Map<String, dynamic>.from(s as Map)),
    ],
  );
}

/// A row from /me/podcasts (with the script when fetched by id or built).
class PodcastInfo {
  PodcastInfo({required this.id, required this.status, this.weekStart, this.script, this.raw = const {}});

  final String id;
  final String status;
  final String? weekStart;
  final PodcastScript? script;
  final Map<String, dynamic> raw;

  /// Contributor: the server can rewrite this script with deeper explanations (PodcastApi.upgrade).
  bool get canUpgrade => raw['can_upgrade'] == true;

  factory PodcastInfo.fromJson(Map<String, dynamic> j) => PodcastInfo(
    id: '${j['id']}',
    status: '${j['status'] ?? 'ready'}',
    weekStart: j['week_start'] as String?,
    script: j['script'] is Map ? PodcastScript.fromJson(Map<String, dynamic>.from(j['script'] as Map)) : null,
    raw: j,
  );
}

// --- the chapter plan (pure; rendered by podcast_builder.dart) ---------------------------------------------------

sealed class PlanStep {
  const PlanStep();
}

/// A music cue. With [underNext], the next speech starts at the cue's `speech_at_s`, over its fade.
class MusicStep extends PlanStep {
  const MusicStep(this.cue, {this.underNext = false});
  final String cue;
  final bool underNext;
}

class SpeechStep extends PlanStep {
  const SpeechStep(this.text);
  final String text;
}

class PauseStep extends PlanStep {
  const PauseStep(this.ms);
  final int ms;
}

class ChapterPlan {
  ChapterPlan({required this.title, required this.steps, required this.readAlong});

  final String title;
  final List<PlanStep> steps;
  final List<ReadItem> readAlong; // what the screen shows while this chapter plays
}

/// Google TTS hangs over 4000 chars (podcast-p0.md "Input length limit"): split at sentence ends, ≤ [max] chars.
List<String> chunkText(String text, {int max = 3500}) {
  final t = text.trim();
  if (t.isEmpty) return const [];
  if (t.length <= max) return [t];
  final sentences = t.split(RegExp(r'(?<=[.!?।])\s+'));
  final out = <String>[];
  var cur = StringBuffer();
  void flush() {
    if (cur.isNotEmpty) out.add(cur.toString().trim());
    cur = StringBuffer();
  }

  for (var s in sentences) {
    while (s.length > max) {
      // one huge sentence: cut at the last space before the limit
      flush();
      var cut = s.lastIndexOf(' ', max);
      if (cut <= 0) cut = max;
      out.add(s.substring(0, cut).trim());
      s = s.substring(cut).trim();
    }
    if (cur.length + s.length + 1 > max) flush();
    if (cur.isNotEmpty) cur.write(' ');
    cur.write(s);
  }
  flush();
  return out.where((c) => c.isNotEmpty).toList();
}

const _interludes = ['interlude_01', 'interlude_02', 'interlude_03'];

/// Chapters of an episode (§5c, cues.json): intro music with the intro over its fade; per topic an interlude
/// (01-03 in turn) with the topic over its fade, then its questions with the 2 s sting between them; interlude_05
/// before the conclusion, and the outro music after it with no speech over it.
List<ChapterPlan> planChapters(PodcastScript s, {String introTitle = 'Intro', String outroTitle = 'Wrap-up'}) {
  final out = <ChapterPlan>[];
  List<PlanStep> speech(String text) {
    final c = chunkText(text);
    return [
      for (final (i, x) in c.indexed) ...[if (i > 0) const PauseStep(250), SpeechStep(x)],
    ];
  }

  var topicNo = 0;
  for (final seg in s.segments) {
    switch (seg.kind) {
      case 'intro':
        out.add(
          ChapterPlan(
            title: introTitle,
            steps: [const MusicStep('intro', underNext: true), ...speech(seg.text)],
            readAlong: [ReadItem(seg.text)],
          ),
        );
      case 'outro':
        out.add(
          ChapterPlan(
            title: outroTitle,
            steps: [
              const MusicStep('interlude_05', underNext: true),
              ...speech(seg.text),
              const PauseStep(600),
              const MusicStep('outro'),
            ],
            readAlong: [ReadItem(seg.text)],
          ),
        );
      default:
        final steps = <PlanStep>[MusicStep(_interludes[topicNo % _interludes.length], underNext: true)];
        steps.addAll(speech(seg.text));
        for (final (j, p) in seg.parts.indexed) {
          steps.add(j == 0 ? const PauseStep(500) : const MusicStep('interlude_04'));
          steps.addAll(speech(p.text));
        }
        out.add(
          ChapterPlan(
            title: seg.topic?.trim().isNotEmpty == true ? seg.topic!.trim() : 'Topic ${topicNo + 1}',
            steps: steps,
            readAlong: [
              ReadItem(seg.text),
              for (final p in seg.parts) ReadItem(p.text, show: p.show),
            ],
          ),
        );
        topicNo++;
    }
  }
  return out.where((c) => c.steps.any((x) => x is SpeechStep)).toList();
}
