import '../entities/planner_optimality_evidence.dart';
import '../entities/retake_roadmap_result_entity.dart';
import '../entities/retake_semester_bundle_entity.dart';
import '../../../../core/rules/study_credit_rules.dart';
import 'planner_deadline_priority.dart';
import 'planner_exact_search.dart';
import 'planner_schedule_validator.dart';
import 'planner_assignment_repair.dart';
import 'planner_term_fill_search.dart';
import 'topological_retake_planner_service.dart';

class PlannerOptimalityResult {
  final RetakeRoadmapResultEntity roadmap;
  final PlannerOptimalityEvidence evidence;
  const PlannerOptimalityResult(this.roadmap, this.evidence);
}

/// Exact certification of elapsed term count for the already selected courses.
/// The finite model is a relaxation until the full production validator and
/// first-term debt/pin checks accept a leaf. Unknown never means infeasible.
class PlannerOptimalityService {
  const PlannerOptimalityService._();
  static const defaultMaxWorkUnits = 300000;

  static PlannerOptimalityResult improveAndCertify(
    RetakePlannerParams input,
    RetakeRoadmapResultEntity seed, {
    required RetakeRoadmapResultEntity Function(Map<int, int>) buildSchedule,
    int maxWorkUnits = defaultMaxWorkUnits,
    int? improvementWorkUnits,
  }) {
    final improvementUnits = improvementWorkUnits ?? maxWorkUnits ~/ 2;
    var best = seed;
    var lower = 0;
    var hasValidSeed = false;
    var bestValid = false;
    final budget = PlannerExactBudget(maxWorkUnits);
    final termFill = PlannerExactBudget(improvementUnits);
    final improvement = [
      PlannerExactBudget(improvementUnits ~/ 2),
      PlannerExactBudget(improvementUnits ~/ 2),
    ];
    PlannerOptimalityResult finish(PlannerOptimalityStatus status) =>
        PlannerOptimalityResult(
          best,
          PlannerOptimalityEvidence(
            status: status,
            upperBound: best.estimatedSemestersCount,
            lowerBound: lower,
            workUnits:
                budget.used +
                improvement[0].used +
                improvement[1].used +
                termFill.used,
            maxWorkUnits:
                maxWorkUnits + 2 * (improvementUnits ~/ 2) + improvementUnits,
            improvedBy: hasValidSeed
                ? seed.estimatedSemestersCount - best.estimatedSemestersCount
                : 0,
          ),
        );
    final graph = TopologicalRetakePlannerService.graphFor(input);
    final courses = graph.processedCourses;
    final valid = PlannerScheduleValidator.forInput(input);
    bool meetsDebtFloor(RetakeRoadmapResultEntity result) {
      if (input.startSemester == 3 && input.hasSummerSemester) return true;
      if (input.minDebtCreditsFirstTerm <= 0) return true;
      return result.semesters.isNotEmpty &&
          result.semesters.first.courses
                  .where((c) => input.debtSubjectIds.contains(c.subjectId))
                  .fold<int>(0, (n, c) => n + c.credits) >=
              input.minDebtCreditsFirstTerm;
    }

    final year = int.tryParse(input.startAcademicYear.split('-').first.trim());
    final yearPair = RegExp(
      r'^(\d{4})\s*-\s*(\d{4})$',
    ).firstMatch(input.startAcademicYear.trim());
    if (graph.hasCycle ||
        graph.externalRequirements.values.any((ids) => ids.isNotEmpty) ||
        !seed.dataStatus.isReady ||
        seed.isCycleDetected ||
        courses.map((c) => c.subjectId).toSet().length != courses.length ||
        courses.length > 256 ||
        courses.any(
          (c) =>
              c.credits <= 0 ||
              c.missingSyllabus ||
              c.externalRequirementCodes.isNotEmpty,
        ) ||
        year == null ||
        yearPair == null ||
        int.parse(yearPair[2]!) != year + 1 ||
        year < 1900 ||
        input.startSemester < 1 ||
        input.startSemester > 3 ||
        input.configuredMaxCreditsMain <= 0 ||
        seed.estimatedSemestersCount > 16) {
      return finish(PlannerOptimalityStatus.notApplicable);
    }
    if (courses.isEmpty) return finish(PlannerOptimalityStatus.proven);
    bool pinsKept(RetakeRoadmapResultEntity r) =>
        input.pinnedFirstTermSubjectIds.isEmpty ||
        (r.semesters.isNotEmpty &&
            r.semesters.first.courses
                .map((c) => c.subjectId)
                .toSet()
                .containsAll(input.pinnedFirstTermSubjectIds));
    hasValidSeed =
        seed.unscheduledCourses.isEmpty &&
        valid(seed) &&
        meetsDebtFloor(seed) &&
        pinsKept(seed);
    bestValid = hasValidSeed;
    Map<int, int> hintsOf(RetakeRoadmapResultEntity roadmap) {
      final hints = <int, int>{};
      var hintYear = year;
      var hintTerm = input.startSemester;
      if (hintTerm == 3 && !input.hasSummerSemester) {
        hintTerm = 1;
        hintYear++;
      }
      for (var slot = 1; slot <= 16; slot++) {
        for (final term in roadmap.semesters) {
          if (term.academicYear.replaceAll(' ', '') ==
                  '$hintYear-${hintYear + 1}' &&
              term.semesterIndex == hintTerm) {
            for (final c in term.courses) {
              hints[c.subjectId] = slot;
            }
          }
        }
        if (hintTerm == 1 || (hintTerm == 2 && input.hasSummerSemester)) {
          hintTerm++;
        } else {
          hintTerm = 1;
          hintYear++;
        }
      }
      return hints;
    }

    lower = 1;
    final index = {
      for (var i = 0; i < courses.length; i++) courses[i].subjectId: i,
    };
    final edges = <(int, int, int)>[
      for (var i = 0; i < courses.length; i++) ...[
        for (final p in graph.prerequisiteMap[courses[i].subjectId] ?? <int>[])
          (index[p]!, i, 1),
        for (final p in graph.corequisiteMap[courses[i].subjectId] ?? <int>[])
          (index[p]!, i, 0),
      ],
    ];

    bool rebuiltAccepted(RetakeRoadmapResultEntity rebuilt, int horizon) =>
        rebuilt.unscheduledCourses.isEmpty &&
        valid(rebuilt) &&
        meetsDebtFloor(rebuilt) &&
        pinsKept(rebuilt) &&
        rebuilt.estimatedSemestersCount <= horizon;

    ({PlannerExactStatus status, Map<int, int>? assignment}) solveAt(
      int horizon,
      PlannerExactBudget work,
      Map<int, int> hints, {
      bool heaviestFirst = false,
      bool byTerm = false,
    }) {
      final model = PlannerDeadlinePriority.build(
        input,
        graph,
        horizon: horizon,
        variant: 0,
      );
      // All null exits after the input checks above are necessary infeasibility
      // conditions (capacity, allowed term, or predecessor latest term).
      if (model == null) {
        return (status: PlannerExactStatus.infeasible, assignment: null);
      }
      Map<int, int>? winningAssignment;
      final search = PlannerExactSearch(
        credits: [for (final c in courses) c.credits],
        capacities: model.capacities,
        edges: edges,
        preferredSlots: [for (final c in courses) hints[c.subjectId] ?? 0],
        budget: work,
        heaviestFirst: heaviestFirst,
        accept: (assigned) {
          final assignment = {
            for (var i = 0; i < courses.length; i++)
              courses[i].subjectId: assigned[i],
          };
          // Materialize the complete assignment directly: heuristic ordering
          // failures must never discard a valid leaf and create a false proof.
          var y = year;
          var term = input.startSemester;
          if (term == 3 && !input.hasSummerSemester) {
            term = 1;
            y++;
          }
          final terms = <RetakeSemesterBundleEntity>[];
          var last = 0;
          for (final slot in assigned) {
            if (slot > last) last = slot;
          }
          for (var slot = 1; slot <= last; slot++) {
            terms.add(
              RetakeSemesterBundleEntity(
                semesterIndex: term,
                academicYear: '$y - ${y + 1}',
                semesterTitle: 'Học kỳ $term ($y - ${y + 1})',
                isSummer: term == 3,
                maxCreditsAllowed: term == 3
                    ? StudyCreditRules.clampSummerCredits(
                        input.maxCreditsSummerSemester,
                        cap: input.summerCap,
                      )
                    : input.configuredMaxCreditsMain,
                courses: [
                  for (var i = 0; i < courses.length; i++)
                    if (assigned[i] == slot) courses[i],
                ],
              ),
            );
            if (term == 1 || (term == 2 && input.hasSummerSemester)) {
              term++;
            } else {
              term = 1;
              y++;
            }
          }
          final candidate = seed.copyWith(
            semesters: terms,
            estimatedSemestersCount: last,
            unscheduledCourses: const [],
          );
          if (candidate.isCycleDetected ||
              candidate.unscheduledCourses.isNotEmpty ||
              candidate.estimatedSemestersCount > horizon ||
              !valid(candidate) ||
              !meetsDebtFloor(candidate)) {
            return false;
          }
          final placed = {
            for (final s in candidate.semesters)
              for (final c in s.courses) c.subjectId,
          };
          if (placed.length != courses.length ||
              (input.pinnedFirstTermSubjectIds.isNotEmpty &&
                  !candidate.semesters.first.courses
                      .map((c) => c.subjectId)
                      .toSet()
                      .containsAll(input.pinnedFirstTermSubjectIds))) {
            return false;
          }
          winningAssignment = assignment;
          return true;
        },
      );
      final domains = [for (final c in courses) model.domains[c.subjectId]!];
      if (byTerm) {
        final found = PlannerTermFillSearch.find(
          domains: domains,
          credits: search.credits,
          capacities: model.capacities,
          edges: edges,
          budget: work,
          accept: search.accept,
        );
        return (
          status: found == null
              ? PlannerExactStatus.unknown
              : PlannerExactStatus.feasible,
          assignment: winningAssignment,
        );
      }
      var status = search.solve(domains);
      final repaired = status == PlannerExactStatus.unknown
          ? PlannerAssignmentRepair.find(
              domains: domains,
              credits: [for (final c in courses) c.credits],
              capacities: model.capacities,
              edges: edges,
              preferred: [for (final c in courses) hints[c.subjectId] ?? 0],
              debt: {
                for (var i = 0; i < courses.length; i++)
                  if (input.debtSubjectIds.contains(courses[i].subjectId)) i,
              },
              debtFloor: input.startSemester == 3 && input.hasSummerSemester
                  ? 0
                  : input.minDebtCreditsFirstTerm,
              accept: search.accept,
            )
          : null;
      if (repaired != null) status = PlannerExactStatus.feasible;
      return (status: status, assignment: winningAssignment);
    }

    final seedHints = hintsOf(seed);
    final lastHorizon = hasValidSeed ? best.estimatedSemestersCount - 1 : 16;
    var undecided = 0;
    for (var horizon = 1; horizon <= lastHorizon; horizon++) {
      if (!budget.take()) {
        undecided = horizon;
        break;
      }
      final solved = solveAt(horizon, budget, seedHints);
      if (solved.status == PlannerExactStatus.unknown) {
        undecided = horizon;
        break;
      }
      if (solved.status == PlannerExactStatus.feasible) {
        final rebuilt = buildSchedule(solved.assignment!);
        // A materialization failure says nothing about infeasibility.
        if (!rebuiltAccepted(rebuilt, horizon)) {
          return finish(PlannerOptimalityStatus.notApplicable);
        }
        best = rebuilt;
        lower = best.estimatedSemestersCount;
        return finish(PlannerOptimalityStatus.proven);
      }
      lower = horizon + 1;
    }
    if (undecided == 0) {
      return finish(
        hasValidSeed
            ? PlannerOptimalityStatus.proven
            : PlannerOptimalityStatus.notApplicable,
      );
    }
    // The lower bound is stuck at an undecided horizon. Use a separate budget
    // to lower the upper bound; each accepted schedule is rebuilt and validated.
    // Feasibility is monotone in the horizon, so an exhausted infeasible
    // horizon also raises the lower bound.
    var target = hasValidSeed ? best.estimatedSemestersCount - 1 : 16;
    while (target >= undecided) {
      var solved = (
        status: PlannerExactStatus.unknown,
        assignment: null as Map<int, int>?,
      );
      for (var strategy = 0; strategy < 2; strategy++) {
        // The default order already ran at the undecided horizon.
        if (target == undecided && strategy == 0) continue;
        if (!improvement[strategy].take()) continue;
        solved = solveAt(
          target,
          improvement[strategy],
          hintsOf(best),
          heaviestFirst: strategy == 1,
        );
        if (solved.status != PlannerExactStatus.unknown) break;
      }
      if (solved.status == PlannerExactStatus.unknown && termFill.take()) {
        solved = solveAt(target, termFill, hintsOf(best), byTerm: true);
      }
      if (solved.status == PlannerExactStatus.feasible) {
        final rebuilt = buildSchedule(solved.assignment!);
        if (!rebuiltAccepted(rebuilt, target)) break;
        best = rebuilt;
        bestValid = true;
        target = best.estimatedSemestersCount - 1;
        continue;
      }
      if (solved.status == PlannerExactStatus.infeasible) {
        lower = target + 1;
      }
      break;
    }
    if (!bestValid) return finish(PlannerOptimalityStatus.notApplicable);
    return finish(
      lower >= best.estimatedSemestersCount
          ? PlannerOptimalityStatus.proven
          : PlannerOptimalityStatus.budgetExhausted,
    );
  }
}
