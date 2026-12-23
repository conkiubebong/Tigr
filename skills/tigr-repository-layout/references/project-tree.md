# Mẫu cây project Tigr (chi tiết)

Dùng cho chương trình chạy được (app, tool, có hoặc không có UI). Module thư viện và toolkit theo các mục khác trong `SKILL.md`.
Chỉ tạo thư mục khi đã có nội dung. Tên file dưới đây là ví dụ đặt tên, không bắt buộc đủ.

## Cây đầy đủ

```text
<app>/
├── main.tg                    entrypoint duy nhất: đọc tham số, gọi app, trả mã thoát
├── app/
│   ├── app.tg                 dựng cửa sổ, vòng frame, chuyển màn hình
│   ├── core/                  logic, không import UI
│   │   ├── config.tg          đọc/ghi cấu hình
│   │   ├── jobs.tg            tác vụ nền, hàng đợi lệnh về luồng UI
│   │   ├── i18n.tg            chọn ngôn ngữ
│   │   ├── lang_vi.tg         chuỗi từng ngôn ngữ (lang_en.tg, ...)
│   │   ├── <domain>/          một thư mục mỗi mảng: adb/ devices/ video/ store/ update/
│   │   └── logic/             hàm native nhỏ: prefs, quyền, trạng thái hệ điều hành
│   ├── features/              một thư mục mỗi màn hình hoặc chế độ
│   │   └── <feature>/
│   │       ├── view.tg        vẽ giao diện
│   │       ├── actions.tg     xử lý thao tác, gọi core
│   │       └── state.tg       trạng thái của màn hình
│   ├── widgets/               control dùng lại: theme.tg, icons.tg, dialogs.tg, draw.tg
│   └── platform/              cửa sổ, input, hộp thoại hệ điều hành
│       ├── windows/
│       └── linux/
├── updater/                   tự cập nhật, build riêng
├── <sub-project>/             chương trình thứ hai, có main.tg riêng, giữ nguyên khối
├── resources/                 icon, font, ảnh, file dữ liệu đi kèm
├── tools/                     build.ps1, script phụ (.ps1 hoặc .tg)
│   ├── windows/
│   └── linux/
├── docs/
├── test/
│   ├── run_tests.ps1          lệnh chạy test duy nhất
│   ├── unit/                  theo đúng đường dẫn mã nguồn
│   │   └── core/<domain>/test_<file>.tg
│   ├── ui/                    test UI qua MCP: test_smoke.tg, test_<feature>.tg
│   └── support/               harness, fake server, dữ liệu mẫu
├── modules/                   module cài vào, không commit
├── work/                      log, build, ảnh chụp, ghi chú; không commit
├── README.md
├── MODULE_MAP.md              thư mục nào làm việc gì, module nào đang dùng
├── LICENSE
├── .gitattributes
└── .gitignore
```

## Project nhỏ

```text
<app>/
├── main.tg
├── app/
│   ├── app.tg
│   ├── core/
│   └── widgets/
├── tools/build.ps1
├── test/{run_tests.ps1, unit/}
├── README.md
└── .gitignore
```

## Quy tắc

- Đặt tên file và thư mục bằng `snake_case`; tên nói việc file làm. Không dùng `utils.tg`, `misc.tg`, `part1.tg`.
- File quá khoảng 500 dòng thì tách theo chức năng.
- `app/core/` không import `features/`, `widgets/`, `platform/`.
- `features/` không import lẫn nhau; phần dùng chung đưa xuống `core/` hoặc `widgets/`.
- Code riêng từng hệ điều hành nằm trong `platform/<os>/`, không đặt thành file `main_<os>.tg` ở gốc.
- Không tạo `tigr.toml` và `tigr.lock`.
- Chỉ một nhánh remote `main`.

## .gitignore

```gitignore
modules/
work/
__tgcache__/
*.exe
*.zip
*.log
```

## Dạng cũ cần bỏ

| Đang có | Chuyển thành |
| --- | --- |
| `app_main.tg`, `cli.tg`, `gui.tg` ở gốc | `main.tg` (phần thân vào `app/`) |
| `src/core`, `src/ui`, `src/features` | `app/core`, `app/widgets` và `app/platform`, `app/features` |
| `core/`, `native_logic/` ở gốc | `app/core/`, `app/core/logic/` |
| `tests/`, `test/<tên>/t.tg` | `test/unit/.../test_<file>.tg`, `test/ui/` |
| `build.ps1`, `run_tests.ps1` ở gốc | `tools/build.ps1`, `test/run_tests.ps1` |
| `assets/` | `resources/` |
| `out/`, `bin/`, `BACKUP/`, `output/`, `modules-replaced/` | `work/` hoặc xóa |
| `PLAN.md`, `SKILL.md`, `CLAUDE.md` ở gốc | `work/` (ghi chú nội bộ) |
