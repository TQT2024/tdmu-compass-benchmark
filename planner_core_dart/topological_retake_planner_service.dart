import 'package:tdmu_compass/core/academic/condition_subject_classifier.dart';
import 'package:tdmu_compass/core/database/app_database.dart';
import 'package:tdmu_compass/core/rules/study_credit_rules.dart';
import 'package:tdmu_compass/features/equivalent_subjects/domain/entities/equivalent_group_entity.dart';
import '../entities/retake_course_item_entity.dart';
import '../entities/retake_roadmap_extras.dart';
import '../entities/retake_roadmap_result_entity.dart';
import '../entities/retake_semester_bundle_entity.dart';
import 'minimum_debt_credits_pacing_service.dart';
import 'retake_graph_builder.dart';
import 'planner_constraint_rules.dart';
import 'planner_term_key.dart';
import 'planner_relation_builder.dart';
import 'advisor_course_priority.dart';
import 'planner_slot_guard.dart';
import 'planner_deadline_priority.dart';
import 'planner_schedule_validator.dart';
import 'planner_optimality_service.dart';
export 'priority_weights.dart';
import 'priority_weights.dart';
export 'choice_group_rules.dart';
import 'choice_group_rules.dart';
import '../../../academic_warning/domain/services/study_duration_evaluator.dart';
import '../entities/planner_relation.dart';
import '../../../curriculum/domain/entities/prerequisite_relation_type.dart';
import '../../../../core/localization/formatters/number_formatter.dart';

/// Dữ liệu đầu vào để tính toán lộ trình gợi ý học lại (dễ dàng truyền qua Isolate)
class RetakePlannerParams {
  final Map<String, Object?> academicContext;
  final String? sourceFingerprint;
  final String studentCode;
  final String studentName;
  final String cohort;
  final bool isWarningActive;
  final String? warningLevelText;
  final int
  configuredMaxCreditsMain; // Tín chỉ tối đa kỳ chính sinh viên tự cấu hình
  final bool hasSummerSemester;
  final int maxCreditsSummerSemester;
  final int? summerMaxCredits;

  int get summerCap => summerMaxCredits ?? StudyCreditRules.summerMaxCredits;
  final List<Subject>
  targetCourses; // Các môn nợ hoặc cần học (đã loại trừ GDTC/GDQP)
  /// subjectId của môn tự chọn theo CTĐT; chỉ để hiển thị ghi chú, không đổi cách xếp.
  final Set<int> electiveSubjectIds;

  /// subjectId -> cờ "có đề cương" của CTĐT; chỉ để gắn nhãn dữ liệu, không đổi cách xếp.
  final Map<int, bool> syllabusBySubjectId;
  final Set<int>
  debtSubjectIds; // subjectId thuộc diện nợ thật trong targetCourses; còn lại là môn mới theo CTĐT
  /// Legacy callers omit debt IDs to mean every target is debt.
  final bool emptyDebtMeansAllTargets;
  final List<Prerequisite> allPrerequisites;
  final List<EquivalentGroupEntity> equivalentGroups;
  final Map<int, Subject> allSubjectsMap;
  final Map<int, int>
  curriculumSemesterMap; // subjectId -> recommended semester in curriculum
  final Set<int> cancelledSubjectIds; // Các môn sinh viên bấm "Tạm hoãn kỳ này"

  /// subjectId -> các kỳ (PlannerTermKey) sinh viên cho biết môn không mở lớp.
  final Map<int, Set<String>> unavailableTerms;
  final int startSemester; // 1: Kỳ 1, 2: Kỳ 2
  final String startAcademicYear; // Ví dụ: "2024 - 2025"
  final double remainingYearsAllowed; // Thời gian đào tạo tối đa còn lại
  final double? standardYears; // Thời gian đào tạo chuẩn; null nếu chưa rõ
  final double?
  remainingYearsStandard; // Thời gian chuẩn còn lại; null nếu chưa rõ
  final bool computePacing; // Tự động tính chỉ tiêu tín chỉ nợ tối thiểu kỳ này
  final List<PlannerRelation>? relations;
  final Set<int> passedSubjectIds;
  final Set<int> takenSubjectIds;
  final bool inferPracticeCorequisites;
  final PriorityWeights priorityWeights;

  /// Nhóm "chọn N trong nhóm"; môn vượt số cần học không được xếp.
  final List<ChoiceGroupRule> choiceGroups;

  /// Môn đang học kỳ hiện tại (tính là đã chọn trong nhóm tự chọn).
  final Set<int> inProgressSubjectIds;

  /// Validated student additions to keep in the first planned term.
  final Set<int> pinnedFirstTermSubjectIds;

  /// Sàn tín chỉ mỗi kỳ chính theo quy chế; null nếu chưa rõ.
  final int? minCreditsMain;

  final int minDebtCreditsFirstTerm;

  final List<String> pendingConditionCourses;

  final int? accumulatedCredits;
  final int? totalProgramCredits;

  const RetakePlannerParams({
    this.academicContext = const {},
    this.sourceFingerprint,
    required this.studentCode,
    required this.studentName,
    required this.cohort,
    this.isWarningActive = false,
    this.warningLevelText,
    this.configuredMaxCreditsMain = StudyCreditRules.defaultTargetMainCredits,
    this.hasSummerSemester = false,
    this.maxCreditsSummerSemester = StudyCreditRules.summerMaxCredits,
    this.summerMaxCredits,
    required this.targetCourses,
    this.debtSubjectIds = const {},
    this.emptyDebtMeansAllTargets = true,
    this.electiveSubjectIds = const {},
    this.syllabusBySubjectId = const {},
    required this.allPrerequisites,
    required this.equivalentGroups,
    required this.allSubjectsMap,
    this.curriculumSemesterMap = const {},
    this.cancelledSubjectIds = const {},
    this.unavailableTerms = const {},
    this.startSemester = 1,
    this.startAcademicYear = '2024 - 2025',
    this.remainingYearsAllowed = 2.0,
    this.standardYears,
    this.remainingYearsStandard,
    this.computePacing = true,
    this.relations,
    this.passedSubjectIds = const {},
    this.takenSubjectIds = const {},
    this.inferPracticeCorequisites = false,
    this.priorityWeights = PriorityWeights.standard,
    this.choiceGroups = const [],
    this.inProgressSubjectIds = const {},
    this.pinnedFirstTermSubjectIds = const {},
    this.minCreditsMain,
    this.minDebtCreditsFirstTerm = 0,
    this.pendingConditionCourses = const [],
    this.accumulatedCredits,
    this.totalProgramCredits,
  });

