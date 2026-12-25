import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tdmu_compass/features/academic_warning/domain/entities/warning_level_rules.dart';
import 'package:tdmu_compass/features/academic_warning/domain/services/warning_evaluation_service.dart';

import 'warning_level_case_loader.dart';

void main() {
  test('giá trị Dart khớp shared/warning_level_rules.json', () {
    final shared =
        jsonDecode(File('shared/warning_level_rules.json').readAsStringSync())
            as Map<String, dynamic>;
    const rules = WarningLevelRules.current;
    expect(shared, {
      'study_year_method': rules.studyYearMethod.wireValue,
      'near_gpa_margin_scale10': rules.nearGpaMarginScale10,
      'near_gpa_margin_scale4': rules.nearGpaMarginScale4,
      'failed_credit_ratio_red_limit':
          WarningLevelRules.failedCreditRatioRedLimit,
      'failed_credit_ratio_yellow_minimum':
          WarningLevelRules.failedCreditRatioYellowMinimum,
      'raises_level': {
        'gpa_near_threshold': rules.gpaNearThresholdRaisesLevel,
        'load_out_of_range': rules.loadOutOfRangeRaisesLevel,
        'attendance': rules.attendanceRaisesLevel,
      },
    });
  });

  Map<String, dynamic> run(String caseId, WarningLevelRules rules) =>
      WarningLevelCase.summarize(
        WarningLevelCase.byId(
          caseId,
        ).evaluate(WarningEvaluationService(levelRules: rules)),
      );

  group('đổi một giá trị thì đúng tiêu chí đó đổi', () {
    test('điểm sát ngưỡng', () {
      const off = WarningLevelRules(gpaNearThresholdRaisesLevel: false);
      expect(run('diem_tich_luy_sat_nguong', off)['overall'], 'safe');
      expect(run('diem_tich_luy_duoi_nguong', off)['overall'], 'red');
    });

    test('khoảng sát ngưỡng', () {
      const narrow = WarningLevelRules(nearGpaMarginScale10: 0.1);
      expect(run('diem_tich_luy_sat_nguong', narrow)['gpa'], 'safe');
    });

    test('đăng ký thiếu hoặc vượt tín chỉ', () {
      const on = WarningLevelRules(loadOutOfRangeRaisesLevel: true);
      expect(run('dang_ky_thieu_tin_chi', on)['recent'], 'yellow');
      expect(run('dang_ky_vuot_tin_chi', on)['recent'], 'yellow');
      expect(run('thieu_tin_chi_kem_rot_mot_phan', on)['recent'], 'yellow');
      expect(run('rot_mot_phan_trong_ky', on)['recent'], 'yellow');
    });

    test('tiêu chí chỉ nhắc thì không tạo mục tiêu ra khỏi cảnh báo', () {
      final status = WarningLevelCase.byId(
        'dang_ky_thieu_tin_chi',
      ).evaluate(WarningEvaluationService());
      expect(WarningLevelCase.summarize(status)['overall'], 'safe');
      expect(status.exitTargets.semester, isNull);
      expect(status.recentMessage, contains('thấp hơn mức tối thiểu'));
    });

    test('điểm học kỳ dưới ngưỡng vẫn Đỏ khi tắt hết tiêu chí tự đặt', () {
      const off = WarningLevelRules(loadOutOfRangeRaisesLevel: false);
      expect(run('diem_hoc_ky_duoi_nguong', off)['recent'], 'red');
    });

    test('chuyên cần', () {
      const on = WarningLevelRules(attendanceRaisesLevel: true);
      expect(run('chuyen_can_khong_dat_hoc_vu_an_toan', on)['overall'], 'red');
      expect(run('chuyen_can_khong_dat_no_vang', on)['headline'], 'red');
      expect(run('chuyen_can_khong_dat_no_cam', on)['headline'], 'orange');
      expect(run('chuyen_can_can_chu_y', on)['overall'], 'yellow');
    });

    test('năm học tính theo tín chỉ và tùy chọn theo số học kỳ', () {
      const byCredits = WarningLevelRules(
        studyYearMethod: StudyYearMethod.creditsOnly,
      );
      final creditsResult = run('nam_hoc_cao_hon_theo_so_hoc_ky', byCredits);
      expect(creditsResult['academic_year'], 1);
      expect(creditsResult['gpa'], 'safe');

      const maxBySemesters = WarningLevelRules(
        studyYearMethod: StudyYearMethod.maxCreditsSemesters,
      );
      final maxResult = run('nam_hoc_cao_hon_theo_so_hoc_ky', maxBySemesters);
      expect(maxResult['academic_year'], 4);
      expect(maxResult['gpa'], 'red');
    });
  });
}
