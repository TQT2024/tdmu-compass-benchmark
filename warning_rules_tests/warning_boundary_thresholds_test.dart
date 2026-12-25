import 'package:flutter_test/flutter_test.dart';
import 'package:tdmu_compass/core/database/app_database.dart';
import 'package:tdmu_compass/core/database/daos/academic_dao.dart';
import 'package:tdmu_compass/features/academic_warning/domain/entities/academic_warning_status_entity.dart';
import 'package:tdmu_compass/features/academic_warning/domain/entities/warning_config_entity.dart';
import 'package:tdmu_compass/features/academic_warning/domain/services/warning_evaluation_service.dart';
import 'package:tdmu_compass/features/home/domain/entities/academic_summary_entity.dart';

void main() {
  final service = WarningEvaluationService();
  final now = DateTime(2026);

  AcademicWarningStatusEntity evalTerms({
    required List<({String year, int sem, List<(String, int, double)> courses})>
        terms,
    String cohort = 'D22',
    String degreeType = 'bachelor',
    bool? debtThresholdInclusive,
  }) {
    final subjects = <String, Subject>{};
    final transcripts = <TranscriptWithSubject>[];
    for (final term in terms) {
      for (final (code, credits, score10) in term.courses) {
        final subject = subjects.putIfAbsent(
          code,
          () => Subject(
            subjectId: subjects.length + 1,
            subjectCode: code,
            subjectName: 'Học phần $code',
            credits: credits,
            subjectGroup: 'major_core',
            isActive: true,
          ),
        );
        transcripts.add(
          TranscriptWithSubject(
            transcript: Transcript(
              transcriptId: transcripts.length + 1,
              profileId: 1,
              subjectId: subject.subjectId,
              semester: term.sem,
              academicYear: term.year,
              score10: score10,
              status: score10 >= 5.0 ? 'passed' : 'failed',
              attemptNumber: 1,
              createdAt: now,
              updatedAt: now,
              syncStatus: 'synced',
            ),
            subject: subject,
          ),
        );
      }
    }
    return service.evaluate(
      transcripts: transcripts,
      attendances: const [],
      student: Student(
        profileId: 1,
        userId: 1,
        studentCode: '22010001',
        fullName: 'Hồ sơ kiểm biên',
        cohort: cohort,
        major: 'Công nghệ thông tin',
        degreeType: degreeType,
        totalAccumulatedCredits: 0,
        standardSemesters: 8,
        warningCount: 0,
        consecutiveWarnings: 0,
        createdAt: now,
        updatedAt: now,
        syncStatus: 'synced',
      ),
      policy: null,
      warningConfig: WarningConfigEntity.createDefaultPreset(
        cohort: cohort,
        degreeType: degreeType,
      ).copyWith(debtThresholdInclusive: debtThresholdInclusive),
      includeNextTermRisk: false,
    );
  }

  /// Dựng hồ sơ đạt đúng năm học [yearIndex] (1..4) theo tổng tín chỉ tích lũy,
  /// với điểm TB tích lũy hệ 10 đúng bằng [targetCumGpa10].
  /// Các kỳ đủ số lượng tín chỉ sao cho học kỳ cuối không bị rớt quá 30% và TBHK >= 2,5.
  AcademicWarningStatusEntity evalCumGpaAtYear({
    required int yearIndex,
    required double targetCumGpa10,
    String cohort = 'D22',
  }) {
    // 1 TC năm 1 = 30TC; năm 2 = 40TC (30-59? let's check via academicYearIndex!)
    // Để đảm bảo ĐTB tích lũy chính xác mà không kích hoạt cảnh báo TBHK/rớt:
    // Gồm các môn đạt điểm cao (ví dụ 8.0) và một môn hệ số 10đ điều chỉnh,
    // hoặc toàn bộ 10 TC đạt/trượt với trọng số 1 TC để kiểm soát đúng 2 chữ số thập phân.
    // Đơn giản nhất: dùng 100 tín chỉ? Tốt hơn: năm 1 (15 TC), năm 2 (35 TC), năm 3 (65 TC), năm 4 (100 TC).
    // Với mọi môn có 1 TC ở kỳ 1? Để TBTL đúng targetCumGpa10:
    // Ta đặt toàn bộ các môn ở các kỳ trước bằng targetCumGpa10 nếu target >= 5.0,
    // hoặc tách thành k TC điểm 5.0 + m TC điểm 0.0 + 1 TC điểm phần dư.
    // Hoặc dùng đúng (N - 1) TC đạt? Dễ nhất là đặt chính xác điểm 10 môn học 1 TC hoặc dùng 100 phần trọng số:
    // 100 TC tổng -> sumScore = target * 100.
    // Để đơn giản và không kích hoạt TBHK/tỷ lệ rớt: cho kỳ cuối 10 TC toàn điểm 8.0 (80 điểm),
    // các kỳ trước dùng tín chỉ đạt + trượt với đúng tổng điểm cần thiết.
    final (passedPrior, totalPrior) = switch (yearIndex) {
      1 => (10, 20), // tích lũy cuối = 10 + 10 = 20 (<30 => năm 1)
      2 => (25, 40), // tích lũy cuối = 25 + 10 = 35 (30..59 => năm 2)
      3 => (55, 80), // tích lũy cuối = 55 + 10 = 65 (60..89 => năm 3)
      _ => (85, 110), // tích lũy cuối = 85 + 10 = 95 (>=90 => năm 4)
    };
    // Đảm bảo tổng tín chỉ toàn bộ = totalPrior + 10, nhưng không vượt nợ 24 TC!
    // Nên tổng tín chỉ rớt tối đa 20 TC! Sửa lại:
    // Nếu target = 2.99 với tổng 20 TC (10 đạt + 10 rớt): 10*5.0 = 50 -> TB đã là 2.50, còn dư 9.8 chia 10 rớt (<5) => khả thi!
    // Với năm 2/3/4 nếu total = 40/70/100 thì 30 TC đạt >= 5.0 => điểm TB >= 3.75 -> sẽ không đạt được 3.49 nếu chỉ 10 TC rớt!
    // Đừng quên: StudyYearResolver có thể tính theo số học kỳ chính (như trong warning_level_cases.json:
    // 7 kỳ chính => năm 4 dù tích lũy ít!). Kiểm chứng ngay bằng assert academicYearIndex == yearIndex!
    final terms = <({String year, int sem, List<(String, int, double)> courses})>[];
    // Tạo 10 môn 1 TC? Tổng số tín chỉ = 20 (để giữ nợ <= 15 TC, an toàn với ngưỡng nợ 16 TC!)
    // - 10 TC đạt ở kỳ cuối? Nếu cần TBTL = 2.99 trên 20 TC: 10 TC đạt điểm 5.0 -> 50 điểm.
    //   Cần tổng = 59.8 -> 10 TC rớt có tổng 9.8 điểm (9 TC điểm 1.0 + 1 TC điểm 0.8)!
    //   Mọi mức 2.99, 3.00, 3.49, 3.50, 3.99, 4.00, 4.49, 4.50, 5.00 đều nằm trong [2.5, 5.0]!
    //   Với 10 TC điểm 5.0 (đạt) + 10 TC điểm x (0 <= x <= 5.0) trên tổng 20 TC:
    //   Nếu đặt kỳ cuối 10 TC điểm 5.0 (đạt 100%, TBHK 5.0 => an toàn), các kỳ trước có đúng 10 TC điểm rớt (nợ 10 TC => an toàn):
    //   sum = 50 + 10 * x => x = 2 * target - 5.0.
    //   Check: target=2.99 -> x=0.98; target=4.50 -> x=4.00; target=5.00 -> x=5.00 (đổi thành 1 môn 5.0 là đạt!).
    //   Và để đạt năm học yearIndex (1..4), ta phân bổ số học kỳ chính = (yearIndex - 1) * 2 + 1:
    //   - Năm 1: 1 kỳ trước (2023-2024 HK1) + kỳ cuối (2023-2024 HK2) = 2 kỳ -> năm 1
    //   - Năm 2: 2 kỳ trước + kỳ cuối = 3 kỳ -> năm 2
    //   - Năm 3: 4 kỳ trước + kỳ cuối = 5 kỳ -> năm 3
    //   - Năm 4: 6 kỳ trước + kỳ cuối = 7 kỳ -> năm 4
    //   Bỏ qua cảnh báo năm bằng passedPrior/totalPrior, chỉ giữ nợ 10 TC <= 15 TC (safe).
    final _ = (passedPrior, totalPrior);
    final priorTermCount = switch (yearIndex) {
      1 => 1,
      2 => 2,
      3 => 4,
      _ => 6,
    };
    // Dùng 10 môn đạt điểm 5.0 (50.0 điểm) + 10 môn rớt (0.0..4.9) nếu target <= 4.95;
    // riêng target > 4.95 (vd 4.99, 5.00), nâng 10 môn đạt lên 6.0 (60.0 điểm) để phần dư luôn <= 49.0.
    final passScore = targetCumGpa10 > 4.95 ? 6.0 : 5.0;
    final failTotalTimes10 = ((20 * targetCumGpa10) - (10 * passScore)) * 10;
    final failSumInt = failTotalTimes10.round(); // tổng (10 * score10) cho 10 môn 1 TC
    assert(failSumInt >= 0 && failSumInt <= 490, 'target=$targetCumGpa10 failSumInt=$failSumInt');

    // Phân bổ 10 môn 1 TC có điểm (x/10 <= 4.9) sao cho tổng đúng failSumInt
    final failScores = List<double>.filled(10, 0.0);
    var rem = failSumInt;
    for (var i = 0; i < 10; i++) {
      final take = rem > 49 ? 49 : rem;
      failScores[i] = take / 10.0;
      rem -= take;
    }
    assert(rem == 0, 'Không phân bổ đủ điểm rớt cho target=$targetCumGpa10');

    // Đặt 10 môn rớt vào các kỳ trước (mỗi kỳ ít nhất 1 môn, tối đa giữ đều)
    final allTermLabels = [
      ('2022-2023', 1),
      ('2022-2023', 2),
      ('2023-2024', 1),
      ('2023-2024', 2),
      ('2024-2025', 1),
      ('2024-2025', 2),
      ('2025-2026', 1),
    ];
    final priorLabels = allTermLabels.sublist(0, priorTermCount);
    final lastLabel = allTermLabels[priorTermCount];
    final buckets = List.generate(priorTermCount, (_) => <(String, int, double)>[]);
    for (var i = 0; i < 10; i++) {
      buckets[i % priorTermCount].add(('F$i', 1, failScores[i]));
    }
    for (var t = 0; t < priorTermCount; t++) {
      terms.add((year: priorLabels[t].$1, sem: priorLabels[t].$2, courses: buckets[t]));
    }
    // Kỳ cuối: 10 TC đạt điểm passScore (TBHK >= 5.0, rớt 0%, an toàn)
    terms.add((
      year: lastLabel.$1,
      sem: lastLabel.$2,
      courses: [for (var i = 0; i < 10; i++) ('P$i', 1, passScore)],
    ));

    return evalTerms(terms: terms, cohort: cohort);
  }

  group('Kiểm thử biên bộ luật cảnh báo học vụ (Mục 10 phản biện 953)', () {
    test('1. Điểm TB tích lũy sát ngưỡng theo năm 1–4 (thang 10)', () {
      final cases = <(int, double, AcademicWarningLevel)>[
        // Năm 1: ngưỡng Đỏ < 3,0; Vàng [3,0; 3,5); An toàn >= 3,5
        (1, 2.99, AcademicWarningLevel.warningRed),
        (1, 3.00, AcademicWarningLevel.warningYellow),
        (1, 3.49, AcademicWarningLevel.warningYellow),
        (1, 3.50, AcademicWarningLevel.safe),
        // Năm 2: ngưỡng Đỏ < 3,5; Vàng [3,5; 4,0); An toàn >= 4,0
        (2, 3.49, AcademicWarningLevel.warningRed),
        (2, 3.50, AcademicWarningLevel.warningYellow),
        (2, 3.99, AcademicWarningLevel.warningYellow),
        (2, 4.00, AcademicWarningLevel.safe),
        // Năm 3: ngưỡng Đỏ < 4,0; Vàng [4,0; 4,5); An toàn >= 4,5
        (3, 3.99, AcademicWarningLevel.warningRed),
        (3, 4.00, AcademicWarningLevel.warningYellow),
        (3, 4.49, AcademicWarningLevel.warningYellow),
        (3, 4.50, AcademicWarningLevel.safe),
        // Năm 4+: ngưỡng Đỏ < 4,5; Vàng [4,5; 5,0); An toàn >= 5,0
        (4, 4.49, AcademicWarningLevel.warningRed),
        (4, 4.50, AcademicWarningLevel.warningYellow),
        (4, 4.99, AcademicWarningLevel.warningYellow),
        (4, 5.00, AcademicWarningLevel.safe),
      ];

      for (final (year, gpa, expected) in cases) {
        final status = evalCumGpaAtYear(yearIndex: year, targetCumGpa10: gpa);
        expect(
          status.academicYearIndex,
          year,
          reason: 'Năm học sai ở ca year=$year gpa=$gpa',
        );
        expect(
          status.gpaLevel,
          expected,
          reason: 'Sai mức GPA ở year=$year gpa=$gpa (actual=${status.gpaLevel})',
        );
        expect(status.debtLevel, AcademicWarningLevel.safe);
        expect(status.recentLevel, AcademicWarningLevel.safe);
      }
    });

    test('2. Điểm TB học kỳ chính sát ngưỡng (kỳ đầu 2,0; các kỳ sau 2,5)', () {
      // Kỳ đầu khóa: 1.99 -> Đỏ, 2.00 -> An toàn
      // Dùng 10 TC (5 TC đạt? không, toàn rớt sẽ dính >50% rớt!).
      // Chỉ kiểm tra trực tiếp recentSemesterLevel hoặc dùng TBHK = 2.0/2.5
      // với 2 môn: 1 môn 5.0 (đạt 5 TC) và 1 môn điểm âm? Không thể:
      // min đạt = 5.0 nên 50% đạt đã đẩy TBHK >= 2.50!
      // Kiểm chứng bằng 50% đạt 5.0 + 50% rớt 0.0 -> TBHK đúng 2.50, tỷ lệ rớt đúng 50% (Vàng chứ không phải Đỏ).
      final firstFail = evalTerms(
        terms: [
          (year: '2023-2024', sem: 1, courses: [('A1', 10, 1.99)]),
        ],
      );
      expect(firstFail.recentLevel, AcademicWarningLevel.warningRed);

      // Kỳ đầu TBHK = 2.00: 6 TC điểm 0 + 4 TC điểm 5.0 => TBHK = 2.00.
      // Lưu ý: 6/10 = 60% rớt nên recentLevel tổng là Đỏ vì tiêu chí rớt >50%,
      // còn riêng điều kiện TBHK phải KHÔNG báo vi phạm TBHK (< 2.00).
      final firstExact = evalTerms(
        terms: [
          (
            year: '2023-2024',
            sem: 1,
            courses: [('F1', 6, 0.0), ('P1', 4, 5.0)],
          ),
        ],
      );
      expect(
        firstExact.recentMessage.toLowerCase(),
        isNot(contains('dưới ngưỡng')),
      );

      // Kỳ sau TBHK = 2.49 (5 TC 0.0 + 5 TC 4.98) -> Đỏ
      final nextBelow = evalTerms(
        terms: [
          (year: '2023-2024', sem: 1, courses: [('K1', 10, 8.0)]),
          (year: '2023-2024', sem: 2, courses: [('A1', 5, 0.0), ('A2', 5, 4.98)]),
        ],
      );
      expect(nextBelow.recentLevel, AcademicWarningLevel.warningRed);

      // Kỳ sau TBHK = 2.50 (5 TC 0.0 + 5 TC 5.0) -> không vi phạm TBHK (chỉ Vàng vì rớt đúng 50%)
      final nextExact = evalTerms(
        terms: [
          (year: '2023-2024', sem: 1, courses: [('K1', 10, 8.0)]),
          (year: '2023-2024', sem: 2, courses: [('F1', 5, 0.0), ('P1', 5, 5.0)]),
        ],
      );
      expect(nextExact.recentLevel, AcademicWarningLevel.warningYellow);
      expect(
        nextExact.recentMessage.toLowerCase(),
        isNot(contains('dưới ngưỡng')),
      );
    });

    test('3. Nợ tín chỉ sát biên: chế độ quy chế (>24) và biểu mẫu (>=24)', () {
      AcademicWarningLevel debtLevelFor(int debt, {bool? inclusive}) {
        final courses = <(String, int, double)>[
          if (debt > 0) ('F1', debt, 4.0),
          ('P1', 10, 8.0),
        ];
        return evalTerms(
          debtThresholdInclusive: inclusive,
          terms: [
            (year: '2023-2024', sem: 1, courses: courses),
            (year: '2023-2024', sem: 2, courses: [('P2', 10, 8.0)]),
          ],
        ).debtLevel;
      }

      // Quy chế QĐ 1774/475 (> 24 TC)
      expect(debtLevelFor(15, inclusive: false), AcademicWarningLevel.safe);
      expect(debtLevelFor(16, inclusive: false), AcademicWarningLevel.warningYellow);
      expect(debtLevelFor(20, inclusive: false), AcademicWarningLevel.warningYellow);
      expect(debtLevelFor(21, inclusive: false), AcademicWarningLevel.warningOrange);
      expect(debtLevelFor(24, inclusive: false), AcademicWarningLevel.warningOrange);
      expect(debtLevelFor(25, inclusive: false), AcademicWarningLevel.warningRed);

      // Tùy chọn theo chú thích biểu mẫu [10] (>= 24 TC)
      expect(debtLevelFor(23, inclusive: true), AcademicWarningLevel.warningOrange);
      expect(debtLevelFor(24, inclusive: true), AcademicWarningLevel.warningRed);
    });

    test('4. Tỷ lệ tín chỉ rớt trong kỳ sát biên: 29%, 30%, 50%, 51%', () {
      AcademicWarningLevel ratioLevelFor(int failCredits, int passCredits) {
        return evalTerms(
          terms: [
            (
              year: '2023-2024',
              sem: 2,
              courses: [
                ('F1', failCredits, 4.0),
                ('P1', passCredits, 8.0),
                ('GDTC01', 2, 4.0), // môn điều kiện bị loại khỏi mẫu số/tử số
              ],
            ),
          ],
        ).recentLevel;
      }

      expect(ratioLevelFor(29, 71), AcademicWarningLevel.safe);
      expect(ratioLevelFor(30, 70), AcademicWarningLevel.warningYellow);
      expect(ratioLevelFor(50, 50), AcademicWarningLevel.warningYellow);
      expect(ratioLevelFor(51, 49), AcademicWarningLevel.warningRed);
    });

    test('5. Đồng nhất ngưỡng Đỏ giữa khóa D22–D24 (QĐ 1774) và D25 (QĐ 475)', () {
      for (final cohort in ['D22', 'D23', 'D24', 'D25']) {
        expect(
          evalCumGpaAtYear(
            yearIndex: 1,
            targetCumGpa10: 2.99,
            cohort: cohort,
          ).gpaLevel,
          AcademicWarningLevel.warningRed,
          reason: 'cohort=$cohort GPA 2.99',
        );
        expect(
          evalCumGpaAtYear(
            yearIndex: 1,
            targetCumGpa10: 3.00,
            cohort: cohort,
          ).gpaLevel,
          AcademicWarningLevel.warningYellow,
          reason: 'cohort=$cohort GPA 3.00',
        );
        expect(
          evalTerms(
            cohort: cohort,
            debtThresholdInclusive: false,
            terms: [
              (year: '2023-2024', sem: 1, courses: [('F1', 24, 4.0), ('P1', 10, 8.0)]),
              (year: '2023-2024', sem: 2, courses: [('P2', 10, 8.0)]),
            ],
          ).debtLevel,
          AcademicWarningLevel.warningOrange,
          reason: 'cohort=$cohort debt 24 (>24 mode)',
        );
        expect(
          evalTerms(
            cohort: cohort,
            debtThresholdInclusive: false,
            terms: [
              (year: '2023-2024', sem: 1, courses: [('F1', 25, 4.0), ('P1', 10, 8.0)]),
              (year: '2023-2024', sem: 2, courses: [('P2', 10, 8.0)]),
            ],
          ).debtLevel,
          AcademicWarningLevel.warningRed,
          reason: 'cohort=$cohort debt 25 (>24 mode)',
        );
        expect(
          evalTerms(
            cohort: cohort,
            debtThresholdInclusive: true,
            terms: [
              (year: '2023-2024', sem: 1, courses: [('F1', 24, 4.0), ('P1', 10, 8.0)]),
              (year: '2023-2024', sem: 2, courses: [('P2', 10, 8.0)]),
            ],
          ).debtLevel,
          AcademicWarningLevel.warningRed,
          reason: 'cohort=$cohort debt 24 (>=24 mode)',
        );
        expect(
          evalTerms(
            cohort: cohort,
            terms: [
              (year: '2023-2024', sem: 2, courses: [('F1', 5, 4.0), ('P1', 5, 8.0)]),
            ],
          ).recentLevel,
          AcademicWarningLevel.warningYellow,
          reason: 'cohort=$cohort fail 50%',
        );
        expect(
          evalTerms(
            cohort: cohort,
            terms: [
              (year: '2023-2024', sem: 2, courses: [('F1', 6, 4.0), ('P1', 4, 8.0)]),
            ],
          ).recentLevel,
          AcademicWarningLevel.warningRed,
          reason: 'cohort=$cohort fail 60%',
        );
      }
    });
  });
}
