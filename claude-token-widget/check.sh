#!/bin/bash
# Kiểm tra từng bước lấy % limit. Không in token, email hay tổ chức.
exec /usr/bin/python3 - <<'PY'
import json, subprocess, time

r = subprocess.run(["security", "find-generic-password", "-s", "Claude Code-credentials", "-w"],
                   capture_output=True, text=True)
print("1. Keychain: mã", r.returncode)
try:
    d = json.loads(r.stdout)
except ValueError:
    raise SystemExit("   Nội dung không phải JSON, dài %d ký tự" % len(r.stdout.strip()))
print("   Các mục:", sorted(d))
c = d.get("claudeAiOauth") or {}
if not c.get("accessToken"):
    raise SystemExit("2. KHÔNG có đăng nhập claude.ai -> chạy claude, gõ /login")
left = (c.get("expiresAt") or 0) / 1000 - time.time()
print("2. Đăng nhập: %s %.1f giờ, gói %s, quyền %s" % (
    "còn hạn" if left > 0 else "HẾT HẠN", abs(left) / 3600, c.get("subscriptionType"), c.get("scopes")))

# Token đi qua stdin để không lộ trong danh sách tiến trình.
cfg = 'header = "Authorization: Bearer %s"\nheader = "anthropic-beta: oauth-2025-04-20"\n' % c["accessToken"]
r = subprocess.run(["curl", "-sS", "-m", "20", "-w", "\n%{http_code}", "-K", "-",
                    "https://api.anthropic.com/api/oauth/usage"], input=cfg, capture_output=True, text=True)
body, _, code = r.stdout.rpartition("\n")
print("3. API: HTTP", code, r.stderr.strip())
try:
    o = json.loads(body)
except ValueError:
    raise SystemExit("   Trả lời không phải JSON")
if code != "200":
    e = o.get("error")
    raise SystemExit("   Lỗi: %s" % (e.get("message") if isinstance(e, dict) else e))
for k, v in o.items():
    if isinstance(v, dict) and "utilization" in v:
        print("   %s: %s%%, reset %s" % (k, v["utilization"], v.get("resets_at")))
print("   Các trường:", sorted(o))
PY
