// Podcast P0b spike (outstagram_mobile/docs/podcast.md §6, podcast-p0.md). Throwaway debug app com.cyto.ttsspike.
// Google TTS only (P0 showed Samsung TTS is hidden from apps). On launch it:
//  - counts offline/online voices for every Indian locale (decides two voices vs music per language, D4);
//  - makes the voice-review files of podcast-voice-review.md §2 (ml/ta/te/bn recap + Hinglish in Devanagari);
//  - makes one file per *local* en-IN and hi-IN voice, so the user can pick the two-voice pair by ear;
//  - writes <app docs>/spike/report.json.
// Buttons play through just_audio_background as one playlist, to check lock-screen previous/next (§5c).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:path_provider/path_provider.dart';

// Exact reference texts from podcast-voice-review.md §2. Keep them identical to the brief.
const review = {
  'ml-IN': ('recap_ml',
      'ഈ ആഴ്ച നീ ഹാർമോണിക് ഓസിലേറ്ററിൽ രണ്ടു തവണ തെറ്റു വരുത്തി. ഗ്രൗണ്ട് സ്റ്റേറ്റ് എനർജി പൂജ്യമല്ല, അത് എച്ച് ബാർ ഒമേഗയുടെ പകുതിയാണ്. ഇതിനെ സീറോ പോയിന്റ് എനർജി എന്നു വിളിക്കുന്നു. അടുത്ത തവണ ഓർക്കണേ!'),
  'ta-IN': ('recap_ta',
      'இந்த வாரம் நீ ஹார்மோனிக் ஆசிலேட்டரில் இரண்டு முறை தவறு செய்தாய். கிரவுண்ட் ஸ்டேட் எனர்ஜி பூஜ்ஜியம் அல்ல, அது எச் பார் ஒமேகாவில் பாதி. இதை ஜீரோ பாயிண்ட் எனர்ஜி என்று சொல்வார்கள். அடுத்த முறை நினைவில் வை!'),
  'te-IN': ('recap_te',
      'ఈ వారం నువ్వు హార్మోనిక్ ఆసిలేటర్‌లో రెండుసార్లు తప్పు చేశావు. గ్రౌండ్ స్టేట్ ఎనర్జీ సున్నా కాదు, అది హెచ్ బార్ ఒమేగాలో సగం. దీన్ని జీరో పాయింట్ ఎనర్జీ అంటారు. తర్వాతిసారి గుర్తుంచుకో!'),
  'bn-IN': ('recap_bn',
      'এই সপ্তাহে তুমি হারমোনিক অসিলেটরে দুবার ভুল করেছ। গ্রাউন্ড স্টেট এনার্জি শূন্য নয়, এটা এইচ বার ওমেগার অর্ধেক। একে জিরো পয়েন্ট এনার্জি বলে। পরের বার মনে রেখো!'),
  'hi-IN': ('hinglish_deva',
      'इस हफ्ते तुमने हार्मोनिक ऑसिलेटर में दो बार गलती की। ग्राउंड स्टेट एनर्जी ज़ीरो नहीं होती, वह हाफ़ एच बार ओमेगा होती है। इसको ज़ीरो पॉइंट एनर्जी कहते हैं। अगली बार याद रखना!'),
};

// Two-voice pairing: every local voice reads the same lines (host A / host B style).
const pairText = {
  'en-IN': 'Welcome back! This week the harmonic oscillator tripped you up twice. '
      'Here is the fix: the ground state energy is not zero. It is half of h bar omega.',
  'hi-IN': 'वेलकम बैक! इस हफ्ते हार्मोनिक ऑसिलेटर ने तुम्हें दो बार उलझाया। '
      'सही बात यह है: ग्राउंड स्टेट एनर्जी ज़ीरो नहीं होती, वह हाफ़ एच बार ओमेगा होती है।',
};

