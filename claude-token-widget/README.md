# Claude Token

Widget desktop cho macOS 13+: token Claude Code hôm nay / 7 ngày theo model, và % limit.

Cài hoặc cập nhật (cần Xcode Command Line Tools): `./build.sh`

- Kéo để di chuyển; chuột phải: Làm mới, Mở khi đăng nhập, Thoát.
- Token: đọc `~/.claude/projects/**/*.jsonl`, chỉ gồm Claude Code chạy trên máy này. "in" gồm cả cache write; tổng gồm cả cache read.
- % limit: dùng đăng nhập Claude Code trong Keychain, gọi `api.anthropic.com/api/oauth/usage` mỗi 5 phút. Endpoint này không có tài liệu chính thức, có thể hỏng khi Anthropic thay đổi. Đăng nhập hết hạn thì widget chạy `claude -p /usage` (không gọi model) để CLI tự làm mới.
- Gỡ: tắt "Mở khi đăng nhập", Thoát, xóa `~/Applications/Claude Token.app`.
