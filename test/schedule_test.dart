import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:outstagram/features/schedule/schedule_api.dart';
import 'package:outstagram/features/schedule/schedule_screen.dart';
import 'package:outstagram/features/streak/streak_api.dart';

void main() {
  final planJson = {
    'id': 3,
    'title': 'NEET Biology practice',
    'exam': {'kind': 'group', 'ref': 'neet_ug_biology', 'count': 25, 'minutes': 30},
    'weekdays': [0, 2, 4],
    'time': '07:30',
    'tz': 'Asia/Kolkata',
    'offline': true,
    'post_missed': true,
    'active': true,
    'summary': 'on Mon, Wed, Fri at 7:30 AM',
    'next_day': '2026-12-09',
    'today_scheduled': true,
    'today': {'status': 'done', 'questions': 8},
    'history': [
      {'day': '2026-12-07', 'status': 'purple', 'questions': 25, 'post_id': null},
      {'day': '2026-12-05', 'status': 'delayed', 'questions': 0, 'post_id': 'p1'},
    ],
  };

  test('ExamPlan parses the server shape', () {
    final p = ExamPlan.fromJson(planJson);
    expect(p.id, 3);
    expect(p.weekdays, [0, 2, 4]);
    expect((p.hour, p.minute), (7, 30));
    expect(p.todayStatus, 'done');
    expect(p.todayQuestions, 8);
    expect(p.history.map((d) => d.status), ['purple', 'delayed']);
    expect(p.exam['count'], 25);
    // older server: no `exams` -> the one exam, today because today is a plan day
    expect(p.allExams.single['ref'], 'neet_ug_biology');
    expect(p.examsToday.single['ref'], 'neet_ug_biology');
    expect(p.daysOf(p.exam), [0, 2, 4]);
  });

  test('ExamPlan with several exams, each on its own days', () {
    final p = ExamPlan.fromJson({
      ...planJson,
      'exams': [
        {'kind': 'group', 'ref': 'neet_ug_physics', 'title': 'Physics', 'count': 20, 'days': [0, 4]},
        {'kind': 'group', 'ref': 'neet_ug_chemistry', 'title': 'Chemistry', 'count': 20, 'days': [2]},
        {'kind': 'review', 'ref': '', 'title': 'Daily review'},
      ],
      'today_exams': [
        {'kind': 'group', 'ref': 'neet_ug_physics', 'title': 'Physics', 'count': 20, 'days': [0, 4]},
        {'kind': 'review', 'ref': '', 'title': 'Daily review'},
      ],
    });
    expect(p.allExams.length, 3);
    expect(p.examsToday.map((e) => e['ref']), ['neet_ug_physics', '']);
    expect(p.daysOf(p.allExams[1]), [2]);
    expect(p.daysOf(p.allExams[2]), [0, 2, 4]);
    expect(planExamLabel(p.allExams[0]), 'Physics · 20 questions');
    expect(planExamLabel(p.allExams[2]), 'Daily review');
  });

  test('purple block and purple_update ride on the streak JSON', () {
    final s = StreakStatus.fromJson({
      'current': 4,
      'purple': {
        'current': 2, 'longest': 6, 'min_questions': 21, 'scheduled_today': true, 'today_questions': 8,
        'today_purple': false, 'freeze_every': 5, 'has_schedules': true,
      },
      'purple_update': {'current': 3, 'today_questions': 22, 'needed': 21, 'reached': true, 'freeze_earned': false},
    });
    expect(s.purple!.current, 2);
    expect(s.purple!.todayQuestions, 8);
    expect(s.purpleUpdate!.reached, isTrue);
    expect(StreakStatus.fromJson({'current': 1}).purple, isNull);
  });

  testWidgets('PurpleStreakCard shows the count and today\'s progress', (t) async {
    await t.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: PurpleStreakCard(
          status: PurpleStatus(current: 3, longest: 5, minQuestions: 21, scheduledToday: true, todayQuestions: 7,
              todayPurple: false, freezeEvery: 5, hasSchedules: true),
        ),
      ),
    ));
    expect(find.text('3 purple days'), findsOneWidget);
    expect(find.text('Today: 7/21 questions'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });
}
