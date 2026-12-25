import 'package:flutter_test/flutter_test.dart';
import 'package:tdmu_compass/features/academic_warning/domain/services/warning_evaluation_service.dart';

import 'warning_level_case_loader.dart';

void main() {
  final service = WarningEvaluationService();

  for (final sample in WarningLevelCase.loadAll()) {
    test('hồ sơ mẫu ${sample.id}', () {
      final actual = WarningLevelCase.summarize(sample.evaluate(service));
      expect(actual, sample.expected);
    });
  }

  test('tính nguy cơ lần 2 khi hai học kỳ chính cùng vượt 50%', () {
    final recent = WarningLevelCase.byId('rot_tren_50_phan_tram');
    final previousRed = WarningLevelCase.byId('rot_qua_nua_tin_chi_trong_ky');
    final previousYellow = WarningLevelCase.byId('rot_mot_phan_trong_ky');

    bool hasConsecutiveRisk(WarningLevelCase previous) {
      final previousTerm = (previous.data['terms'] as List).single as Map;
      final term = {
        ...previousTerm,
        'semester': 1,
        'courses': [
          for (final course in previousTerm['courses'] as List)
            ['HK1_${course[0]}', course[1], course[2]],
        ],
      };
      return WarningLevelCase('nguy_co_lan_hai', {
        'terms': [term, ...(recent.data['terms'] as List)],
      }).evaluate(service).consecutiveWarningRisk;
    }

    expect(hasConsecutiveRisk(previousRed), isTrue);
    expect(hasConsecutiveRisk(previousYellow), isFalse);
  });
}
