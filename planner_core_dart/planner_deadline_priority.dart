import 'dart:math';
import '../entities/retake_course_item_entity.dart';
import 'planner_constraint_rules.dart';
import 'planner_capacity_reservations.dart';
import 'planner_slot_guard.dart';
import 'planner_term_key.dart';
import 'retake_graph_builder.dart';
import 'topological_retake_planner_service.dart';
import '../../../../core/rules/study_credit_rules.dart';

/// Kỳ muộn nhất theo một chân trời thử, không phải thời hạn của quy chế.
/// Không tìm được thứ tự không có nghĩa là không tồn tại lịch hợp lệ.
class PlannerDeadlinePriority {
  final Map<int, int> latest;
  final Map<int, List<int>> corequisites;
  final Map<int, int> downstream;
  final int horizon;
  final int variant;
  final List<String> termTitles;
  final Map<int, int>? allowedTerms;
  final Map<int, int> domains;
  final List<int> capacities;

  const PlannerDeadlinePriority._(
    this.latest,
    this.corequisites,
    this.downstream,
    this.horizon,
    this.variant,
    this.termTitles,
    this.allowedTerms,
    this.domains,
    this.capacities,
  );

  static PlannerDeadlinePriority? build(
    RetakePlannerParams input,
    RetakeGraphBuildResult graph, {
    required int horizon,
    required int variant,
    bool reserveCapacity = false,
  }) {
    if (horizon < 1 || horizon > 16 || graph.hasCycle) return null;
    final year = int.tryParse(input.startAcademicYear.split('-').first.trim());
    if (year == null || input.startSemester < 1 || input.startSemester > 3) {
      return null;
    }
    var y = year;
    var term = input.startSemester;
    // Same calendar convention as the existing planner.
    if (term == 3 && !input.hasSummerSemester) {
      term = 1;
      y++;
    }
    final allowed = <int, List<int>>{
      for (final c in graph.processedCourses) c.subjectId: [],
    };
    var totalCapacity = 0;
    final capacities = <int>[];
    final termTitles = <String>[];
    for (var slot = 1; slot <= horizon; slot++) {
      final academicYear = '$y - ${y + 1}';
      termTitles.add(
        term == 3
            ? 'Học kỳ Hè ($academicYear)'
            : 'Học kỳ $term ($academicYear)',
      );
      final cap = term == 3
          ? StudyCreditRules.clampSummerCredits(
              input.maxCreditsSummerSemester,
              cap: input.summerCap,
            )
          : input.configuredMaxCreditsMain;
      totalCapacity += cap;
      capacities.add(cap);
      final current = PlannerSlotGuard.slotOf(
        cohort: input.cohort,
        academicYear: academicYear,
        term: term,
      );
      for (final c in graph.processedCourses) {
        if (input.pinnedFirstTermSubjectIds.contains(c.subjectId) &&
            slot != 1) {
          continue;
        }
        if (c.credits > cap) continue;
        if (PlannerConstraintRules.deferred(
              c.subjectId,
              input.cancelledSubjectIds,
              slot,
            ) ||
            PlannerConstraintRules.unavailable(
              c.subjectId,
              input.unavailableTerms,
              PlannerTermKey.of(academicYear, term),
            ) ||
            !PlannerConstraintRules.offered(
              c,
              input.curriculumSemesterMap,
              term,
            ) ||
            PlannerSlotGuard.tooEarly(
              currentSlot: current,
              courseSemester:
                  input.curriculumSemesterMap[c.subjectId] ??
                  c.recommendedSemester,
              subjectName: c.subjectName,
            )) {
          continue;
        }
        allowed[c.subjectId]!.add(slot);
      }
      if (term == 1 || (term == 2 && input.hasSummerSemester)) {
        term++;
      } else {
        term = 1;
        y++;
      }
    }
    if (graph.processedCourses.fold(0, (n, c) => n + c.credits) >
        totalCapacity) {
      return null;
    }
    if (allowed.values.any((slots) => slots.isEmpty)) return null;
    final latest = {for (final e in allowed.entries) e.key: e.value.last};
    var changed = true;
    var rounds = 0;
    while (changed) {
      changed = false;
      if (++rounds > graph.processedCourses.length * horizon + 1) return null;
      for (final c in graph.processedCourses) {
        for (final edge in [
          for (final p in graph.prerequisiteMap[c.subjectId] ?? <int>[]) (p, 1),
          for (final p in graph.corequisiteMap[c.subjectId] ?? <int>[]) (p, 0),
        ]) {
          final possible = allowed[edge.$1]?.where(
            (t) => t <= latest[c.subjectId]! - edge.$2,
          );
          if (possible == null || possible.isEmpty) return null;
          if (possible.last < latest[edge.$1]!) {
            latest[edge.$1] = possible.last;
            changed = true;
          }
        }
      }
    }
    final domains = {
      for (final e in allowed.entries)
        e.key: e.value
            .where((t) => t <= latest[e.key]!)
            .fold<int>(0, (mask, t) => mask | (1 << (t - 1))),
    };
    final reserved = reserveCapacity
        ? PlannerCapacityReservations.prune(
            domains: domains,
            credits: {
              for (final c in graph.processedCourses) c.subjectId: c.credits,
            },
            capacities: capacities,
          )
        : domains;
    if (reserved == null) return null;
    for (final e in reserved.entries) {
      latest[e.key] = e.value.bitLength;
    }
    final downstream = <int, Set<int>>{};
    for (final c in graph.processedCourses) {
      for (final p in {
        ...?graph.prerequisiteMap[c.subjectId],
        ...?graph.corequisiteMap[c.subjectId],
      }) {
        downstream.putIfAbsent(p, () => {}).add(c.subjectId);
      }
    }
    return PlannerDeadlinePriority._(
      latest,
      graph.corequisiteMap,
      {for (final e in downstream.entries) e.key: e.value.length},
      horizon,
      variant,
      termTitles,
      reserveCapacity ? reserved : null,
      domains,
      capacities,
    );
  }