  int get inProgressCredits => inProgressSubjectIds.fold<int>(0, (sum, id) {
    final subject = allSubjectsMap[id];
    if (subject == null ||
        ConditionSubjectClassifier.isConditionSubject(
          subjectCode: subject.subjectCode,
          subjectName: subject.subjectName,
          subjectGroup: subject.subjectGroup,
        )) {
      return sum;
    }
    return sum + subject.credits;
  });

  RetakePlannerParams copyWith({
    Map<String, Object?>? academicContext,
    String? sourceFingerprint,
    String? studentCode,
    String? studentName,
    String? cohort,
    bool? isWarningActive,
    String? warningLevelText,
    int? configuredMaxCreditsMain,
    bool? hasSummerSemester,
    int? maxCreditsSummerSemester,
    int? summerMaxCredits,
    List<Subject>? targetCourses,
    Set<int>? debtSubjectIds,
    bool? emptyDebtMeansAllTargets,
    Set<int>? electiveSubjectIds,
    Map<int, bool>? syllabusBySubjectId,
    List<Prerequisite>? allPrerequisites,
    List<EquivalentGroupEntity>? equivalentGroups,
    Map<int, Subject>? allSubjectsMap,
    Map<int, int>? curriculumSemesterMap,
    Set<int>? cancelledSubjectIds,
    Map<int, Set<String>>? unavailableTerms,
    int? startSemester,
    String? startAcademicYear,
    double? remainingYearsAllowed,
    double? standardYears,
    double? remainingYearsStandard,
    bool? computePacing,
    List<PlannerRelation>? relations,
    Set<int>? passedSubjectIds,
    Set<int>? takenSubjectIds,
    bool? inferPracticeCorequisites,
    PriorityWeights? priorityWeights,
    List<ChoiceGroupRule>? choiceGroups,
    Set<int>? inProgressSubjectIds,
    Set<int>? pinnedFirstTermSubjectIds,
    int? minCreditsMain,
    int? minDebtCreditsFirstTerm,
    List<String>? pendingConditionCourses,
    int? accumulatedCredits,
    int? totalProgramCredits,
  }) {
    return RetakePlannerParams(
      academicContext: academicContext ?? this.academicContext,
      sourceFingerprint: sourceFingerprint ?? this.sourceFingerprint,
      studentCode: studentCode ?? this.studentCode,
      studentName: studentName ?? this.studentName,
      cohort: cohort ?? this.cohort,
      isWarningActive: isWarningActive ?? this.isWarningActive,
      warningLevelText: warningLevelText ?? this.warningLevelText,
      configuredMaxCreditsMain:
          configuredMaxCreditsMain ?? this.configuredMaxCreditsMain,
      hasSummerSemester: hasSummerSemester ?? this.hasSummerSemester,
      maxCreditsSummerSemester:
          maxCreditsSummerSemester ?? this.maxCreditsSummerSemester,
      summerMaxCredits: summerMaxCredits ?? this.summerMaxCredits,
      targetCourses: targetCourses ?? this.targetCourses,
      debtSubjectIds: debtSubjectIds ?? this.debtSubjectIds,
      emptyDebtMeansAllTargets:
          emptyDebtMeansAllTargets ?? this.emptyDebtMeansAllTargets,
      electiveSubjectIds: electiveSubjectIds ?? this.electiveSubjectIds,
      syllabusBySubjectId: syllabusBySubjectId ?? this.syllabusBySubjectId,
      allPrerequisites: allPrerequisites ?? this.allPrerequisites,
      equivalentGroups: equivalentGroups ?? this.equivalentGroups,
      allSubjectsMap: allSubjectsMap ?? this.allSubjectsMap,
      curriculumSemesterMap:
          curriculumSemesterMap ?? this.curriculumSemesterMap,
      cancelledSubjectIds: cancelledSubjectIds ?? this.cancelledSubjectIds,
      unavailableTerms: unavailableTerms ?? this.unavailableTerms,
      startSemester: startSemester ?? this.startSemester,
      startAcademicYear: startAcademicYear ?? this.startAcademicYear,
      remainingYearsAllowed:
          remainingYearsAllowed ?? this.remainingYearsAllowed,
      standardYears: standardYears ?? this.standardYears,
      remainingYearsStandard:
          remainingYearsStandard ?? this.remainingYearsStandard,
      computePacing: computePacing ?? this.computePacing,
      relations: relations ?? this.relations,
      passedSubjectIds: passedSubjectIds ?? this.passedSubjectIds,
      takenSubjectIds: takenSubjectIds ?? this.takenSubjectIds,
      inferPracticeCorequisites:
          inferPracticeCorequisites ?? this.inferPracticeCorequisites,
      priorityWeights: priorityWeights ?? this.priorityWeights,
      choiceGroups: choiceGroups ?? this.choiceGroups,
      inProgressSubjectIds: inProgressSubjectIds ?? this.inProgressSubjectIds,
      pinnedFirstTermSubjectIds:
          pinnedFirstTermSubjectIds ?? this.pinnedFirstTermSubjectIds,
      minCreditsMain: minCreditsMain ?? this.minCreditsMain,
      minDebtCreditsFirstTerm:
          minDebtCreditsFirstTerm ?? this.minDebtCreditsFirstTerm,
      pendingConditionCourses:
          pendingConditionCourses ?? this.pendingConditionCourses,
      accumulatedCredits: accumulatedCredits ?? this.accumulatedCredits,
      totalProgramCredits: totalProgramCredits ?? this.totalProgramCredits,
    );
  }
}

