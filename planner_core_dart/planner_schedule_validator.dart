import '../../../../core/rules/study_credit_rules.dart';
import '../entities/retake_roadmap_result_entity.dart';
import 'planner_constraint_rules.dart';
import 'planner_slot_guard.dart';
import 'planner_term_key.dart';
import 'topological_retake_planner_service.dart';

/// Shared check of a proposed schedule against the normalized planner inputs.
class PlannerScheduleValidator {
  const PlannerScheduleValidator._();
  static bool Function(RetakeRoadmapResultEntity) forInput(
    RetakePlannerParams p,
  ) {
    final filter = TopologicalRetakePlannerService.filterChoices(p);
    final graph = TopologicalRetakePlannerService.graphFor(
      p.copyWith(targetCourses: filter.kept),
    );
    if (graph.hasCycle) return (_) => false;
    final expected = {for (final c in graph.processedCourses) c.subjectId: c};
    final startYear = int.tryParse(p.startAcademicYear.split('-').first.trim());
    if (startYear == null) return (_) => false;
    final start = p.startSemester == 3 && !p.hasSummerSemester
        ? (startYear + 1) * 3
        : startYear * 3 + p.startSemester - 1;
    return (r) {
      if (!r.dataStatus.isReady || r.isCycleDetected) return false;
      final placed = <int, int>{};
      final selectedBySlot = <int>{};
      var previousSlot = start - 1;
      for (final term in r.semesters) {
        final year = int.tryParse(term.academicYear.split('-').first.trim());
        if (year == null || term.semesterIndex < 1 || term.semesterIndex > 3) {
          return false;
        }
        final slot = year * 3 + term.semesterIndex - 1;
        if (slot < start || slot <= previousSlot || !selectedBySlot.add(slot)) {
          return false;
        }
        previousSlot = slot;
        if (term.semesterIndex == 3 && !p.hasSummerSemester && slot != start) {
          return false;
        }
        final currentSlot = PlannerSlotGuard.slotOf(
          cohort: p.cohort,
          academicYear: term.academicYear,
          term: term.semesterIndex,
        );
        final plannedBefore =
            p.inProgressCredits +
            placed.entries
                .where((e) => e.value < slot)
                .fold<int>(
                  0,
                  (sum, e) => sum + (expected[e.key]?.credits ?? 0),
                );
        var credits = 0;
        for (final c in term.courses) {
          final source = expected[c.subjectId];
          if (source == null ||
              c.credits != source.credits ||
              placed.containsKey(c.subjectId)) {
            return false;
          }
          if (!PlannerConstraintRules.offered(
            source,
            p.curriculumSemesterMap,
            term.semesterIndex,
          )) {
            return false;
          }
          if (PlannerSlotGuard.tooEarly(
            currentSlot: currentSlot,
            courseSemester:
                p.curriculumSemesterMap[source.subjectId] ??
                source.recommendedSemester,
            subjectName: source.subjectName,
          )) {
            return false;
          }
          if (PlannerSlotGuard.belowCreditMilestone(
            accumulatedCredits: p.accumulatedCredits,
            totalProgramCredits: p.totalProgramCredits,
            cohort: p.cohort,
            plannedCredits: plannedBefore,
            subjectCode: source.subjectCode,
            subjectName: source.subjectName,
          )) {
            return false;
          }
          if (slot == start && p.cancelledSubjectIds.contains(c.subjectId)) {
            return false;
          }
          if (PlannerConstraintRules.unavailable(
            c.subjectId,
            p.unavailableTerms,
            PlannerTermKey.of(term.academicYear, term.semesterIndex),
          )) {
            return false;
          }
          placed[c.subjectId] = slot;
          credits += c.credits;
        }
        if (credits >
            (term.semesterIndex == 3
                ? StudyCreditRules.clampSummerCredits(
                    p.maxCreditsSummerSemester,
                    cap: p.summerCap,
                  )
                : p.configuredMaxCreditsMain)) {
          return false;
        }
      }
      for (final e in placed.entries) {
        if (p.pinnedFirstTermSubjectIds.contains(e.key) && e.value != start) {
          return false;
        }
        if (!PlannerConstraintRules.prerequisitesMet(
          graph.prerequisiteMap[e.key] ?? [],
          placed,
          e.value,
        )) {
          return false;
        }
        if ((graph.corequisiteMap[e.key] ?? []).any(
          (id) => placed[id] == null || placed[id]! > e.value,
        )) {
          return false;
        }
      }
      final missing = expected.keys.toSet().difference(placed.keys.toSet());
      final reported = r.unscheduledCourses
          .map((x) => x.course.subjectId)
          .toSet();
      if (missing.length != reported.length || !missing.containsAll(reported)) {
        return false;
      }
      var last = start - 1;
      for (final slot in placed.values) {
        if (slot > last) last = slot;
      }
      var slots = 0;
      for (var at = start; at <= last; at++) {
        if (at % 3 == 2 && !p.hasSummerSemester && at != start) continue;
        slots++;
      }
      if (slots != r.estimatedSemestersCount) return false;
      return true;
    };
  }
}
