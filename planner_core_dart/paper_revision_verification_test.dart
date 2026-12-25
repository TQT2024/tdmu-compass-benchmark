import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tdmu_compass/core/database/app_database.dart';
import 'package:tdmu_compass/features/curriculum/domain/entities/prerequisite_relation_type.dart';
import 'package:tdmu_compass/features/study_plan/domain/entities/planner_relation.dart';
import 'package:tdmu_compass/features/study_plan/domain/entities/retake_roadmap_result_entity.dart';
import 'package:tdmu_compass/features/study_plan/domain/services/planner_schedule_validator.dart';
import 'package:tdmu_compass/features/study_plan/domain/services/topological_retake_planner_service.dart';

import 'planner_generalization_test.dart' show decode;

double _percentile(List<double> sorted, double q) {
  if (sorted.isEmpty) return 0;
  final pos = (sorted.length - 1) * q;
  final lo = pos.floor();
  final hi = pos.ceil();
  if (lo == hi) return sorted[lo];
  return sorted[lo] + (sorted[hi] - sorted[lo]) * (pos - lo);
}

int? _elapsedSlots(RetakeRoadmapResultEntity r, RetakePlannerParams p) {
  final slots = <String, int>{};
  var year = 2026, term = p.startSemester;
  for (var slot = 1; slot <= 16; slot++) {
    slots['$year-${year + 1}:$term'] = slot;
    if (term == 1 || (term == 2 && p.hasSummerSemester)) {
      term++;
    } else {
      term = 1;
      year++;
    }
  }
  var maxSlot = 0;
  for (final s in r.semesters) {
    if (s.courses.isEmpty) continue;
    final key = '${s.academicYear.replaceAll(' ', '')}:${s.semesterIndex}';
    final slot = slots[key];
    if (slot == null) return null;
    if (slot > maxSlot) maxSlot = slot;
  }
  return maxSlot;
}

bool _pinsKept(RetakePlannerParams p, RetakeRoadmapResultEntity r) {
  if (p.pinnedFirstTermSubjectIds.isEmpty) return true;
  if (r.semesters.isEmpty) return false;
  return r.semesters.first.courses
      .map((c) => c.subjectId)
      .toSet()
      .containsAll(p.pinnedFirstTermSubjectIds);
}

String _formatSchedule(RetakeRoadmapResultEntity r) => r.semesters
    .map(
      (s) =>
          '${s.academicYear}:HK${s.semesterIndex}[${s.courses.map((c) => c.subjectCode).join(',')}]',
    )
    .join(' | ');

