import 'package:outstagram/core/l10n/tr.dart';

/// The exam a student prepares for. Topic groups on the server are named `<track id>_<subject>`
/// (e.g. `neet_ug_biology`); the choice is synced as the `exam_track` preference.
class ExamTrack {
  const ExamTrack(this.id, {this.subjects = const [], this.school = true, this.kidCopy, this.soon = false, this.hidden = false});

  final String id;

  /// Listed but can't be picked yet (UPSC until its past papers are live; user decision 2026-12-22).
  final bool soon;

  /// Not listed at all (Classes 6-9 until opening to under-14s is decided).
  final bool hidden;

  /// Topic groups for quick practice, one per subject. Empty for PG physics, which has its own lists.
  final List<String> subjects;

  /// Subject-group tracks (everything but PG physics, which has its own lists).
  final bool school;

  /// Overrides [kid] (UPSC: subject groups, adult copy).
  final bool? kidCopy;

  /// Friendly school-age copy: school tracks except UPSC.
  bool get kid => kidCopy ?? school;

  String get title => switch (id) {
    'neet_ug' => tr('NEET UG'),
    'jee_main' => tr('JEE Main'),
    'cuet_ug' => tr('CUET UG'),
    'cbse_board_exam_12' => tr('CBSE Class 12'),
    'cbse_board_exam_10' => tr('CBSE Class 10'),
    'upsc_cse' => tr('UPSC CSE'),
    'school_class_9' => tr('Class 9'),
    'school_class_8' => tr('Class 8'),
    'school_class_7' => tr('Class 7'),
    'school_class_6' => tr('Class 6'),
    _ => tr('PG Physics'),
  };

  String get blurb => switch (id) {
    'neet_ug' => tr('Class 11–12 · Physics, Chemistry, Biology'),
    'jee_main' => tr('Class 11–12 · Physics, Chemistry, Maths'),
    'cuet_ug' => tr('Class 12 · science, maths, humanities and commerce'),
    'cbse_board_exam_12' || 'cbse_board_exam_10' => tr('Board exam practice'),
    'upsc_cse' => tr('Civil Services Prelims · GS Paper I'),
    'school_class_9' || 'school_class_8' || 'school_class_7' || 'school_class_6' => tr('Science, Maths and Social Science'),
    _ => tr('GATE · CSIR NET · TIFR · JEST'),
  };

  /// "neet_ug_biology" -> "Biology".
  String subjectName(String group) => subjectLabel(group.substring(id.length + 1));
}

String subjectLabel(String subject) => switch (subject) {
  'physics' => tr('Physics'),
  'chemistry' => tr('Chemistry'),
  'biology' => tr('Biology'),
  'maths' => tr('Maths'),
  'science' => tr('Science'),
  'social_science' => tr('Social Science'),
  'accountancy' => tr('Accountancy'),
  'economics' => tr('Economics'),
  'history' => tr('History'),
  'geography' => tr('Geography'),
  'political_science' => tr('Political Science'),
  'psychology' => tr('Psychology'),
  'sociology' => tr('Sociology'),
  'polity' => tr('Indian Polity'),
  'modern_history' => tr('Modern History'),
  'ancient_medieval_history' => tr('Ancient & Medieval History'),
  'art_culture' => tr('Art & Culture'),
  'economy' => tr('Indian Economy'),
  'environment' => tr('Environment & Ecology'),
  'science_tech' => tr('Science & Technology'),
  _ => subject.replaceAll('_', ' '),
};

const pgTrack = ExamTrack('pg_physics', school: false);

final examTracks = <ExamTrack>[
  pgTrack,
  ExamTrack('neet_ug', subjects: ['neet_ug_physics', 'neet_ug_chemistry', 'neet_ug_biology']),
  ExamTrack('jee_main', subjects: ['jee_main_physics', 'jee_main_chemistry', 'jee_main_maths']),
  ExamTrack(
    'cuet_ug',
    subjects: ['cuet_ug_physics', 'cuet_ug_chemistry', 'cuet_ug_biology', 'cuet_ug_maths', ..._humanities('cuet_ug')],
  ),
  ExamTrack(
    'cbse_board_exam_12',
    subjects: [
      'cbse_board_exam_12_physics',
      'cbse_board_exam_12_chemistry',
      'cbse_board_exam_12_biology',
      'cbse_board_exam_12_maths',
      ..._humanities('cbse_board_exam_12'),
    ],
  ),
  ExamTrack(
    'cbse_board_exam_10',
    subjects: ['cbse_board_exam_10_science', 'cbse_board_exam_10_maths', 'cbse_board_exam_10_social_science'],
  ),
  ExamTrack(
    'upsc_cse',
    kidCopy: false,
    soon: true,
    subjects: [
      for (final s in const [
        'polity',
        'modern_history',
        'ancient_medieval_history',
        'art_culture',
        'geography',
        'economy',
        'environment',
        'science_tech',
      ])
        'upsc_cse_$s',
    ],
  ),
  for (final c in const [9, 8, 7, 6])
    ExamTrack(
      'school_class_$c',
      hidden: true,
      subjects: [
        for (final s in const ['science', 'maths', 'social_science']) 'school_class_${c}_$s',
      ],
    ),
];

/// The tracks a student can see in a picker.
final listedTracks = [
  for (final t in examTracks)
    if (!t.hidden) t,
];

/// Past-paper exam codes (`pyqpaper.exam`) of each track; PG physics shows every exam no other track claims.
/// Same map as the web's `tracks.ts`.
const trackPaperExams = <String, List<String>>{
  'jee_main': ['JEE_MAIN', 'JEE_ADV'],
  'neet_ug': ['NEET_UG'],
  'cuet_ug': ['CUET_UG'],
  'cbse_board_exam_12': ['CBSE_12'],
  'cbse_board_exam_10': ['CBSE_10'],
  'upsc_cse': ['UPSC_CSE'],
};

bool paperFitsTrack(ExamTrack track, String exam) => track.school
    ? (trackPaperExams[track.id] ?? const []).contains(exam)
    : !trackPaperExams.values.any((codes) => codes.contains(exam));

/// Class 12 humanities and commerce subjects (NCERT books), shared by CUET UG and CBSE Class 12.
List<String> _humanities(String track) => [
  for (final s in const [
    'accountancy',
    'economics',
    'history',
    'geography',
    'political_science',
    'psychology',
    'sociology',
  ])
    '${track}_$s',
];

ExamTrack trackById(String? id) => examTracks.firstWhere((t) => t.id == id, orElse: () => pgTrack);

/// The track a topic group belongs to (longest matching prefix), or null.
ExamTrack? trackOfGroup(String group) {
  ExamTrack? best;
  for (final t in examTracks) {
    if ((group == t.id || group.startsWith('${t.id}_')) && (best == null || t.id.length > best.id.length)) best = t;
  }
  return best;
}
