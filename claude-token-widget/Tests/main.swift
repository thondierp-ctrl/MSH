// swiftc Sources/UsageCore.swift Tests/main.swift -o /tmp/t && /tmp/t
import Foundation

var failed = 0
func check<T: Equatable>(_ a: T, _ b: T, _ name: String) {
    if a != b { failed += 1; print("FAIL \(name): \(a) != \(b)") } else { print("ok   \(name)") }
}

let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
let sub = dir.appendingPathComponent("-p/sess/subagents")
try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
var cal = Calendar(identifier: .gregorian)
cal.timeZone = TimeZone(identifier: "Asia/Ho_Chi_Minh")!
let now = Date()
let iso = ISO8601DateFormatter()
iso.formatOptions.insert(.withFractionalSeconds)

func line(_ id: String, _ out: Int, _ time: Date, _ model: String = "claude-opus-5-6", type: String = "assistant") -> String {
    #"{"type":"\#(type)","requestId":"r\#(id)","timestamp":"\#(iso.string(from: time))","message":{"id":"\#(id)","model":"\#(model)","usage":{"input_tokens":10,"output_tokens":\#(out),"cache_creation_input_tokens":100,"cache_read_input_tokens":1000}}}"#
}
let midnight = cal.startOfDay(for: now)
let f1 = dir.appendingPathComponent("-p/a.jsonl")
let a = [line("1", 1, now), line("1", 50, now), line("1", 50, now),            // trùng: giữ 50
         line("2", 5, midnight.addingTimeInterval(-1)),                         // 23:59:59 hôm qua, giờ VN
         line("3", 9, now.addingTimeInterval(-9 * 86400)),                      // quá 7 ngày
         line("4", 9, now, "<synthetic>"), line("5", 9, now, type: "user"), "{hỏng \"usage\""]
try (a.joined(separator: "\n") + "\n").write(to: f1, atomically: true, encoding: .utf8)
try (line("1", 50, now) + "\n" + line("6", 7, now, "claude-haiku-4-5-20251001") + "\n")
    .write(to: sub.appendingPathComponent("b.jsonl"), atomically: true, encoding: .utf8)

let sc = LogScanner(roots: [dir])
var s = sc.scan(now: now, calendar: cal)
check(s.today, Tokens(input: 20, output: 57, cacheWrite: 200, cacheRead: 2000), "hôm nay, khử trùng, subagent")
check(s.week.output, 62, "7 ngày")
check(s.days.count, 7, "đủ 7 ngày")
check(s.days[5].tokens.output, 5, "ranh giới nửa đêm theo múi giờ")
check(s.models.map(\.name), ["Opus 5.6", "Haiku 4.5"], "model, thứ tự")

// Ghi tiếp, dòng cuối ghi dở
let h = try FileHandle(forWritingTo: f1)
h.seekToEndOfFile()
let l7 = Data((line("7", 3, now) + "\n").utf8)
h.write(l7.prefix(60))
check(sc.scan(now: now, calendar: cal), s, "dòng dở chưa tính")
h.write(l7.dropFirst(60))
s = sc.scan(now: now, calendar: cal)
check(s.today.output, 60, "dòng hoàn tất được tính một lần")
check(sc.scan(now: now, calendar: cal), s, "quét lại không cộng dồn")
check(sc.scan(now: now.addingTimeInterval(86400), calendar: cal).today.total, 0, "sang ngày mới")

check(prettyModel("claude-3-5-sonnet-20241022"), "Sonnet 3.5", "tên cũ")
check(prettyModel("claude-opus-5-6[1m]"), "Opus 5.6", "[1m]")
check([999, 1000, 99_960, 999_600, 1_234_567].map(shortNumber), ["999", "1.0K", "100K", "1.0M", "1.2M"], "rút gọn số")

let lim = parseLimits(Data(#"{"five_hour":{"utilization":12.5,"resets_at":"2026-12-26T10:00:00.943648+00:00"},"seven_day":{"utilization":40,"resets_at":null},"seven_day_opus":null}"#.utf8))
check(lim?.map(\.percent) ?? [], [12.5, 40], "limit")
check(lim?[0].resetsAt, parseISO("2026-12-26T10:00:00Z"), "resets_at 6 chữ số lẻ")
check(parseLimits(Data("{}".utf8)) == nil, true, "limit rỗng")
let c = Credentials(json: Data(#"{"claudeAiOauth":{"accessToken":"x","expiresAt":1798274274000}}"#.utf8))
check(c?.expiresAt, Date(timeIntervalSince1970: 1798274274), "expiresAt ms")

let dump = """
    "svce"<blob>="Claude Code-credentials"
    "svce"<blob>="Claude Code-credentials-1a2b3c4d"
    "svce"<blob>="Claude Code-credentials"
    "svce"<blob>="Safari"
    "svce"<blob>=<NULL>
"""
check(keychainServices(in: Data(dump.utf8), prefix: "Claude Code-credentials"),
      ["Claude Code-credentials", "Claude Code-credentials-1a2b3c4d"], "tên mục Keychain")

try FileManager.default.removeItem(at: dir)
if CommandLine.arguments.contains("--real") {
    let t0 = Date()
    let r = LogScanner().scan()
    print("log thật:", r.today, r.models.map(\.name), String(format: "%.2fs", Date().timeIntervalSince(t0)))
}
exit(failed == 0 ? 0 : 1)
