# TDMU Compass (Đủ Tín) — Dữ liệu kiểm thử và Mã nguồn lõi

Kho lưu trữ này cung cấp bộ dữ liệu tổng hợp, mã nguồn lõi thuật toán lập lộ trình học lại và bộ kiểm thử đơn vị bộ luật cảnh báo học vụ phục vụ kiểm chứng và tái lập kết quả của bài báo khoa học sinh viên.

- **Tên bài báo:** Hệ thống cảnh báo sớm học vụ và gợi ý lộ trình học lại cho sinh viên
- **Mã bài:** 953
- **Hội thảo:** Hội thảo khoa học sinh viên năm 2026 *“Sinh viên với nghiên cứu và phát triển công nghệ số”*, Viện Công nghệ số, Trường Đại học Thủ Dầu Một
- **Tác giả:** Nguyễn Trọng Tín — Lớp D22CNTT06
- **Bản Web dùng thử:** https://tdmucompass.web.app/
- **Giấy phép:** MIT

> **Lưu ý về quyền riêng tư:** Kho lưu trữ này **không chứa** bảng điểm sinh viên thật, thông tin định danh cá nhân, dữ liệu khảo sát thô hay khóa cấu hình hệ thống. Toàn bộ 396 ca kiểm thử trong `benchmark/data/fresh/` là dữ liệu tổng hợp được sinh tự động bằng hạt giống cố định.

## Kiểm chứng nhanh

Yêu cầu **Python 3.9+** (không cần cài thêm thư viện ngoài):

```bash
git clone https://github.com/TQT2024/tdmu-compass-benchmark.git
cd tdmu-compass-benchmark
python benchmark/verify_results.py
```

Script sử dụng bộ kiểm tra ràng buộc độc lập `audit()` trong `benchmark/planner_generalization.py` để xác nhận lại từng lịch trình trong cả 396 ca (đủ môn, không trùng lặp, tiên quyết, song hành, trần tín chỉ, kỳ mở lớp, môn ghim, môn hoãn và sàn nợ kỳ đầu), đồng thời đối chiếu với kết quả tối ưu CP-SAT và chứng nhận cận dưới.

Kết quả đầu ra mong đợi:

```text
=== TDMU Compass Synthetic Benchmark Independent Verification ===
Total cases          : 396
Valid & complete     : 396/396
Optimal vs CP-SAT    : 395/396 (99.7%)
Proven certificates  : 390/390 valid (false certificates: 0)
Dart VM latency (ms) : median=1.748, p95=36.380, max=483.783
CP-SAT latency (ms)  : median=41.534, p95=316.406, max=1256.870 (incl. model build)
VERIFICATION PASSED.
```

## Kết quả thực nghiệm chính

### Bảng 1. Đánh giá thuật toán lập lộ trình trên 396 ca tổng hợp độc lập

| Phương pháp | Hợp lệ đầy đủ | Đạt số kỳ tối ưu | Trung vị / 95% / Cực đại |
| --- | :---: | :---: | :---: |
| Bước 1 (tham lam tô-pô thuần) | 378/396 (95,5%) | 302/396 (76,3%) | 0,793 / 5,356 / 18,587 ms |
| **Đủ 2 bước (tham lam + quay lui, lan truyền ràng buộc)** | **396/396 (100%)** | **395/396 (99,7%)** | **1,748 / 36,380 / 483,783 ms** |
| CP-SAT (đối chứng, Python, gồm dựng mô hình) | 396/396 (100%) | 396/396 (100%) | 41,534 / 316,406 / 1.256,870 ms |

*Ghi chú: Đủ 2 bước tự chứng minh tối ưu được 390/396 ca (0 chứng nhận sai); 1 ca còn lại dư 1 kỳ và được gắn nhãn “chưa chứng minh”.*

### Bảng 2. Kiểm thử đơn vị bộ luật cảnh báo học vụ (40/40 đạt)

