import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/features/exams/exam_api.dart';
import 'package:outstagram/features/exams/tracks.dart';

void main() {
  test('groups map to their exam track (longest prefix)', () {
    expect(trackOfGroup('neet_ug_biology')?.id, 'neet_ug');
    expect(trackOfGroup('cbse_board_exam_10_social_science')?.id, 'cbse_board_exam_10');
    expect(trackOfGroup('cbse_board_exam_12_maths')?.id, 'cbse_board_exam_12');
    expect(trackOfGroup('pg_physics')?.id, 'pg_physics');
    expect(trackOfGroup('something_else'), isNull);
  });

  test('unknown or missing exam_track falls back to PG physics', () {
    expect(trackById(null).id, 'pg_physics');
    expect(trackById('mbbs').id, 'pg_physics');
    expect(trackById('jee_main').school, isTrue);
    expect(pgTrack.school, isFalse);
  });

  test('Class 12 humanities and commerce subjects', () {
    final cuet = trackById('cuet_ug');
    expect(cuet.subjects, contains('cuet_ug_political_science'));
    expect(cuet.subjectName('cuet_ug_political_science'), 'Political Science');
    expect(trackById('cbse_board_exam_12').subjects, contains('cbse_board_exam_12_accountancy'));
    expect(trackOfGroup('cuet_ug_sociology')?.id, 'cuet_ug');
  });

  test('past papers stay in their own track', () {
    expect(paperFitsTrack(pgTrack, 'GATE_PH'), isTrue);
    expect(paperFitsTrack(pgTrack, 'UPSC_CSE'), isFalse);
    expect(paperFitsTrack(pgTrack, 'NEET_UG'), isFalse);
    expect(paperFitsTrack(trackById('upsc_cse'), 'UPSC_CSE'), isTrue);
    expect(paperFitsTrack(trackById('upsc_cse'), 'GATE_PH'), isFalse);
    expect(paperFitsTrack(trackById('jee_main'), 'JEE_ADV'), isTrue);
    for (final id in trackPaperExams.keys) {
      expect(trackById(id).id, id); // a typo here would hide a track's papers
    }
  });

  test('subject names', () {
    final t = trackById('cbse_board_exam_10');
    expect(t.subjects.map(t.subjectName).toList(), ['Science', 'Maths', 'Social Science']);
  });

  test('server preset parsing', () {
    final p = ServerPreset.fromJson({
      'preset_id': 'abc',
      'name': 'NEET UG · Mini Mock (40 min)',
      'description': '40 questions',
      'group': 'neet_ug_biology',
      'duration_minutes': 40,
    });
    expect(p.id, 'abc');
    expect(p.durationMinutes, 40);
    expect(trackOfGroup(p.group)?.id, 'neet_ug');
  });
}