// Voice review pass 2 (podcast-voice-review.md §2b): Gemini's spoken-register texts from pass 1, plus respellings
// of the one English term each voice mispronounced. Variant A = Gemini's text, B = A with the respelling.
// 1 = the P0b run (inventory + review + pairing files); 2 = only these 10 files.
// 3 = Hindi with the English term in Latin script (Malayalam's fix in pass 2), both pair voices.
const pass = 3;
const _ml = 'ഈ ആഴ്ച ഹാർമോണിക് ഓസിലേറ്ററിൽ നീ രണ്ടു തവണ തെറ്റ് ചെയ്തു. ഗ്രൗണ്ട് സ്റ്റേറ്റ് എനർജി സീറോ അല്ല, അത് എച്ച് ബാർ ഒമേഗയുടെ പകുതിയാണ്. ഇതിനെ സീറോ പോയിന്റ് എനർജി എന്നാണ് പറയുന്നത്. അടുത്ത തവണ ഓർക്കണേ!';
const _ta = 'இந்த வாரம் ஹார்மோனிக் ஆசிலேட்டர்ல நீ ரெண்டு தடவை தப்பு பண்ணிட்ட. கிரவுண்ட் ஸ்டேட் எனர்ஜி ஜீரோ இல்ல, அது எச் பார் ஒமேகால பாதி. இதை ஜீரோ பாயிண்ட் எனர்ஜின்னு சொல்லுவாங்க. அடுத்த தடவை ஞாபகம் வச்சுக்கோ!';
const _te = 'ఈ వారం నువ్వు హార్మోనిక్ ఆసిలేటర్‌లో రెండుసార్లు తప్పు చేశావు. గ్రౌండ్ స్టేట్ ఎనర్జీ సున్నా కాదు, అది హెచ్ బార్ ఒమేగాలో సగం. దీన్ని జీరో పాయింట్ ఎనర్జీ అంటారు. వచ్చేసారి గుర్తుంచుకో!';
const _hi = 'इस हफ्ते तुमने हार्मोनिक ऑसिलेटर में दो बार गलती की। ग्राउंड स्टेट एनर्जी ज़ीरो नहीं होती, वह हाफ़ एच बार ओमेगा होती है। इसको ज़ीरो पॉइंट एनर्जी कहते हैं। अगली बार याद रखना!';
final pass2 = <(String, String, String)>[
  ('p2_ml-IN_mlc_A', 'ml-in-x-mlc-local', _ml),
  // ക് -> ക്ക് gave byte-identical audio, so B uses the English word in Latin script instead.
  ('p2_ml-IN_mlc_B', 'ml-in-x-mlc-local', _ml.replaceFirst('ഹാർമോണിക്', 'harmonic')),
  ('p2_ml-IN_mle_A', 'ml-in-x-mle-local', _ml),
  ('p2_ta-IN_tac_A', 'ta-in-x-tac-local', _ta),
  ('p2_ta-IN_tac_B', 'ta-in-x-tac-local', _ta.replaceFirst('கிரவுண்ட்', 'க்ரவுண்ட்')),
  ('p2_ta-IN_tad_A', 'ta-in-x-tad-local', _ta),
  ('p2_te-IN_tee_A', 'te-in-x-tee-local', _te),
  ('p2_te-IN_teg_A', 'te-in-x-teg-local', _te),
  ('p2_hi-IN_hic_B1', 'hi-in-x-hic-local', _hi.replaceFirst('हार्मोनिक', 'हार्मॉनिक')),
  ('p2_hi-IN_hic_B2', 'hi-in-x-hic-local', _hi.replaceFirst('हार्मोनिक', 'हारमोनिक')),
];

final pass3 = <(String, String, String)>[
  ('p3_hi-IN_hic_L', 'hi-in-x-hic-local', _hi.replaceFirst('हार्मोनिक', 'harmonic')),
  ('p3_hi-IN_hid_L', 'hi-in-x-hid-local', _hi.replaceFirst('हार्मोनिक', 'harmonic')),
  ('p3_hi-IN_hid_A', 'hi-in-x-hid-local', _hi),
];

const indian = ['as-IN', 'bn-IN', 'en-IN', 'gu-IN', 'hi-IN', 'kn-IN', 'ml-IN', 'mr-IN', 'or-IN', 'pa-IN', 'ta-IN', 'te-IN', 'ur-IN'];

late Directory out;
final report = <String, dynamic>{};

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await JustAudioBackground.init(
      androidNotificationChannelId: 'com.cyto.ttsspike.audio', androidNotificationChannelName: 'Spike playback');
  out = Directory('${(await getApplicationDocumentsDirectory()).path}/spike');
  if (out.existsSync()) out.deleteSync(recursive: true);
  out.createSync(recursive: true);
  runApp(const MaterialApp(home: Spike()));
}

