import 'package:flutter_test/flutter_test.dart';
import 'package:smartlabkit_mobile/core/models.dart';
import 'package:smartlabkit_mobile/features/teams/team_screens.dart';

ClassInfo _class(String code, String semester) => ClassInfo({
      'classId': code,
      'classCode': code,
      'courseCode': 'IOT102',
      'courseName': 'IoT',
      'semesterCode': semester,
      'currentStudents': 10,
      'maxStudents': 30,
    });

/// Semesters starting [monthsAgo] months before today; the one at 1 month ago is running today.
SemesterDates _dates(Map<String, int> monthsAgo) {
  final now = DateTime.now();
  final starts = {
    for (final e in monthsAgo.entries) e.key: DateTime(now.year, now.month - e.value, 1),
  };
  final newestFirst = starts.keys.toList()..sort((a, b) => starts[b]!.compareTo(starts[a]!));
  return (
    current: {for (final e in monthsAgo.entries) if (e.value == 1) e.key},
    started: {for (final e in monthsAgo.entries) if (e.value >= 0) e.key},
    newestFirst: newestFirst,
    starts: starts,
  );
}

void main() {
  final dates = _dates({'FA26': -2, 'SU26': 1, 'SP26': 5, 'FA25': 9, 'SU25': 14, 'SP25': 20});
  // API order is not newest first, to check the sort.
  final classes = [
    _class('A1', 'SP25'),
    _class('B1', 'SU26'),
    _class('C1', 'FA25'),
    _class('D1', 'SU25'),
    _class('E1', 'FA26'),
    _class('F1', 'SU26'),
    _class('G1', 'SP26'),
  ];

  test('pills: All, recent semesters newest first, then Older', () {
    final view = semesterView(classes, dates, null);
    expect(view.pills, [kAllSemestersPill, 'FA26', 'SU26', 'SP26', 'FA25', kOlderSemestersPill]);
  });

  test('opens on the semester running today', () {
    final view = semesterView(classes, dates, null);
    expect(view.shown, 'SU26');
    expect(view.grouped, isNull);
    expect(classesOf(classes, view).map((c) => c.classCode), ['B1', 'F1']);
  });

  test('All lists only recent semesters, grouped', () {
    final view = semesterView(classes, dates, kAllSemestersPill);
    expect(view.grouped, ['FA26', 'SU26', 'SP26', 'FA25']);
    expect(classesOf(classes, view).map((c) => c.classCode).toSet(), {'B1', 'C1', 'E1', 'F1', 'G1'});
  });

  test('Older holds semesters started more than a year ago', () {
    final view = semesterView(classes, dates, kOlderSemestersPill);
    expect(view.grouped, ['SU25', 'SP25']);
    expect(classesOf(classes, view).map((c) => c.classCode).toSet(), {'A1', 'D1'});
  });

  test('a pick that no longer exists falls back to the current semester', () {
    expect(semesterView(classes, dates, 'XX99').shown, 'SU26');
  });

  test('only old classes: opens on Older, no All pill', () {
    final old = [_class('A1', 'SP25'), _class('D1', 'SU25')];
    final view = semesterView(old, dates, null);
    expect(view.pills, [kOlderSemestersPill]);
    expect(view.shown, kOlderSemestersPill);
  });

  test('without semester dates: API order, every semester counts as recent', () {
    final view = semesterView(classes, null, null);
    expect(view.pills.first, kAllSemestersPill);
    expect(view.pills, isNot(contains(kOlderSemestersPill)));
    expect(view.shown, 'SP25');
  });
}
