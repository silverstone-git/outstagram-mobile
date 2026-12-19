// Mistake Podcast: script parsing, chapter planning, chunking, WAV/mixing and chapter rendering (pure parts).
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/features/podcast/podcast_builder.dart';
import 'package:outstagram/features/podcast/podcast_models.dart';
import 'package:outstagram/features/podcast/wav.dart';

Map<String, dynamic> _script() => {
  'title': 'Your week in review',
  'lang': 'en',
  'voice_locale': 'en-IN',
  'est_seconds': 600,
  'questions': 3,
  'segments': [
    {'kind': 'intro', 'text': 'Hi! This is your weekly recap.'},
    {
      'kind': 'topic',
      'topic': 'Quantum Mechanics',
      'text': 'First up: Quantum Mechanics.',
      'parts': [
        {'kind': 'question', 'question_id': 'q1', 'text': 'Question 1. You picked zero.'},
        {'kind': 'question', 'question_id': 'q2', 'text': 'Question 2. You picked two.'},
      ],
    },
    {
      'kind': 'topic',
      'topic': 'Optics',
      'text': 'Next up: Optics.',
      'parts': [
        {'kind': 'question', 'question_id': 'q3', 'text': 'Question 3.'},
      ],
    },
    {'kind': 'outro', 'text': "That's it for this week."},
  ],
};

