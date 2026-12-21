import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/features/exams/exam_api.dart';
import 'package:outstagram/features/feed/likes_sheet.dart';

import 'social_basics_test.dart' show Router, apiWith;
import 'package:outstagram/features/tutor/models.dart';

void main() {
  const books = [
    Skill(skill: 'physics', title: 'Physics'),
    Skill(skill: 'accountancy-senior-secondary', title: 'Accountancy Senior Secondary'),
    Skill(skill: 'physics-senior-secondary', title: 'Physics Senior Secondary'),
    Skill(skill: 'upsc-polity', title: 'Polity'),
  ];

  test('a physics chat shows physics books; other subjects wait behind "More books"', () {
    final r = relatedSkills(books, ['physics']);
    expect(r.shown.map((s) => s.skill), ['physics', 'physics-senior-secondary']);
    expect(r.hidden, 2);
    final all = relatedSkills(books, ['physics'], all: true);
    expect(all.shown.length, 4);
    expect(all.hidden, 0);
  });

  test('no chosen book yet: everything is listed', () {
    expect(relatedSkills(books, const []).shown.length, 4);
  });

  test('review status carries the equation cards due', () {
    final st = ReviewStatus.fromJson({'tracked': 3, 'due': 1}, recall: {'due': 2}, equations: {'due': 5});
    expect(st.mistakesDue, 2);
    expect(st.equationsDue, 5);
    expect(ReviewStatus.fromJson({'tracked': 0, 'due': 0}).equationsDue, 0);
  });

  test('likers come from GET /posts/{id}/likes/{page}', () async {
    final r = Router({
      'GET /posts/p1/likes/1': (200, [
        {'post_id': 'p1', 'liker_user_id': 2, 'liker_username': 'meera', 'datetime_liked': '2026-12-22T10:00:00'},
      ]),
    });
    expect(await fetchLikers(apiWith(r), 'p1', 1), ['meera']);
  });
}
