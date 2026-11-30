import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/features/exams/engine/engine.dart';
import 'package:outstagram/features/exams/exam_api.dart';

void main() {
  final forgeQ = {
    'id': 'q1',
    'type': 'MCQ',
    'question': 'Positronium photon energy',
    'options': [
      {'label': 1, 'value': r'$1.89$ eV', 'misconception_id': 'CM.REDUCED_MASS', 'feedback': 'Use the reduced mass.'},
      {'label': 2, 'value': r'$0.945$ eV'},
    ],
    'answer_label': 2,
    'topic': 'Atomic',
    'explanation': 'mu = m/2',
    'hints': ['Reduced mass?', 'Halve the Rydberg.'],
    'verified': true,
  };

  test('forge fields parse and survive the shuffled-options round trip', () {
    final q = Question.fromJson(forgeQ);
    expect(q.verified, isTrue);
    expect(q.hints, ['Reduced mass?', 'Halve the Rydberg.']);
    expect(q.options.first.feedback, 'Use the reduced mass.');
    expect(q.options.first.misconceptionId, 'CM.REDUCED_MASS');
    final shuffled = q.copyWith(shuffledOptions: q.options.reversed.toList());
    final back = Question.fromJson(shuffled.toJson());
    expect(back.displayOptions.last.feedback, 'Use the reduced mass.');
    expect(back.feedbackFor(1), 'Use the reduced mass.');
    expect(back.feedbackFor(2), isNull);
  });

  test('plain bank questions are unchanged', () {
    final q = Question.fromJson({
      'question': 'x',
      'options': [
        {'label': 1, 'value': 'a'},
      ],
      'answer_label': 1,
      'explanation': '',
    });
    expect(q.verified, isFalse);
    expect(q.hints, isEmpty);
    expect(q.options.first.toJson(), {'label': 1, 'value': 'a'});
  });

  test('PyqPaper parses the list endpoint', () {
    final p = PyqPaper.fromJson({
      'id': 'gate_2010',
      'exam': 'GATE_PH',
      'exam_name': 'GATE Physics',
      'year': 2010,
      'title': 'GATE Physics 2010',
      'key_source': 'official',
      'n_questions': 65,
      'duration_minutes': 180,
    });
    expect(p.examName, 'GATE Physics');
    expect(p.nQuestions, 65);
    expect(p.keySource, 'official');
  });

  test('a PYQ paper config keeps its own marking per section', () {
    final cfg = normalizeExamConfig(
      ExamConfig.fromJson({
        'name': 'NET 2025',
        'sections': [
          {
            'id': 's0',
            'name': 'Part A (+2/−0.5)',
            'marking': {'positive': 2, 'negative': 0.5},
            'maxAttempts': 15,
            'questions': [forgeQ],
          },
        ],
        'settings': {'timerHours': 3, 'timerMinutes': 0, 'shuffleQuestions': false, 'shuffleOptions': false},
      }),
    );
    expect(cfg.sections!.single.marking.negative, 0.5);
    expect(cfg.sections!.single.maxAttempts, 15);
  });

  test('misconception report parses and tolerates partial rows', () {
    final r = MisconceptionReport.fromJson({
      'days': 90,
      'answered': 12,
      'misconceptions': [
        {'id': 'QM.ZERO_POINT', 'count': 3, 'label': 'forgets the zero-point energy'},
        {'id': 'EM.SIGN', 'count': 1},
        'junk',
      ],
      'weakest_topics': [
        {'topic': 'Quantum Mechanics', 'correct': 2, 'attempted': 5, 'accuracy': 40.0},
      ],
    });
    expect(r.answered, 12);
    expect(r.mistakes.length, 2);
    expect(r.mistakes.first.count, 3);
    expect(r.mistakes.last.label, 'EM.SIGN');
    expect(r.topics.single.accuracy, 40.0);
    expect(r.isEmpty, isFalse);
    expect(MisconceptionReport.fromJson({}).isEmpty, isTrue);
  });

  test('review status parses naive UTC timestamps and missing fields', () {
    final s = ReviewStatus.fromJson({'tracked': 4, 'due': 2, 'next_due_at': '2026-12-01T03:42:29.994678'});
    expect(s.due, 2);
    expect(s.nextDueAt!.isUtc, isTrue);
    expect(s.nextDueAt!.day, 1);
    final e = ReviewStatus.fromJson({});
    expect(e.tracked, 0);
    expect(e.nextDueAt, isNull);
  });
}