/// Lõi thuật toán Sắp xếp Topo (Topological Sort) kết hợp:
/// 1. Ưu tiên kỳ khuyến nghị sớm; cùng kỳ xét chuỗi kiến thức GVHD D22.
/// 2. Phá hòa bằng điểm mở khóa, tên và mã môn.
/// 3. Mức tải kỳ chính theo mục tiêu của sinh viên; kỳ hè tối đa 8 TC.
/// 4. Ràng buộc chu kỳ học kỳ chẵn / lẻ theo Khung CTĐT.
/// 5. Đảm bảo môn phụ thuộc luôn ở sau môn tiên quyết.
/// 6. Xử lý "Tạm hoãn môn" do sinh viên chỉ định.
class TopologicalRetakePlannerService {
  static const implementationVersion = 'hybrid-termfill-2026-12-16';

  /// Hàm chạy thuật toán đầy đủ bao gồm tính toán chỉ tiêu tín chỉ nợ tối thiểu
  static RetakeRoadmapResultEntity planRoadmap(RetakePlannerParams params) {
    final roadmap = planInternal(params);
    if (!params.computePacing ||
        roadmap.isCycleDetected ||
        roadmap.totalDebtCredits == 0) {
      return roadmap;
    }

    final pacing = MinimumDebtCreditsPacingService.calculatePacing(
      params,
      planner: planInternal,
    );

    return roadmap.copyWith(
      minimumDebtCreditsThisTerm: pacing.minimumDebtCredits,
      isImpossibleWithinMaxDuration: pacing.isImpossible,
      minimumDebtCreditsOnTime: pacing.minimumDebtCreditsOnTime,
      isImpossibleOnTime: pacing.isImpossibleOnTime,
      standardStudyYears: params.standardYears,
      remainingStandardYears: params.remainingYearsStandard,
      urgentWarningMessage:
          roadmap.urgentWarningMessage ??
          (pacing.isImpossible ? pacing.statusMessage : null),
    );
  }

  /// Lọc nhóm tự chọn, xếp lộ trình, rồi đánh dấu kỳ dưới sàn tín chỉ.
  static RetakeRoadmapResultEntity planInternal(RetakePlannerParams params) =>
      _plan(params, improveSchedule: true);

  /// Previous deadline/capacity heuristic retained as a research comparator.
  static RetakeRoadmapResultEntity planHeuristic(RetakePlannerParams params) =>
      _plan(params, improveSchedule: true, certify: false);

  /// Giữ mốc tham lam trước cải tiến để đối chứng, không là mặc định ứng dụng.
  static RetakeRoadmapResultEntity planGreedyBaseline(
    RetakePlannerParams params,
  ) => _plan(params, improveSchedule: false);

  static RetakeRoadmapResultEntity _plan(
    RetakePlannerParams params, {
    required bool improveSchedule,
    bool certify = true,
  }) {
    final filter = filterChoices(params);
    final filtered = filter.skipped.isEmpty
        ? params
        : params.copyWith(targetCourses: filter.kept);
    final paired = _planCore(filtered);
    final plain = _planCore(filtered, pairPartners: false);
    final keepPaired =
        paired.isCycleDetected ||
        (paired.unscheduledCourses.length <= plain.unscheduledCourses.length &&
            paired.estimatedSemestersCount <= plain.estimatedSemestersCount);
    var best = keepPaired ? paired : plain;
    if (improveSchedule &&
        !best.isCycleDetected &&
        (best.unscheduledCourses.isNotEmpty ||
            best.estimatedSemestersCount > 1) &&
        filtered.targetCourses.length <= 256) {
      final graph = graphFor(filtered);
      final validate = PlannerScheduleValidator.forInput(filtered);
      for (
        var horizon = best.unscheduledCourses.isEmpty
            ? best.estimatedSemestersCount - 1
            : 16;
        horizon >= 1;
        horizon--
      ) {
        var improved = false;
        // Preserve the previous four attempts before trying reservations.
        for (
          var variant = 0;
          variant < (certify && filtered.targetCourses.length > 16 ? 72 : 8);
          variant++
        ) {
          final priority = PlannerDeadlinePriority.build(
            filtered,
            graph,
            horizon: horizon,
            variant: variant < 8 ? variant % 4 : variant - 4,
            reserveCapacity: variant >= 4,
          );
          if (priority == null) break;
          final candidate = _planCore(
            filtered,
            pairPartners: false,
            deadline: priority,
          );
          if (candidate.unscheduledCourses.isNotEmpty ||
              candidate.isCycleDetected ||
              (best.unscheduledCourses.isEmpty &&
                  candidate.estimatedSemestersCount >=
                      best.estimatedSemestersCount) ||
              (candidate.firstTermDebtShortfall ?? 0) >
                  (best.firstTermDebtShortfall ?? 0) ||
              !_pinsKept(filtered, candidate) ||
              !validate(candidate)) {
            continue;
          }
          best = candidate;
          improved = true;
          break;
        }
        if (!improved) break;
        horizon = best.estimatedSemestersCount;
      }
    }
    if (improveSchedule && certify) {
      final certified = PlannerOptimalityService.improveAndCertify(
        filtered,
        best,
        buildSchedule: (assigned) =>
            _planCore(filtered, pairPartners: false, fixedTerms: assigned),
      );
      return annotateRoadmap(
        certified.roadmap,
        params,
        filter,
      ).copyWith(optimalityEvidence: certified.evidence);
    }
    return annotateRoadmap(best, params, filter);
  }

  static bool _pinsKept(
    RetakePlannerParams input,
    RetakeRoadmapResultEntity result,
  ) {
    if (input.pinnedFirstTermSubjectIds.isEmpty) return true;
    if (result.semesters.isEmpty) return false;
    return result.semesters.first.courses
        .map((c) => c.subjectId)
        .toSet()
        .containsAll(input.pinnedFirstTermSubjectIds);
  }