void main() {
  test('script parses', () {
    final s = PodcastScript.fromJson(_script());
    expect(s.voiceLocale, 'en-IN');
    expect(s.segments.map((x) => x.kind), ['intro', 'topic', 'topic', 'outro']);
    expect(s.segments[1].parts.map((p) => p.questionId), ['q1', 'q2']);
    final info = PodcastInfo.fromJson({
      'id': 'pod_1',
      'status': 'ready',
      'week_start': '2026-12-14',
      'script': _script(),
    });
    expect(info.script!.title, 'Your week in review');
  });

  test('read-along: show data (LaTeX) for questions, old manifests still load', () {
    final j = _script();
    final seg = (j['segments'] as List)[1] as Map;
    final parts = seg['parts'] as List;
    seg['parts'] = <Object>[...parts];
    (seg['parts'] as List)[0] = <String, dynamic>{
      ...(parts[0] as Map),
      'show': <String, dynamic>{
        'n': 1,
        'qtype': 'MCQ',
        'stem': r'Energy of $\hbar\omega$?',
        'picked': ['0'],
        'right': [r'$\hbar\omega/2$'],
        'equations': [
          {'name': 'levels', 'latex': r'E_n=\hbar\omega(n+\tfrac12)'},
        ],
      },
    };
    final plans = planChapters(PodcastScript.fromJson(j));
    final items = plans[1].readAlong;
    expect(items[0].show, isNull, reason: 'topic line is plain');
    final q = items[1].show!;
    expect(q.right.single, contains(r'\hbar'));
    expect(q.equations.single.latex, startsWith('E_n'));
    expect(items[2].show, isNull, reason: 'older parts without show fall back to the spoken text');
    final round = ReadItem.fromJson(items[1].toJson());
    expect(round.show!.stem, q.stem);
    expect(ReadItem.fromJson('plain old string').text, 'plain old string');
  });

  test('chunks stay under the limit at sentence ends', () {
    final text = List.generate(300, (i) => 'Sentence number $i is here.').join(' ');
    final c = chunkText(text, max: 500);
    expect(c.length, greaterThan(1));
    expect(c.every((x) => x.length <= 500), isTrue);
    expect(c.every((x) => x.endsWith('.')), isTrue);
    expect(c.join(' '), text);
    expect(chunkText('short.'), ['short.']);
    expect(chunkText('   '), isEmpty);
    final huge = chunkText('word ' * 400, max: 300);
    expect(huge.every((x) => x.length <= 300), isTrue);
  });

  test('chapters: intro, one per topic, wrap-up, with music cues', () {
    final plans = planChapters(PodcastScript.fromJson(_script()));
    expect(plans.map((p) => p.title), ['Intro', 'Quantum Mechanics', 'Optics', 'Wrap-up']);
    final intro = plans[0].steps;
    expect(
      intro.first,
      isA<MusicStep>().having((m) => m.cue, 'cue', 'intro').having((m) => m.underNext, 'under', true),
    );
    final qm = plans[1].steps;
    expect((qm.first as MusicStep).cue, 'interlude_01');
    expect((plans[2].steps.first as MusicStep).cue, 'interlude_02');
    expect(
      qm.whereType<MusicStep>().where((m) => m.cue == 'interlude_04').length,
      1,
      reason: 'sting between 2 questions',
    );
    expect(qm.whereType<SpeechStep>().length, 3);
    expect(plans[1].readAlong.length, 3);
    final outro = plans[3].steps;
    expect((outro.first as MusicStep).cue, 'interlude_05');
    expect(outro.last, isA<MusicStep>().having((m) => m.cue, 'cue', 'outro').having((m) => m.underNext, 'u', false));
  });

  test('WAV round trip, stereo downmix, resample', () {
    final s = Int16List.fromList([0, 1000, -1000, 32767, -32768]);
    final p = readWav(writeWav(s, 16000));
    expect(p.rate, 16000);
    expect(p.samples, s);
    // a stereo 48 kHz WAV with a 0-length data chunk (streaming writer)
    final b = ByteData(44 + 8);
    void id(int o, String v) => [for (var i = 0; i < 4; i++) b.setUint8(o + i, v.codeUnitAt(i))];
    id(0, 'RIFF');
    id(8, 'WAVE');
    id(12, 'fmt ');
    b.setUint32(16, 16, Endian.little);
    b.setUint16(20, 1, Endian.little);
    b.setUint16(22, 2, Endian.little);
    b.setUint32(24, 48000, Endian.little);
    b.setUint32(28, 48000 * 4, Endian.little);
    b.setUint16(32, 4, Endian.little);
    b.setUint16(34, 16, Endian.little);
    id(36, 'data');
    b.setUint32(40, 0, Endian.little);
    b.setInt16(44, 100, Endian.little);
    b.setInt16(46, 300, Endian.little);
    b.setInt16(48, -100, Endian.little);
    b.setInt16(50, -300, Endian.little);
    final st = readWav(b.buffer.asUint8List());
    expect(st.rate, 48000);
    expect(st.samples, [200, -200]);
    final r = resample(Pcm(Int16List(48000), 48000));
    expect(r.rate, episodeRate);
    expect(r.samples.length, 24000);
    expect(() => readWav(Uint8List(10)), throwsFormatException);
  });

  test('speech over a music fade: starts at speech_at, ducks the music, runs to the end', () {
    final music = Int16List.fromList(List.filled(24000 * 2, 1000)); // 2 s
    final speech = Int16List.fromList(List.filled(24000 * 3, 2000)); // 3 s
    final m = mixOver(music, speech, 1.5);
    expect(m.length, (1.5 * 24000).round() + speech.length);
    expect(m[0], 1000);
    expect(m[(1.6 * 24000).round()], inInclusiveRange(2000, 3000)); // ducked music + speech
    expect(m.last, 2000); // music over, speech only
    final loud = mixOver(Int16List.fromList([30000]), Int16List.fromList([30000]), 0);
    expect(loud[0], 32767, reason: 'clipped, not wrapped');
  });

  test('renderChapter stitches music, mixed speech, stings and pauses', () async {
    final plans = planChapters(PodcastScript.fromJson(_script()));
    final spoken = <String>[];
    Future<Pcm> speak(String t) async {
      spoken.add(t);
      return Pcm(Int16List.fromList(List.filled(12000, 500)), 12000); // 1 s at 12 kHz -> resampled
    }

    Future<Pcm> music(String cue) async => Pcm(Int16List(cue == 'interlude_04' ? 48000 : 24000 * 20), 24000);
    final out = await renderChapter(plans[1], speak, music, {'interlude_01': 17.0, 'interlude_04': 2.0});
    expect(spoken, ['First up: Quantum Mechanics.', 'Question 1. You picked zero.', 'Question 2. You picked two.']);
    // 17 s music head + 1 s topic (over the 3 s tail -> 20 s), 0.5 s pause, 1 s q1, 2 s sting, 1 s q2
    expect(out.length / episodeRate, closeTo(20 + 0.5 + 1 + 2 + 1, 0.01));
  });
}
