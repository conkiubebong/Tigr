# Graph CLI

`tigrc graph` nhận một tệp `.tg` và các thư mục import từ `--path`. Tạo thư mục `Tigr-Graph` cạnh entry trước khi chạy trực tiếp. CLI thoát 2 nếu định dạng không được hỗ trợ, thoát 1 nếu đường dẫn đầu ra thiếu hoặc trỏ tới tệp. Sau khi khai báo kiểu và kiểm ownership thành công, lệnh xuất các bảng nhị phân và `graph.md`.

Công cụ lập bản đồ nhiều ngôn ngữ trong prototype ViewPhone gọi backend Tigr này và dùng parser riêng cho Rust, Python, Go và C.