  /// Cùng tiền xử lý nhóm tự chọn cho baseline và các thuật toán thử nghiệm.
  static ChoiceGroupFilterResult filterChoices(RetakePlannerParams params) =>
      ChoiceGroupRules.apply(
        targets: params.targetCourses,
        rules: params.choiceGroups,
        completedOrInProgress: {
          ...params.passedSubjectIds,
          ...params.inProgressSubjectIds,
        },
        debtSubjectIds: params.debtSubjectIds,
        semesterOf: params.curriculumSemesterMap,
      );
  static RetakeRoadmapResultEntity annotateRoadmap(
    RetakeRoadmapResultEntity core,
    RetakePlannerParams params,
    ChoiceGroupFilterResult filter,
  ) {
    return core.copyWith(
      semesters: markMinimum(
        core.semesters,
        params,
        canExemptFinalTerm:
            core.unscheduledCourses.isEmpty && !core.isCycleDetected,
      ),
      minCreditsMain: params.minCreditsMain,
      pendingConditionCourses: params.pendingConditionCourses,
      priorityWeights: params.priorityWeights,
      choiceSkippedCourses: [
        for (final (subject, rule) in filter.skipped)
          RetakeChoiceSkippedCourse(
            course: RetakeCourseItemEntity(
              subjectId: subject.subjectId,
              subjectCode: subject.subjectCode,
              subjectName: subject.subjectName,
              credits: subject.credits,
              subjectGroup: subject.subjectGroup,
              classification: params.debtSubjectIds.contains(subject.subjectId)
                  ? RetakeCourseClassification.retake
                  : RetakeCourseClassification.newCourse,
            ),
            groupLabel: rule.label,
            minCourses: rule.minCourses,
          ),
      ],
    );
  }

  /// Miễn sàn kỳ cuối có môn chỉ khi không còn môn chưa xếp hoặc chu trình.
  /// Miễn học kỳ hè và học kỳ 1 năm nhất không phụ thuộc độ đầy đủ lộ trình.
  static List<RetakeSemesterBundleEntity> markMinimum(
    List<RetakeSemesterBundleEntity> semesters,
    RetakePlannerParams params, {
    required bool canExemptFinalTerm,
  }) {
    final min = params.minCreditsMain;
    if (min == null || min <= 0) return semesters;
    final lastWithCourses = semesters.lastIndexWhere(
      (s) => s.courses.isNotEmpty,
    );
    return [
      for (var i = 0; i < semesters.length; i++)
        semesters[i].isSummer ||
                (canExemptFinalTerm && i == lastWithCourses) ||
                StudyDurationEvaluator.calculateCohortTermIndex(
                      cohort: params.cohort,
                      academicYear: semesters[i].academicYear,
                      semester: semesters[i].semesterIndex,
                    ) <=
                    1
            ? semesters[i]
            : semesters[i].copyWith(minCreditsRequired: min),
    ];
  }

