import '../entities/retake_course_item_entity.dart';
import 'offering_term_rules.dart';

/// Ràng buộc xếp một kỳ dùng chung; không quyết định thứ tự ưu tiên.
/// Loại quan hệ và lịch sử đã được RetakeGraphBuilder chuẩn hóa trước đó.
class PlannerConstraintRules {
  const PlannerConstraintRules._();

  static bool prerequisitesMet(
    Iterable<int> requiredIds,
    Map<int, int> scheduled,
    int slot,
  ) =>
      requiredIds.every((id) => scheduled[id] != null && scheduled[id]! < slot);

  static bool offered(
    RetakeCourseItemEntity course,
    Map<int, int> semesters,
    int term,
  ) => OfferingTermRules.isOfferedIn(
    expectedSemester: semesters[course.subjectId] ?? course.recommendedSemester,
    currentTerm: term,
  );

  static bool deferred(int id, Set<int> cancelled, int slot) =>
      slot == 1 && cancelled.contains(id);

  static bool unavailable(
    int id,
    Map<int, Set<String>> unavailableTerms,
    String termKey,
  ) => unavailableTerms[id]?.contains(termKey) ?? false;

  static bool corequisitesMet(
    Iterable<int> requiredIds,
    Set<int> scheduled,
    Set<int> selected,
  ) => requiredIds.every(
    (id) => scheduled.contains(id) || selected.contains(id),
  );

  static bool fitsLoad(int used, int additional, int limit) =>
      used + additional <= limit;
}