({double seconds, int rate}) wavInfo(File f) {
  final b = ByteData.sublistView(f.readAsBytesSync());
  final rate = b.getUint32(24, Endian.little), byteRate = b.getUint32(28, Endian.little);
  var o = 12, dataLen = 0;
  while (o + 8 <= b.lengthInBytes) {
    final id = String.fromCharCodes(b.buffer.asUint8List(b.offsetInBytes + o, 4));
    final len = b.getUint32(o + 4, Endian.little);
    if (id == 'data') { dataLen = len == 0 || len > b.lengthInBytes ? b.lengthInBytes - o - 8 : len; break; }
    o += 8 + len;
  }
  return (seconds: dataLen / byteRate, rate: rate);
}

String norm(Object? l) => '$l'.toLowerCase().replaceAll('_', '-');
bool offline(Map v) => '${v['network_required']}' != '1' && '${v['network_required']}' != 'true';

class Spike extends StatefulWidget {
  const Spike({super.key});
  @override
  State<Spike> createState() => _SpikeState();
}

class _SpikeState extends State<Spike> {
  final tts = FlutterTts();
  final player = AudioPlayer();
  final files = <String>[];
  final log = <String>[];
  String status = 'running…';

  void say(String s) { debugPrint('SPIKE $s'); setState(() => log.add(s)); }

  @override
  void initState() { super.initState(); run(); }

  Future<List<Map>> voices() async {
    for (var i = 0; i < 20; i++) {
      final v = await tts.getVoices;
      if (v is List && v.isNotEmpty) return v.cast<Map>();
      await Future.delayed(const Duration(milliseconds: 500));
    }
    return [];
  }

  Future<void> synth(Map v, String text, String name, List<Map> runs) async {
    await tts.setVoice({'name': '${v['name']}', 'locale': '${v['locale']}'});
    await tts.setSpeechRate(0.5); // flutter_tts Android: 0.5 = engine rate 1.0
    final path = '${out.path}/$name.wav';
    final sw = Stopwatch()..start();
    final r = await tts.synthesizeToFile(text, path, true)
        .timeout(const Duration(seconds: 60), onTimeout: () => 'timeout');
    sw.stop();
    await Future.delayed(const Duration(milliseconds: 300));
    final f = File(path);
    if (!f.existsSync() || f.lengthSync() < 100) {
      runs.add({'file': '$name.wav', 'voice': v['name'], 'result': '$r', 'error': 'no file'});
      say('$name: NO FILE (r=$r)');
      return;
    }
    final w = wavInfo(f);
    final words = text.split(RegExp(r'\s+')).length;
    runs.add({
      'file': '$name.wav', 'voice': v['name'], 'locale': v['locale'], 'network_required': v['network_required'],
      'chars': text.length, 'words': words, 'synth_ms': sw.elapsedMilliseconds,
      'audio_s': double.parse(w.seconds.toStringAsFixed(2)),
      'rtf': double.parse((sw.elapsedMilliseconds / 1000 / w.seconds).toStringAsFixed(3)),
      'wpm': double.parse((words / w.seconds * 60).toStringAsFixed(1)), 'bytes': f.lengthSync(), 'sample_rate': w.rate,
    });
    files.add(path);
    say('$name: ${w.seconds.toStringAsFixed(1)}s in ${sw.elapsedMilliseconds}ms');
  }