  static RetakeRoadmapResultEntity _planCore(
    RetakePlannerParams params, {
    bool pairPartners = true,
    PlannerDeadlinePriority? deadline,
    Map<int, int>? fixedTerms,
  }) {
    final now = DateTime.now();

    // 1. Dựng đồ thị & kiểm tra chu trình bằng DFS 3 Màu (UC05 tích hợp)
    final relationContext = resolveRelations(params);
    final relationStats = relationContext.stats;
    final graphResult = graphFor(params, relationContext.relations);

    // Xử lý ngoại lệ: Phát hiện chu trình khép kín
    if (graphResult.hasCycle) {
      final cycleStr =
          graphResult.cyclePath?.join(' -> ') ?? 'Phát hiện vòng lặp môn học';
      return RetakeRoadmapResultEntity(
        studentCode: params.studentCode,
        studentName: params.studentName,
        cohort: params.cohort,
        isWarningActive: params.isWarningActive,
        warningLevelText: params.warningLevelText,
        maxCreditsPerMainSemester: params.configuredMaxCreditsMain,
        semesters: [],
        totalDebtCredits:
            params.debtSubjectIds.isNotEmpty || !params.emptyDebtMeansAllTargets
            ? params.targetCourses
                  .where((c) => params.debtSubjectIds.contains(c.subjectId))
                  .fold(0, (sum, c) => sum + c.credits)
            : params.targetCourses.fold(0, (sum, c) => sum + c.credits),
        totalNewCredits:
            params.debtSubjectIds.isNotEmpty || !params.emptyDebtMeansAllTargets
            ? params.targetCourses
                  .where((c) => !params.debtSubjectIds.contains(c.subjectId))
                  .fold(0, (sum, c) => sum + c.credits)
            : 0,
        isCycleDetected: true,
        relationStats: relationStats,
        cycleErrorMessage:
            'Ràng buộc môn học tiên quyết bị vòng lặp khép kín: $cycleStr. Bạn vui lòng báo cho Cố vấn học tập để xử lý nhé.',
        generatedAt: now,
      );
    }

    final courses = graphResult.processedCourses;
    final prereqMap = graphResult.prerequisiteMap;
    final coreqMap = graphResult.corequisiteMap;
    final courseById = {for (final c in courses) c.subjectId: c};

    final totalDebtCredits = courses
        .where(
          (c) =>
              c.classification == RetakeCourseClassification.retake ||
              c.classification == RetakeCourseClassification.equivalent,
        )
        .fold(0, (sum, c) => sum + c.credits);
    final totalNewCredits = courses
        .where((c) => c.classification == RetakeCourseClassification.newCourse)
        .fold(0, (sum, c) => sum + c.credits);

    // Trường hợp an toàn tuyệt đối: Không có môn nợ nào
    if (courses.isEmpty) {
      return RetakeRoadmapResultEntity(
        studentCode: params.studentCode,
        studentName: params.studentName,
        cohort: params.cohort,
        isWarningActive: params.isWarningActive,
        warningLevelText: params.warningLevelText,
        maxCreditsPerMainSemester: params.configuredMaxCreditsMain,
        semesters: [],
        totalDebtCredits: 0,
        totalResolvedCredits: 0,
        estimatedSemestersCount: 0,
        generatedAt: now,
        relationStats: relationStats,
      );
    }

    final int mainCreditLimit = params.configuredMaxCreditsMain;

    final int summerCreditLimit = StudyCreditRules.clampSummerCredits(
      params.maxCreditsSummerSemester,
      cap: params.summerCap,
    );

    // 3. Khởi tạo cấu trúc In-degree cho thuật toán Topo
    // inDegree[id] = số lượng môn tiên quyết cần học trước môn này
    final Map<int, int> inDegree = {};
    for (final c in courses) {
      inDegree[c.subjectId] = prereqMap[c.subjectId]?.length ?? 0;
    }

    final pairedWith = <int, Set<int>>{};
    for (final r
        in pairPartners
            ? relationContext.relations
            : const <PlannerRelation>[]) {
      if (r.type != PrerequisiteRelationType.corequisite) continue;
      if (!courseById.containsKey(r.subjectId) ||
          !courseById.containsKey(r.requiredSubjectId)) {
        continue;
      }
      pairedWith.putIfAbsent(r.subjectId, () => {}).add(r.requiredSubjectId);
      pairedWith.putIfAbsent(r.requiredSubjectId, () => {}).add(r.subjectId);
    }

    // Lưu trữ học kỳ mà môn học đã được xếp vào (subjectId -> semesterIndex)
    final Map<int, int> scheduledSemesterOfCourse = {};

    // Danh sách các học kỳ phân bổ
    final List<RetakeSemesterBundleEntity> resultSemesters = [];

    // Bộ môn đã được xếp lịch xong
    final Set<int> completedSubjectIds = {};
    final Map<int, Set<RetakeDeferReason>> deferReasonsOf = {};
    int? firstTermDebtShortfall;
    var firstTermDebtPlaced = 0;
    void noteReason(int subjectId, RetakeDeferReason reason) =>
        deferReasonsOf.putIfAbsent(subjectId, () => {}).add(reason);

    // Thông tin bước lặp học kỳ
    int currentSemType = params.startSemester; // 1: Kỳ 1, 2: Kỳ 2, 3: Hè
    String currentAcadYear = params.startAcademicYear;
    if (currentSemType == 3 && !params.hasSummerSemester) {
      currentSemType = 1;
      currentAcadYear = _nextAcademicYear(currentAcadYear);
    }
    int globalSemesterIndex = 1;
    int mainSlotsElapsed = 0;
    int lastScheduledSlot = 0;
    int lastScheduledMainSlots = 0;

    // Giới hạn an toàn tối đa 16 học kỳ để chống lặp vô hạn
    final maxAllowedSemesters = deadline?.horizon ?? 16;

    while (completedSubjectIds.length < courses.length &&
        globalSemesterIndex <= maxAllowedSemesters) {
      final bool isCurrentSummer = (currentSemType == 3);
      final int currentLimit = isCurrentSummer
          ? summerCreditLimit
          : mainCreditLimit;
      final String semTitle = isCurrentSummer
          ? 'Học kỳ Hè ($currentAcadYear)'
          : 'Học kỳ $currentSemType ($currentAcadYear)';

      final List<RetakeCourseItemEntity> currentSemesterCourses = [];
      int currentSemesterCredits = 0;

      // 4. Tìm tất cả các môn đã "Mở khóa" (inDegree == 0 và các môn tiên quyết đã xếp ở kỳ TRƯỚC)
      final List<RetakeCourseItemEntity> availableCandidates = [];

      for (final c in courses) {
        if (completedSubjectIds.contains(c.subjectId)) continue;

        // Kiểm tra xem tất cả môn tiên quyết đã được xếp ở học kỳ trước đó chưa
        final prereqs = prereqMap[c.subjectId] ?? [];
        final allPrereqsDone = PlannerConstraintRules.prerequisitesMet(
          prereqs,
          scheduledSemesterOfCourse,
          globalSemesterIndex,
        );

        if (allPrereqsDone) {
          availableCandidates.add(c);
        } else {
          noteReason(c.subjectId, RetakeDeferReason.waitingPrerequisite);
        }
      }

      // 6. Nhặt môn vào học kỳ hiện tại (xét chu kỳ chẵn/lẻ, hoãn môn, trần tín chỉ)
      final List<RetakeCourseItemEntity> deferredForNextSem = [];

      final isFirstMainTerm = globalSemesterIndex == 1 && !isCurrentSummer;

      bool isOfferedNow(RetakeCourseItemEntity c) {
        return PlannerConstraintRules.offered(
          c,
          params.curriculumSemesterMap,
          currentSemType,
        );
      }

      final termKey = PlannerTermKey.of(currentAcadYear, currentSemType);
      bool isUnavailableNow(int id) => PlannerConstraintRules.unavailable(
        id,
        params.unavailableTerms,
        termKey,
      );
      bool isBlockedNow(int id) =>
          PlannerConstraintRules.deferred(
            id,
            params.cancelledSubjectIds,
            globalSemesterIndex,
          ) ||
          isUnavailableNow(id);

      final currentSlot = PlannerSlotGuard.slotOf(
        cohort: params.cohort,
        academicYear: currentAcadYear,
        term: currentSemType,
      );
      int plannedBefore() =>
          params.inProgressCredits +
          courses.fold<int>(0, (sum, c) {
            final slot = scheduledSemesterOfCourse[c.subjectId];
            return slot != null && slot < globalSemesterIndex
                ? sum + c.credits
                : sum;
          });
      bool isTooEarly(RetakeCourseItemEntity c) =>
          PlannerSlotGuard.tooEarly(
            currentSlot: currentSlot,
            courseSemester:
                params.curriculumSemesterMap[c.subjectId] ??
                c.recommendedSemester,
            subjectName: c.subjectName,
          ) ||
          PlannerSlotGuard.belowCreditMilestone(
            accumulatedCredits: params.accumulatedCredits,
            totalProgramCredits: params.totalProgramCredits,
            cohort: params.cohort,
            plannedCredits: plannedBefore(),
            subjectCode: c.subjectCode,
            subjectName: c.subjectName,
          );

      void place(RetakeCourseItemEntity c) {
        final sem =
            params.curriculumSemesterMap[c.subjectId] ?? c.recommendedSemester;
        currentSemesterCourses.add(
          c.copyWith(
            recommendedSemester: sem,
            deferReasons: (deferReasonsOf[c.subjectId] ?? const {}).toList(),
            latestPlanningTermTitle: deadline?.titleOf(
              deadline.latest[c.subjectId]!,
            ),
          ),
        );
        currentSemesterCredits += c.credits;
        completedSubjectIds.add(c.subjectId);
        scheduledSemesterOfCourse[c.subjectId] = globalSemesterIndex;
      }

      // Học kỳ bố trí theo CTĐT chỉ mang tính dự kiến, chưa phải xác nhận lớp mở thật.
      // Loại môn không đúng kỳ trước khi xếp ưu tiên mềm để chúng không
      // kéo thứ tự các môn có thể học ở kỳ này.
      for (final c in availableCandidates.where((c) => !isOfferedNow(c))) {
        noteReason(
          c.subjectId,
          currentSemType == 1
              ? RetakeDeferReason.evenSemesterOnly
              : RetakeDeferReason.oddSemesterOnly,
        );
      }
      final softOrder = AdvisorCoursePriority.order(
        availableCandidates
            .where(
              (c) =>
                  isOfferedNow(c) &&
                  (fixedTerms == null ||
                      fixedTerms[c.subjectId] == globalSemesterIndex) &&
                  (deadline == null ||
                      deadline.permits(c.subjectId, globalSemesterIndex)) &&
                  !isBlockedNow(c.subjectId) &&
                  !isTooEarly(c),
            )
            .toList(),
        semesters: params.curriculumSemesterMap,
        cohort: params.cohort,
      );
      final orderedCandidates =
          deadline?.order(softOrder, completedSubjectIds, courseById) ??
          softOrder;
      for (final c in availableCandidates) {
        if (isUnavailableNow(c.subjectId)) {
          noteReason(c.subjectId, RetakeDeferReason.studentMarkedUnavailable);
        } else if (isBlockedNow(c.subjectId)) {
          noteReason(c.subjectId, RetakeDeferReason.studentDeferred);
        }
      }
      final debtFirstPicks =
          isFirstMainTerm && params.minDebtCreditsFirstTerm > 0
          ? _debtFirstTermPicks(
              orderedCandidates,
              debtSubjectIds: params.debtSubjectIds,
              coreqMap: coreqMap,
              courseById: courseById,
              limit: currentLimit,
              minDebtCredits: params.minDebtCreditsFirstTerm,
            )
          : const <RetakeCourseItemEntity>[];
      final eligibleById = {for (final c in orderedCandidates) c.subjectId: c};
      List<RetakeCourseItemEntity> pairedPartnersOf(
        RetakeCourseItemEntity course,
      ) => [
        for (final id in pairedWith[course.subjectId] ?? const <int>{})
          if (eligibleById[id] != null &&
              !completedSubjectIds.contains(id) &&
              (coreqMap[id] ?? const <int>[]).every(
                (required) =>
                    scheduledSemesterOfCourse.containsKey(required) ||
                    required == course.subjectId,
              ))
            eligibleById[id]!,
      ];
      final soloFallback = <RetakeCourseItemEntity>[];

      final priorityIds = <int>{};
      final placementOrder = [
        if (globalSemesterIndex == 1)
          ...orderedCandidates.where(
            (c) => params.pinnedFirstTermSubjectIds.contains(c.subjectId),
          ),
        ...debtFirstPicks,
        ...orderedCandidates,
      ].where((c) => priorityIds.add(c.subjectId));
      for (final candidate in placementOrder) {
        if (completedSubjectIds.contains(candidate.subjectId)) continue;
        if (deadline != null) {
          final group = <int>{};
          bool collect(int id) {
            if (completedSubjectIds.contains(id) || !group.add(id)) return true;
            final member = eligibleById[id];
            if (member == null || isTooEarly(member)) return false;
            return (coreqMap[id] ?? <int>[]).every(collect);
          }

          if (!collect(candidate.subjectId)) {
            noteReason(
              candidate.subjectId,
              RetakeDeferReason.waitingCorequisite,
            );
            continue;
          }
          final load = group.fold(0, (n, id) => n + courseById[id]!.credits);
          if (!PlannerConstraintRules.fitsLoad(
            currentSemesterCredits,
            load,
            currentLimit,
          )) {
            noteReason(candidate.subjectId, RetakeDeferReason.overCreditLimit);
            continue;
          }
          for (final id in group) {
            place(courseById[id]!);
          }
          continue;
        }
        // Kiểm tra nếu sinh viên đánh dấu "Tạm hoãn môn này ở kỳ đầu tiên"
        if (isBlockedNow(candidate.subjectId)) {
          deferredForNextSem.add(
            candidate.copyWith(
              isCancelled: PlannerConstraintRules.deferred(
                candidate.subjectId,
                params.cancelledSubjectIds,
                globalSemesterIndex,
              ),
            ),
          );
          noteReason(
            candidate.subjectId,
            isUnavailableNow(candidate.subjectId)
                ? RetakeDeferReason.studentMarkedUnavailable
                : RetakeDeferReason.studentDeferred,
          );
          continue;
        }

        // Kiểm tra chu kỳ học kỳ (Kỳ lẻ chỉ mở Kỳ 1, Kỳ chẵn chỉ mở Kỳ 2)
        if (!isOfferedNow(candidate)) {
          deferredForNextSem.add(candidate);
          noteReason(
            candidate.subjectId,
            currentSemType == 1
                ? RetakeDeferReason.evenSemesterOnly
                : RetakeDeferReason.oddSemesterOnly,
          );
          continue;
        }

        final pendingCoreqs = (coreqMap[candidate.subjectId] ?? const <int>[])
            .where((id) => !scheduledSemesterOfCourse.containsKey(id))
            .toList();
        if (pendingCoreqs.isNotEmpty) {
          final group = <int>{candidate.subjectId};
          final partners = <RetakeCourseItemEntity>[];
          bool collect(int id) {
            if (completedSubjectIds.contains(id) || !group.add(id)) return true;
            final member = eligibleById[id];
            if (member == null || isTooEarly(member)) return false;
            if (!(coreqMap[id] ?? const <int>[]).every(collect)) return false;
            partners.add(member);
            return true;
          }

          final canPair = pendingCoreqs.every(collect);
          final extraCredits = partners.fold<int>(
            0,
            (sum, p) => sum + p.credits,
          );
          if (!canPair ||
              !PlannerConstraintRules.fitsLoad(
                currentSemesterCredits,
                candidate.credits + extraCredits,
                currentLimit,
              )) {
            noteReason(
              candidate.subjectId,
              canPair
                  ? RetakeDeferReason.overCreditLimit
                  : RetakeDeferReason.waitingCorequisite,
            );
            continue;
          }
          for (final p in partners) {
            place(p);
          }
          place(candidate);
          continue;
        }

        // Kiểm tra trần tín chỉ
        if (PlannerConstraintRules.fitsLoad(
          currentSemesterCredits,
          candidate.credits,
          currentLimit,
        )) {
          var partners = pairedPartnersOf(candidate);
          final partnerCredits = partners.fold<int>(
            0,
            (sum, p) => sum + p.credits,
          );
          // Pairing is optional: a directed corequisite may be completed in
          // an earlier term. Never exceed the cap to keep an inferred pair.
          if (candidate.credits + partnerCredits > currentLimit) {
            partners = const [];
          }
          if (partners.isNotEmpty &&
              candidate.credits + partnerCredits <= currentLimit &&
              !PlannerConstraintRules.fitsLoad(
                currentSemesterCredits,
                candidate.credits + partnerCredits,
                currentLimit,
              )) {
            soloFallback.add(candidate);
            continue;
          }
          place(candidate);
          for (final partner in partners) {
            place(partner);
          }
        } else {
          noteReason(candidate.subjectId, RetakeDeferReason.overCreditLimit);
        }
      }

      for (final candidate in soloFallback) {
        if (completedSubjectIds.contains(candidate.subjectId)) continue;
        if (PlannerConstraintRules.fitsLoad(
          currentSemesterCredits,
          candidate.credits,
          currentLimit,
        )) {
          place(candidate);
        } else {
          noteReason(candidate.subjectId, RetakeDeferReason.overCreditLimit);
        }
      }

      if (isFirstMainTerm && params.minDebtCreditsFirstTerm > 0) {
        firstTermDebtPlaced = currentSemesterCourses
            .where((c) => params.debtSubjectIds.contains(c.subjectId))
            .fold(0, (sum, c) => sum + c.credits);
        final gap = params.minDebtCreditsFirstTerm - firstTermDebtPlaced;
        firstTermDebtShortfall = gap > 0 ? gap : null;
      }

      if (!isCurrentSummer) mainSlotsElapsed++;
      if (currentSemesterCourses.isNotEmpty) {
        lastScheduledSlot = globalSemesterIndex;
        lastScheduledMainSlots = mainSlotsElapsed;
      }

      // Chỉ thêm học kỳ vào kết quả nếu có môn được xếp (hoặc nếu là kỳ chính đầu tiên)
      if (currentSemesterCourses.isNotEmpty || globalSemesterIndex == 1) {
        resultSemesters.add(
          RetakeSemesterBundleEntity(
            semesterIndex: currentSemType,
            semesterTitle: semTitle,
            academicYear: currentAcadYear,
            isSummer: isCurrentSummer,
            maxCreditsAllowed: currentLimit,
            courses: currentSemesterCourses,
          ),
        );
      }

      // 7. Chuyển sang học kỳ tiếp theo
      globalSemesterIndex++;
      if (currentSemType == 1) {
        currentSemType = 2;
      } else if (currentSemType == 2) {
        if (params.hasSummerSemester) {
          currentSemType = 3; // Hè
        } else {
          currentSemType = 1;
          currentAcadYear = _nextAcademicYear(currentAcadYear);
        }
      } else {
        // Sau hè là Kỳ 1 năm tiếp theo
        currentSemType = 1;
        currentAcadYear = _nextAcademicYear(currentAcadYear);
      }
    }

    final unscheduled = <RetakeUnscheduledCourseEntity>[];
    for (final c in courses) {
      if (completedSubjectIds.contains(c.subjectId)) continue;
      final prereqs = prereqMap[c.subjectId] ?? const <int>[];
      final RetakeUnscheduledReason reason;
      if (c.credits > mainCreditLimit &&
          (!params.hasSummerSemester || c.credits > summerCreditLimit)) {
        reason = RetakeUnscheduledReason.exceedsCreditLimit;
      } else if (prereqs.any((id) => !completedSubjectIds.contains(id))) {
        reason = RetakeUnscheduledReason.waitingUnscheduledPrerequisite;
      } else if ((coreqMap[c.subjectId] ?? const <int>[]).any(
        (id) => !completedSubjectIds.contains(id),
      )) {
        reason = RetakeUnscheduledReason.waitingUnscheduledCorequisite;
      } else {
        reason = RetakeUnscheduledReason.beyondPlanningHorizon;
      }
      unscheduled.add(
        RetakeUnscheduledCourseEntity(
          course: c.copyWith(
            recommendedSemester:
                params.curriculumSemesterMap[c.subjectId] ??
                c.recommendedSemester,
          ),
          reason: reason,
        ),
      );
    }

    // 8. Đánh giá nguy cơ vượt thời gian đào tạo tối đa
    final int resolvedCredits = resultSemesters.fold(
      0,
      (sum, sem) => sum + sem.courses.fold(0, (s, c) => s + c.credits),
    );

    final double estimatedYearsNeeded = lastScheduledMainSlots / 2.0;
    final bool isExceeding =
        (params.remainingYearsAllowed > 0 &&
        estimatedYearsNeeded > params.remainingYearsAllowed &&
        totalDebtCredits > 18);

    String? urgentMsg;
    if (isExceeding) {
      urgentMsg =
          'Số lượng tín chỉ nợ hiện tại ($totalDebtCredits TC) đang ở mức rất cao. '
          'Lộ trình gỡ nợ an toàn ($mainCreditLimit tín chỉ/kỳ) có thể kéo dài vượt quá thời hạn đào tạo tối đa còn lại '
          '(${NumberFormatter.compact(params.remainingYearsAllowed)} năm). Bạn hãy chủ động liên hệ Cố vấn học tập để được hướng dẫn làm đơn xin xem xét nhé.';
    }
    if (urgentMsg == null && firstTermDebtShortfall != null) {
      urgentMsg =
          'Kỳ tới chỉ xếp được $firstTermDebtPlaced TC nợ, chưa đủ ${params.minDebtCreditsFirstTerm} TC để ra khỏi ngưỡng nợ. '
          'Hãy gặp cố vấn học tập.';
    }

    return RetakeRoadmapResultEntity(
      studentCode: params.studentCode,
      studentName: params.studentName,
      cohort: params.cohort,
      isWarningActive: params.isWarningActive,
      warningLevelText: params.warningLevelText,
      maxCreditsPerMainSemester: mainCreditLimit,
      semesters: resultSemesters,
      totalDebtCredits: totalDebtCredits,
      totalNewCredits: totalNewCredits,
      totalResolvedCredits: resolvedCredits,
      estimatedSemestersCount: lastScheduledSlot,
      isExceedingMaxDuration: isExceeding,
      urgentWarningMessage: urgentMsg,
      isCycleDetected: false,
      generatedAt: now,
      unscheduledCourses: unscheduled,
      relationStats: relationStats,
      firstTermDebtShortfall: firstTermDebtShortfall,
      priorityWeights: params.priorityWeights,
    );
  }

