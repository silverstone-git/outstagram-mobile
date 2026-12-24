import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/auth/study_only.dart';
import '../../core/net/api_client.dart';
import '../../core/net/api_error.dart';
import '../../core/ui/feedback.dart';
import '../../core/ui/math_text.dart';
import 'engine/models.dart';
import 'exams_home_screen.dart' show fmtScore;
import 'package:outstagram/core/l10n/tr.dart';

/// Marks a student gave their own written answers: {question id: marks} per attempt, on this phone only.
class WrittenMarks {
  static String _key(String attempt) => 'written_marks_v1:$attempt';

  static Future<Map<String, double>> load(String attempt) async {
    final s = (await SharedPreferences.getInstance()).getString(_key(attempt));
    if (s == null) return {};
    return {for (final e in (jsonDecode(s) as Map).entries) '${e.key}': (e.value as num).toDouble()};
  }

  static Future<void> save(String attempt, Map<String, double> marks) async =>
      (await SharedPreferences.getInstance()).setString(_key(attempt), jsonEncode(marks));
}

class CheckedStep {
  CheckedStep(Map<String, dynamic> j)
    : point = '${j['point'] ?? ''}',
      why = '${j['why'] ?? ''}',
      marks = (j['marks'] as num?)?.toDouble() ?? 0,
      got = (j['got'] as num?)?.toDouble() ?? 0;

  final String point, why;
  final double marks, got;
}

/// The AI examiner's reply (`POST /pyq/questions/{id}/check`, Pro / Contributor; nothing is stored on the server).
class AnswerCheck {
  AnswerCheck(Map<String, dynamic> j)
    : steps = [for (final s in (j['steps'] as List? ?? const [])) CheckedStep(Map<String, dynamic>.from(s as Map))],
      score = (j['score'] as num?)?.toDouble() ?? 0,
      outOf = (j['out_of'] as num?)?.toDouble() ?? 0,
      feedback = '${j['feedback'] ?? ''}',
      unreadable = j['unreadable'] as String?;

  final List<CheckedStep> steps;
  final double score, outOf;
  final String feedback;
  final String? unreadable;
}

typedef CheckAnswer = Future<AnswerCheck> Function(String questionId, String answer, List<Uint8List> photos, String lang);

final checkAnswerProvider = Provider<CheckAnswer>((ref) {
  final api = ref.watch(apiProvider);
  return (id, answer, photos, lang) async {
    try {
      final r = await api.dio.post<Map<String, dynamic>>(
        '/pyq/questions/${Uri.encodeComponent(id)}/check',
        data: {
          'answer': answer,
          'images': [for (final p in photos) 'data:image/jpeg;base64,${base64Encode(p)}'],
          'lang': lang,
        },
        options: Options(receiveTimeout: const Duration(minutes: 4)),
      );
      return AnswerCheck(r.data!);
    } catch (e) {
      throw ApiException.from(e);
    }
  };
});

/// A written question in the review: the student's answer, marks they give themselves, and the AI examiner. The official
/// answer is free for everyone and shown below by the review card.
class WrittenAnswer extends ConsumerStatefulWidget {
  const WrittenAnswer({
    super.key,
    required this.question,
    required this.answer,
    required this.mark,
    required this.onMark,
    this.lang = 'en',
  });

  final Question question;
  final UserAnswer? answer;
  final double? mark;
  final ValueChanged<double> onMark;
  final String lang;

  @override
  ConsumerState<WrittenAnswer> createState() => _WrittenAnswerState();
}

class _WrittenAnswerState extends ConsumerState<WrittenAnswer> {
  static const _maxPhotos = 2, _photoBytes = 330000; // the gateway takes about 1 MB for both together

  final _photos = <Uint8List>[];
  var _busy = false;
  AnswerCheck? _result;

  String get _text => (widget.answer?.enteredAnswer ?? '').trim();

  Future<void> _addPhoto(ImageSource source) async {
    try {
      final x = await ImagePicker().pickImage(source: source);
      if (x == null) return;
      final raw = await x.readAsBytes();
      Uint8List? small;
      for (final (edge, quality) in [(1800, 80), (1500, 70), (1200, 60), (1000, 45)]) {
        small = await FlutterImageCompress.compressWithList(raw, minWidth: edge, minHeight: edge, quality: quality);
        if (small.length <= _photoBytes) break;
      }
      if (small == null || small.isEmpty || small.length > _photoBytes) throw StateError('too large');
      if (mounted) setState(() => _photos.add(small!));
    } catch (_) {
      if (mounted) showError(context, ApiException(tr('This photo can\'t be used. Try another one.')));
    }
  }

