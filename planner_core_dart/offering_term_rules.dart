import '../../../curriculum/domain/utils/semester_display_helper.dart';

class OfferingTermRules {
  OfferingTermRules._();

  static int calendarTermOf(int expectedSemester) =>
      SemesterDisplayHelper.calendarSemesterOf(expectedSemester);

  static bool isOfferedIn({
    required int expectedSemester,
    required int currentTerm,
  }) {
    if (currentTerm == 3) return true;
    final term = calendarTermOf(expectedSemester);
    if (term == 3) return true;
    return term == currentTerm;
  }
}
