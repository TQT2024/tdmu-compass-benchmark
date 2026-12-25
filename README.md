# tdmu-compass-benchmark

Gói dữ liệu tổng hợp, mã nguồn lõi thuật toán lập lộ trình học lại và bộ kiểm thử đơn vị bộ luật cảnh báo phục vụ tái lập kết quả bài báo **ID 953**: *“Hệ thống cảnh báo sớm học vụ và gợi ý lộ trình học lại cho sinh viên”* (Hội thảo khoa học sinh viên năm 2026, Viện Công nghệ số, Trường Đại học Thủ Dầu Một).

> **Lưu ý quyền riêng tư:** Kho này **không chứa** bảng điểm sinh viên thật, thông tin định danh cá nhân, cấu hình Firebase hay dữ liệu khảo sát thô. Toàn bộ 396 ca trong `benchmark/data/fresh/` là dữ liệu tổng hợp sinh tự động theo hạt giống cố định.

## Cấu trúc thư mục

```text
tdmu-compass-benchmark/
├── benchmark/
│   ├── planner_generalization.py        # Bộ sinh dữ liệu tổng hợp, oracle CP-SAT và bộ kiểm độc lập
│   ├── planner_termfill_evaluation.py   # Kịch bản khóa phiên bản và đánh giá 396 ca mới
│   ├── verify_results.py                # Script kiểm chứng độc lập không cần cài thư viện ngoài
│   └── data/fresh/
│       ├── protocol.json                # Giao thức khóa mã, hạt giống 2026121671–2026121676
│       ├── inputs.json                  # 396 ca dữ liệu tổng hợp (8–128 học phần, 6 họ ràng buộc)
│       ├── oracle.json                  # Kết quả tối ưu đối chứng CP-SAT (OR-Tools 9.15, 3 giây/ca)
│       ├── planner.json                 # Lịch đầu ra của thuật toán 2 bước (hybrid-termfill-2026-12-16)
│       ├── results.json                 # Báo cáo tổng hợp gốc
│       └── timing.json                  # Thống kê thời gian chạy Dart VM và CP-SAT
├── planner_core_dart/                   # Lõi lập lộ trình thuần Dart & test kiểm chứng Bước 1/ví dụ Mục 3.3
│   ├── topological_retake_planner_service.dart
│   ├── planner_optimality_service.dart
│   ├── planner_exact_search.dart
│   ├── planner_term_fill_search.dart
│   ├── planner_deadline_priority.dart
│   ├── planner_schedule_validator.dart
│   ├── planner_constraint_rules.dart
│   ├── offering_term_rules.dart
│   └── paper_revision_verification_test.dart
├── warning_rules_tests/                 # Bộ ca chuẩn & kiểm thử đơn vị sát ngưỡng (40/40 đạt)
│   ├── warning_level_cases.json
│   ├── warning_level_rules.json
│   ├── warning_level_cases_test.dart
│   ├── warning_level_rules_test.dart
│   └── warning_boundary_thresholds_test.dart
└── LICENSE                              # MIT License
```

## Tóm tắt kết quả đã kiểm chứng

- **Bộ 396 ca tổng hợp độc lập** (`6 họ ràng buộc × 6 cỡ 8–128 học phần`, hạt giống `2026121671–2026121676`):
  - **Bước 1 (tham lam tô-pô thuần):** 378/396 hợp lệ đầy đủ (95,5%), 302/396 đạt số kỳ tối ưu (76,3%).
  - **Đủ 2 bước (tham lam + quay lui/lan truyền ràng buộc):** **396/396 hợp lệ đầy đủ (100%)**, **395/396 đạt số kỳ tối ưu (99,7%)**, **390/390 chứng nhận `proven` đúng đối chứng (0 chứng nhận sai)**.
  - **Thời gian chạy trung vị (Dart VM):** 1,7 ms (95% dưới 36 ms, cực đại 484 ms) so với CP-SAT trên Python 41,5 ms (95% dưới 316 ms, cực đại 1.257 ms, gồm dựng mô hình).
- **Bộ luật cảnh báo học vụ:** **40/40 kiểm thử đơn vị đạt** (26 hồ sơ chuẩn, 1 ca nguy cơ lần hai, 8 ca đổi cấu hình quy tắc và 5 nhóm biên sát ngưỡng gồm điểm trung bình tích lũy 3,0/3,5/4,0/4,5 và cận sát, điểm trung bình học kỳ 2,0/2,5, nợ 15–24 tín chỉ, tỷ lệ rớt 29%–51%, nhất quán ngưỡng Đỏ giữa khóa D22–D25).

## Kiểm chứng nhanh (không cần cài thêm gói)

Yêu cầu Python 3.9+. Chạy từ thư mục gốc của kho:

```bash
python benchmark/verify_results.py
```

Script đọc trực tiếp `benchmark/data/fresh/inputs.json`, `oracle.json`, `planner.json` và `timing.json`, dùng bộ kiểm tra ràng buộc độc lập `audit()` trong `planner_generalization.py` để xác nhận từng lịch trong cả 396 ca (đủ môn, không trùng, tiên quyết, song hành, trần tín chỉ, kỳ mở, môn ghim, môn hoãn và sàn nợ kỳ đầu), đồng thời đối chiếu với nghiệm tối ưu CP-SAT và chứng nhận cận dưới.

## Reproducibility Overview (English)

This repository provides the synthetic benchmark suite (396 instances across 6 constraint families and sizes 8–128 courses, fixed seeds `2026121671–2026121676`), CP-SAT oracle outputs, core pure-Dart scheduling source files, and 40 unit tests for academic warning boundary rules from Paper ID 953 (*TDMU Student Scientific Conference 2026*). **No real student transcripts, personal identifiers, or backend credentials are included.** Run `python benchmark/verify_results.py` to independently audit all 396 schedules against constraints and CP-SAT optimal bounds.