  Future<void> run() async {
    try {
      await tts.awaitSynthCompletion(true);
      report['engines'] = await tts.getEngines;
      report['default_engine'] = await tts.getDefaultEngine;
      await tts.setEngine('com.google.android.tts');
      await Future.delayed(const Duration(seconds: 2));
      final vs = await voices();
      report['voice_count'] = vs.length;
      report['max_input_length'] = await tts.getMaxSpeechInputLength;
      // Voice inventory per Indian locale.
      final inv = <String, dynamic>{};
      for (final loc in indian) {
        final c = vs.where((v) => norm(v['locale']) == loc.toLowerCase()).toList();
        final off = c.where(offline).toList();
        inv[loc] = {
          'total': c.length,
          'offline': off.length,
          'offline_local_voices': [for (final v in off) if ('${v['name']}'.endsWith('-local')) '${v['name']}'],
          'offline_names': [for (final v in off) '${v['name']}'],
          'online_names': [for (final v in c.where((v) => !offline(v))) '${v['name']}'],
          'is_language_available': await tts.isLanguageAvailable(loc),
          'is_language_installed': await tts.isLanguageInstalled(loc),
        };
        say('$loc: ${c.length} voices, ${off.length} offline');
      }
      report['indian_locales'] = inv;
      final runs = <Map>[];
      if (pass >= 2) {
        for (final (file, voice, text) in pass == 2 ? pass2 : pass3) {
          final v = vs.where((x) => '${x['name']}' == voice).firstOrNull;
          if (v == null) { say('$file: no voice $voice'); runs.add({'file': '$file.wav', 'error': 'no voice $voice'}); continue; }
          await synth(v, text, file, runs);
        }
        report['runs'] = runs;
        File('${out.path}/report.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(report));
        setState(() => status = 'done: ${files.length} files');
        say('REPORT WRITTEN');
        return;
      }
      // Voice review files (one local voice each, the first by name, as in P0).
      for (final e in review.entries) {
        final c = vs.where((v) => norm(v['locale']) == e.key.toLowerCase() && offline(v) && '${v['name']}'.endsWith('-local')).toList()
          ..sort((a, b) => '${a['name']}'.compareTo('${b['name']}'));
        if (c.isEmpty) { say('${e.key}: no local voice'); runs.add({'file': 'tts_${e.key}_${e.value.$1}.wav', 'error': 'no local voice'}); continue; }
        await synth(c.first, e.value.$2, 'tts_${e.key}_${e.value.$1}', runs);
      }
      // Pairing files: every local voice of en-IN and hi-IN.
      for (final e in pairText.entries) {
        final c = vs.where((v) => norm(v['locale']) == e.key.toLowerCase() && offline(v) && '${v['name']}'.endsWith('-local')).toList()
          ..sort((a, b) => '${a['name']}'.compareTo('${b['name']}'));
        for (final v in c) {
          final id = '${v['name']}'.split('-x-').last.replaceAll('-local', '');
          await synth(v, e.value, 'pair_${e.key}_$id', runs);
        }
      }
      report['runs'] = runs;
      File('${out.path}/report.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(report));
      setState(() => status = 'done: ${files.length} files');
      say('REPORT WRITTEN');
    } catch (e, s) {
      say('ERROR $e\n$s');
      File('${out.path}/report.json').writeAsStringSync(jsonEncode({...report, 'error': '$e'}));
    }
  }

  Future<void> playList(List<String> fs) async {
    await player.setAudioSource(ConcatenatingAudioSource(children: [
      for (final (i, f) in fs.indexed)
        AudioSource.file(f, tag: MediaItem(id: '$i', title: f.split('/').last, album: 'TTS spike P0b')),
    ]));
    player.play();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(status, style: const TextStyle(fontSize: 13))),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          Wrap(spacing: 8, children: [
            ElevatedButton(key: const Key('play-all'), onPressed: files.isEmpty ? null : () => playList(files), child: const Text('Play all')),
            ElevatedButton(onPressed: files.isEmpty ? null : () => playList(files.where((f) => f.contains('pair_en-IN')).toList()), child: const Text('en-IN voices')),
            ElevatedButton(onPressed: files.isEmpty ? null : () => playList(files.where((f) => f.contains('pair_hi-IN')).toList()), child: const Text('hi-IN voices')),
            ElevatedButton(onPressed: player.seekToPrevious, child: const Text('Prev')),
            ElevatedButton(onPressed: player.seekToNext, child: const Text('Next')),
            ElevatedButton(onPressed: player.stop, child: const Text('Stop')),
          ]),
          for (final (i, f) in files.indexed)
            ListTile(dense: true, title: Text(f.split('/').last), onTap: () async {
              await playList(files);
              await player.seek(Duration.zero, index: i);
            }),
          const Divider(),
          for (final l in log) Text(l, style: const TextStyle(fontSize: 11)),
        ]),
      );
}
