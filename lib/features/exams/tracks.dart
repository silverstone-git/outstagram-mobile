import 'package:outstagram/core/l10n/tr.dart';

/// The exam a student prepares for. Topic groups on the server are named `<track id>_<subject>`
/// (e.g. `neet_ug_biology`); the choice is synced as the `exam_track` preference.
class ExamTrack {
  const ExamTrack(this.id, {this.subjects = const [], this.school = true});

  final String id;

  /// Topic groups for quick practice, one per subject. Empty for PG physics, which has its own lists.
  final List<String> subjects;

  /// School-level tracks (class 6–12) get the friendlier copy.
  final bool school;

  String get title => switch (id) {
    'neet_ug' => tr('NEET UG'),
    'jee_main' => tr('JEE Main'),
    'cuet_ug' => tr('CUET UG'),
    'cbse_board_exam_12' => tr('CBSE Class 12'),
    'cbse_board_exam_10' => tr('CBSE Class 10'),
    _ => tr('PG Physics'),
  };

  String get blurb => switch (id) {
    'neet_ug' => tr('Class 11–12 · Physics, Chemistry, Biology'),
    'jee_main' => tr('Class 11–12 · Physics, Chemistry, Maths'),
    'cuet_ug' => tr('Class 12 · science, maths, humanities and commerce'),
    'cbse_board_exam_12' || 'cbse_board_exam_10' => tr('Board exam practice'),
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
];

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