void main() {
  test(
    'Comment 2: Step 1 (planGreedyBaseline) on 396 locked fresh cases',
    () {
      const folder = 'docs/benchmark/planner-termfill-20261216/fresh';
      final inputs =
          jsonDecode(File('$folder/inputs.json').readAsStringSync()) as Map;
      final oracle =
          jsonDecode(File('$folder/oracle.json').readAsStringSync()) as Map;
      final oracleById = {
        for (final row in (oracle['results'] as List).cast<Map>())
          row['id'] as String: row,
      };
      final cases = (inputs['cases'] as List).cast<Map<String, dynamic>>();
      expect(cases.length, 396);

      // Warmup VM
      final warm = decode(cases.first);
      for (var i = 0; i < 3; i++) {
        TopologicalRetakePlannerService.planGreedyBaseline(warm);
      }

      var validComplete = 0;
      var unscheduledCount = 0;
      var invalidCount = 0;
      var pinViolations = 0;
      var debtFloorViolations = 0;
      var optimal = 0;
      final gaps = <int, int>{};
      final mediansMs = <double>[];
      final sampleImproved = <String>[];

      for (final c in cases) {
        final id = c['id'] as String;
        final p = decode(c);
        final validate = PlannerScheduleValidator.forInput(p);
        final elapsed = <double>[];
        late RetakeRoadmapResultEntity result;
        for (var repeat = 0; repeat < 3; repeat++) {
          final sw = Stopwatch()..start();
          result = TopologicalRetakePlannerService.planGreedyBaseline(p);
          sw.stop();
          elapsed.add(sw.elapsedMicroseconds / 1000.0);
        }
        elapsed.sort();
        mediansMs.add(elapsed[1]);

        final isComplete = result.unscheduledCourses.isEmpty;
        final isValid = validate(result);
        final keepsPins = _pinsKept(p, result);
        final meetsDebt = (result.firstTermDebtShortfall ?? 0) == 0;
        if (!isComplete) unscheduledCount++;
        if (!isValid) invalidCount++;
        if (!keepsPins) pinViolations++;
        if (!meetsDebt) debtFloorViolations++;

        final ok = isComplete && isValid && keepsPins && meetsDebt;
        if (ok) {
          validComplete++;
          final oracleTerms = oracleById[id]!['terms'] as int;
          final terms = _elapsedSlots(result, p)!;
          final gap = terms - oracleTerms;
          gaps[gap] = (gaps[gap] ?? 0) + 1;
          if (gap == 0) {
            optimal++;
          } else if (sampleImproved.length < 10) {
            sampleImproved.add('$id: step1=$terms vs opt=$oracleTerms (gap=$gap)');
          }
        }
      }

      mediansMs.sort();
      final p50 = _percentile(mediansMs, 0.5);
      final p95 = _percentile(mediansMs, 0.95);
      final maxMs = mediansMs.last;
      final pctValid = (validComplete * 100.0 / 396).toStringAsFixed(1);
      final pctOpt = (optimal * 100.0 / 396).toStringAsFixed(1);
      final pctOptValid = validComplete > 0
          ? (optimal * 100.0 / validComplete).toStringAsFixed(1)
          : '0.0';

      stdout.writeln('=== STEP 1 BASELINE ON 396 FRESH CASES ===');
      stdout.writeln('Total cases: 396');
      stdout.writeln('Valid & complete: $validComplete/396 ($pctValid%)');
      stdout.writeln('  unscheduled>0: $unscheduledCount');
      stdout.writeln('  validator fail: $invalidCount');
      stdout.writeln('  pin violations: $pinViolations');
      stdout.writeln('  debt floor violations: $debtFloorViolations');
      stdout.writeln(
        'Optimal vs CP-SAT oracle: $optimal/396 ($pctOpt% of all, $pctOptValid% of valid complete)',
      );
      final sortedGaps = gaps.keys.toList()..sort();
      stdout.writeln(
        'Gap breakdown: ${sortedGaps.map((g) => 'gap=$g:${gaps[g]}').join(', ')}',
      );
      stdout.writeln(
        'Latency (median of 3 repeats, Dart VM): p50=${p50.toStringAsFixed(3)} ms, p95=${p95.toStringAsFixed(3)} ms, max=${maxMs.toStringAsFixed(3)} ms',
      );
      stdout.writeln('Sample suboptimal: ${sampleImproved.join('; ')}');

      expect(cases.length, 396);
    },
    timeout: const Timeout(Duration(minutes: 10)),
  );

  test('Comment 1: Verify 5-course §3.3 example against Step 1 and Step 2', () {
    Subject makeSub(int id, String code, int credits) => Subject(
      subjectId: id,
      subjectCode: code,
      subjectName: 'Học phần $code',
      credits: credits,
      subjectGroup: 'major_core',
      isActive: true,
    );

    final a = makeSub(1, 'A', 2);
    final b = makeSub(2, 'B', 2);
    final c = makeSub(3, 'C', 3);
    final d = makeSub(4, 'D', 4);
    final e = makeSub(5, 'E', 1);
    final subjects = [a, b, c, d, e];

    final params = RetakePlannerParams(
      studentCode: 'EXAMPLE_33',
      studentName: 'Ví dụ mục 3.3',
      cohort: 'D22',
      configuredMaxCreditsMain: 6,
      hasSummerSemester: false,
      targetCourses: subjects,
      debtSubjectIds: const {},
      emptyDebtMeansAllTargets: false,
      allPrerequisites: const [],
      equivalentGroups: const [],
      allSubjectsMap: {for (final s in subjects) s.subjectId: s},
      // Tất cả có cùng kỳ khuyến nghị (3 = cả năm) để Bước 1 ưu tiên theo chuỗi mở khóa rồi tín chỉ;
      // riêng C không mở ở HK2 (chỉ mở HK1).
      curriculumSemesterMap: const {1: 3, 2: 3, 3: 3, 4: 3, 5: 3},
      unavailableTerms: const {
        3: {
          '2026-2027:2',
          '2027-2028:2',
          '2028-2029:2',
          '2029-2030:2',
          '2030-2031:2',
        },
      },
      relations: const [
        PlannerRelation(
          requiredSubjectId: 1,
          subjectId: 2,
          type: PrerequisiteRelationType.prerequisite,
        ),
      ],
      startSemester: 1,
      startAcademicYear: '2026 - 2027',
      remainingYearsAllowed: 4,
      computePacing: false,
    );

    final step1 = TopologicalRetakePlannerService.planGreedyBaseline(params);
    final step2 = TopologicalRetakePlannerService.planInternal(params);

    stdout.writeln('=== §3.3 5-COURSE EXAMPLE ===');
    stdout.writeln(
      'Step 1 (greedy baseline): ${step1.estimatedSemestersCount} terms -> ${_formatSchedule(step1)}',
    );
    stdout.writeln(
      'Step 2 (full hybrid):     ${step2.estimatedSemestersCount} terms, status=${step2.optimalityEvidence?.status.name} (lb=${step2.optimalityEvidence?.lowerBound}, ub=${step2.optimalityEvidence?.upperBound}) -> ${_formatSchedule(step2)}',
    );
    expect(step1.unscheduledCourses, isEmpty);
    expect(step2.unscheduledCourses, isEmpty);
  });
}