  static List<RetakeCourseItemEntity> _debtFirstTermPicks(
    List<RetakeCourseItemEntity> candidates, {
    required Set<int> debtSubjectIds,
    required Map<int, List<int>> coreqMap,
    required Map<int, RetakeCourseItemEntity> courseById,
    required int limit,
    required int minDebtCredits,
  }) {
    final available = {for (final c in candidates) c.subjectId};
    final indexed =
        [
          for (var i = 0; i < candidates.length; i++)
            if (debtSubjectIds.contains(candidates[i].subjectId))
              (i, candidates[i]),
        ]..sort((a, b) {
          final byCredits = a.$2.credits.compareTo(b.$2.credits);
          return byCredits != 0 ? byCredits : a.$1.compareTo(b.$1);
        });

    final picked = <RetakeCourseItemEntity>[];
    final chosenIds = <int>{};
    var debtSum = 0;
    var used = 0;
    for (final (_, course) in indexed) {
      if (debtSum >= minDebtCredits) break;
      if (chosenIds.contains(course.subjectId)) continue;
      final group = <RetakeCourseItemEntity>[course];
      var feasible = true;
      for (final id in coreqMap[course.subjectId] ?? const <int>[]) {
        final partner = courseById[id];
        if (partner == null || !available.contains(id)) {
          feasible = false;
          break;
        }
        if (!chosenIds.contains(id)) group.add(partner);
      }
      final cost = group.fold(0, (sum, c) => sum + c.credits);
      if (!feasible || used + cost > limit) continue;
      for (final member in group) {
        if (!chosenIds.add(member.subjectId)) continue;
        picked.add(member);
        used += member.credits;
        if (debtSubjectIds.contains(member.subjectId)) {
          debtSum += member.credits;
        }
      }
    }
    return picked;
  }