  String titleOf(int slot) => termTitles[slot - 1];

  bool permits(int id, int slot) =>
      allowedTerms == null || (allowedTerms![id]! & (1 << (slot - 1))) != 0;

  List<RetakeCourseItemEntity> order(
    List<RetakeCourseItemEntity> softOrder,
    Set<int> completed,
    Map<int, RetakeCourseItemEntity> courses,
  ) {
    if (variant >= 4) {
      final shuffled = [...softOrder]..shuffle(Random(variant * 1009));
      final ranks = {
        for (var i = 0; i < shuffled.length; i++) shuffled[i].subjectId: i,
      };
      return shuffled..sort((a, b) {
        final deadline = latest[a.subjectId]!.compareTo(latest[b.subjectId]!);
        return deadline != 0
            ? deadline
            : ranks[a.subjectId]!.compareTo(ranks[b.subjectId]!);
      });
    }
    final rank = {
      for (var i = 0; i < softOrder.length; i++) softOrder[i].subjectId: i,
    };
    int cost(int id) {
      final seen = <int>{};
      void collect(int next) {
        if (completed.contains(next) || !seen.add(next)) return;
        for (final p in corequisites[next] ?? <int>[]) {
          collect(p);
        }
      }

      collect(id);
      return seen.fold(0, (n, c) => n + (courses[c]?.credits ?? 0));
    }

    final costs = {for (final c in softOrder) c.subjectId: cost(c.subjectId)};
    return [...softOrder]..sort((a, b) {
      final deadline = latest[a.subjectId]!.compareTo(latest[b.subjectId]!);
      if (deadline != 0) return deadline;
      final size = costs[a.subjectId]!.compareTo(costs[b.subjectId]!);
      if (variant < 2 && size != 0) return variant == 0 ? -size : size;
      if (variant >= 2) {
        final children = (downstream[b.subjectId] ?? 0).compareTo(
          downstream[a.subjectId] ?? 0,
        );
        if (children != 0) return children;
        if (size != 0) return variant == 2 ? -size : size;
      }
      return rank[a.subjectId]!.compareTo(rank[b.subjectId]!);
    });
  }
}