  Future<void> _choosePhoto() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: Text(tr('Take a photo')),
              onTap: () => Navigator.pop(c, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(tr('Choose from gallery')),
              onTap: () => Navigator.pop(c, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source != null) await _addPhoto(source);
  }

  Future<void> _check() async {
    setState(() => _busy = true);
    try {
      final r = await ref.read(checkAnswerProvider)(widget.question.id, _text, _photos, widget.lang);
      if (!mounted) return;
      setState(() => _result = r);
      widget.onMark(r.score);
    } catch (e) {
      if (mounted) showError(context, e); // Free: opens the upgrade sheet
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final total = widget.question.marks, mark = widget.mark;
    final small = TextStyle(fontSize: 12, color: cs.onSurfaceVariant);
    Widget box(List<Widget> children) => Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: cs.outlineVariant),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
    void step(double d) => widget.onMark(((mark ?? 0) + d).clamp(0, total).toDouble());

    return Column(
      key: const Key('written-answer'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        box([
          Text(tr('Your answer'), style: small.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          if (_text.isNotEmpty)
            SelectableText(_text, style: const TextStyle(fontSize: 14, height: 1.4))
          else
            Text(
              tr('Nothing typed. If you wrote it on paper, compare it with the official answer below.'),
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14),
            ),
        ]),
        box([
          Text(tr('Compare with the official answer and give yourself marks'), style: small),
          Row(
            children: [
              IconButton.outlined(
                key: const Key('mark-less'),
                tooltip: tr('Less'),
                onPressed: (mark ?? 0) > 0 ? () => step(-.5) : null,
                icon: const Icon(Icons.remove_rounded),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Text(
                  '${mark == null ? '–' : fmtScore(mark)} / ${fmtScore(total)}',
                  key: const Key('self-mark'),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
              IconButton.outlined(
                key: const Key('mark-more'),
                tooltip: tr('More'),
                onPressed: (mark ?? 0) < total ? () => step(.5) : null,
                icon: const Icon(Icons.add_rounded),
              ),
            ],
          ),
        ]),
        if (!StudyOnly.active)
          box([
            Text(tr('The AI examiner marks your answer step by step against the official one.'), style: small),
            if (_photos.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final p in _photos)
                      InputChip(
                        avatar: ClipOval(child: Image.memory(p, width: 24, height: 24, fit: BoxFit.cover)),
                        label: Text(tr('Photo of your answer')),
                        deleteButtonTooltipMessage: tr('Remove photo'),
                        onDeleted: _busy ? null : () => setState(() => _photos.remove(p)),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy || _photos.length >= _maxPhotos ? null : _choosePhoto,
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: Text(tr('Add a photo')),
                ),
                FilledButton.icon(
                  key: const Key('ai-check'),
                  onPressed: _busy || (_text.isEmpty && _photos.isEmpty) ? null : _check,
                  icon: _busy
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.fact_check_outlined, size: 18),
                  label: Text(_busy ? tr('Marking...') : tr('Check with AI')),
                ),
              ],
            ),
            if (_result case final r?) ..._checked(r, cs, small),
          ]),
      ],
    );
  }

  List<Widget> _checked(AnswerCheck r, ColorScheme cs, TextStyle small) => [
    const SizedBox(height: 8),
    Text(
      tr('{score} out of {total}', {'score': fmtScore(r.score), 'total': fmtScore(r.outOf)}),
      key: const Key('ai-check-result'),
      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
    ),
    if (r.unreadable != null)
      Text(tr('Could not read: {what}', {'what': r.unreadable}), style: const TextStyle(fontSize: 13)),
    for (final s in r.steps)
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 62,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(vertical: 4),
              decoration: BoxDecoration(
                color: s.got > 0 ? cs.primary.withValues(alpha: .15) : cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                '${fmtScore(s.got)} / ${fmtScore(s.marks)}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: s.got > 0 ? cs.primary : cs.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MathText(s.point, style: const TextStyle(fontSize: 14)),
                  if (s.why.isNotEmpty) MathText(s.why, style: small),
                ],
              ),
            ),
          ],
        ),
      ),
    if (r.feedback.isNotEmpty)
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: MathText(r.feedback, style: const TextStyle(fontSize: 14, height: 1.4)),
      ),
    const SizedBox(height: 8),
    Text(tr('AI marking can be wrong. The official answer below decides.'), style: small.copyWith(fontSize: 11)),
  ];
}