  static RetakeGraphBuildResult graphFor(
    RetakePlannerParams params, [
    List<PlannerRelation>? relations,
  ]) {
    return RetakeGraphBuilder.buildGraph(
      targetCourses: params.targetCourses,
      allPrerequisites: params.allPrerequisites,
      equivalentGroups: params.equivalentGroups,
      allSubjectsMap: params.allSubjectsMap,
      debtSubjectIds: params.debtSubjectIds,
      emptyDebtMeansAllTargets: params.emptyDebtMeansAllTargets,
      electiveSubjectIds: params.electiveSubjectIds,
      syllabusBySubjectId: params.syllabusBySubjectId,
      relations: relations ?? resolveRelations(params).relations,
      attempts: PlannerAttemptSets(
        passedSubjectIds: params.passedSubjectIds,
        takenSubjectIds: params.takenSubjectIds,
        inProgressSubjectIds: params.inProgressSubjectIds,
      ),
      weights: params.priorityWeights,
    );
  }

  static ({List<PlannerRelation> relations, PlannerRelationStats stats})
  resolveRelations(RetakePlannerParams params) {
    final explicit =
        params.relations ??
        PlannerRelationBuilder.fromPrerequisites(params.allPrerequisites);
    final curriculumIds = params.curriculumSemesterMap.keys.toSet();
    final inferred = params.inferPracticeCorequisites
        ? PlannerRelationBuilder.inferPracticeCorequisites(
            curriculumSubjects: curriculumIds
                .map((id) => params.allSubjectsMap[id])
                .whereType<Subject>(),
            explicit: explicit,
          )
        : const <PlannerRelation>[];
    final all = [...explicit, ...inferred];
    return (
      relations: all,
      stats: PlannerRelationBuilder.statsOf(
        relations: all,
        curriculumSubjectIds: curriculumIds,
        syllabusBySubjectId: params.syllabusBySubjectId,
      ),
    );
  }

  static String _nextAcademicYear(String currentYear) {
    try {
      final parts = currentYear.split('-').map((e) => e.trim()).toList();
      if (parts.length == 2) {
        final start = int.parse(parts[0]) + 1;
        final end = int.parse(parts[1]) + 1;
        return '$start - $end';
      }
    } catch (_) {}
    return currentYear;
  }
}