| Nhóm kiểm thử | Số ca | Nội dung kiểm chứng chính |
| --- | :---: | --- |
| Hồ sơ chuẩn và nguy cơ lần hai | 27 | 26 hồ sơ mẫu dùng chung và 1 ca cảnh báo hai học kỳ chính liên tiếp |
| Thay đổi cấu hình quy tắc | 8 | Tắt/bật từng ngưỡng cảnh báo và phương pháp xác định năm học |
| **Kiểm thử biên sát ngưỡng** | **5** | Điểm trung bình tích lũy đúng **3,0** (Vàng) / dưới 3,0 (Đỏ) cùng các mốc 3,5; 4,0; 4,5; điểm trung bình học kỳ **2,0 / 2,5**; nợ đúng **24 tín chỉ** (Cam theo quy chế `> 24` hoặc Đỏ khi bật tùy chọn theo biểu mẫu [10], **25 tín chỉ** Đỏ); tỷ lệ rớt đúng **50%** (Vàng) / trên 50% (Đỏ); tính nhất quán ngưỡng Đỏ giữa các khóa D22–D25 |

## Thiết kế bộ 396 ca tổng hợp

Mỗi họ ràng buộc gồm **66 ca**: 60 ca chính (cỡ 8, 16, 32 và 64 học phần; mỗi cỡ 15 ca) và 6 ca khảo sát quy mô (cỡ 96 và 128 học phần; mỗi cỡ 3 ca). Tất cả đều kèm lịch chứng kiến hợp lệ để bảo đảm tồn tại nghiệm.

| Họ ràng buộc | Hạt giống | Đặc điểm mô phỏng |
| --- | :---: | --- |
| `packing` | `2026121671` | Đóng gói tín chỉ sát trần sức chứa, ít phụ thuộc |
| `long_chain` | `2026121672` | Chuỗi tiên quyết kéo dài xuyên nhiều học kỳ |
| `layered_dag` | `2026121673` | Đồ thị nhiều lớp, mỗi môn có thể nhiều tiền nhiệm |
| `scarce_offerings` | `2026121674` | Kỳ mở lớp thưa theo năm và một số kỳ ngừng mở |
| `corequisite_groups` | `2026121675` | Nhiều nhóm môn song hành xen kẽ môn tiên quyết |
| `student_preferences` | `2026121676` | Kết hợp ghim kỳ đầu, hoãn môn, kỳ không mở và sàn nợ |

## Cấu trúc kho lưu trữ

| Đường dẫn | Mô tả |
| --- | --- |
| `benchmark/verify_results.py` | Script kiểm chứng độc lập toàn bộ 396 lịch trình (chạy trực tiếp bằng Python chuẩn) |
| `benchmark/planner_generalization.py` | Bộ sinh dữ liệu tổng hợp, mô hình đối chứng CP-SAT và hàm kiểm tra ràng buộc `audit()` |
| `benchmark/planner_termfill_evaluation.py` | Kịch bản khóa giao thức và tổng hợp kết quả đánh giá 396 ca |
| `benchmark/data/fresh/` | Giao thức khóa (`protocol.json`), đầu vào (`inputs.json`), kết quả CP-SAT (`oracle.json`), đầu ra thuật toán (`planner.json`), báo cáo tổng hợp (`results.json`) và thống kê thời gian (`timing.json`) |
| `planner_core_dart/` | 8 tệp mã nguồn lõi lập lộ trình thuần Dart và tệp kiểm chứng Bước 1 cùng ví dụ 5 môn Mục 3.3 |
| `warning_rules_tests/` | Bộ dữ liệu ca chuẩn JSON và 3 tệp kiểm thử đơn vị bộ luật cảnh báo học vụ |

*Lưu ý: Các tệp trong `planner_core_dart/` và `warning_rules_tests/` được trích xuất từ ứng dụng Flutter đầy đủ để phục vụ minh bạch mã nguồn và đối chiếu thuật toán. Để tái lập kiểm chứng nhanh mà không cần dựng lại toàn bộ ứng dụng, vui lòng chạy `python benchmark/verify_results.py`.*

## Liên hệ

Mọi trao đổi về dữ liệu tổng hợp hoặc thuật toán xin liên hệ tác giả qua email: `2224802010603@student.tdmu.edu.vn`.
