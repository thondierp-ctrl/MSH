import Foundation

// MARK: - Token từ log ~/.claude/projects

struct Tokens: Equatable {
    var input = 0, output = 0, cacheWrite = 0, cacheRead = 0
    var total: Int { input + output + cacheWrite + cacheRead }

    static func += (a: inout Tokens, b: Tokens) {
        a.input += b.input
        a.output += b.output
        a.cacheWrite += b.cacheWrite
        a.cacheRead += b.cacheRead
    }
}

struct ModelUsage: Equatable {
    let name: String
    var today = Tokens()
    var week = Tokens()
}

struct DayUsage: Equatable {
    let date: Date
    var tokens = Tokens()
}

struct TokenSummary: Equatable {
    var today = Tokens()
    var week = Tokens()
    var models: [ModelUsage] = []   // giảm dần theo tổng 7 ngày
    var days: [DayUsage] = []       // 7 ngày, cũ -> mới, phần tử cuối là hôm nay
}

func parseISO(_ s: String) -> Date? {
    // Bỏ phần lẻ của giây: log có 3 chữ số, API có 6.
    let clean = s.replacingOccurrences(of: "\\.[0-9]+", with: "", options: .regularExpression)
    return isoFormatter.date(from: clean)
}
private let isoFormatter = ISO8601DateFormatter()

/// "claude-opus-5-6" -> "Opus 5.6", "claude-3-5-sonnet-20241022" -> "Sonnet 3.5"
func prettyModel(_ id: String) -> String {
    let base = id.split(separator: "[").first.map(String.init) ?? id
    var name = ""
    var version: [String] = []
    for p in base.split(separator: "-") where p != "claude" {
        if p.allSatisfy(\.isNumber) {
            if p.count < 3 { version.append(String(p)) }   // bỏ hậu tố ngày
        } else if name.isEmpty {
            name = p.prefix(1).uppercased() + p.dropFirst()
        }
    }
    if name.isEmpty { return id }
    return version.isEmpty ? name : name + " " + version.joined(separator: ".")
}

func shortNumber(_ n: Int) -> String {
    let d = Double(n)
    func f(_ v: Double, _ unit: String) -> String {
        String(format: v < 99.95 ? "%.1f" : "%.0f", v) + unit
    }
    if n < 1_000 { return "\(n)" }
    if d < 999_500 { return f(d / 1e3, "K") }
    if d < 999_500_000 { return f(d / 1e6, "M") }
    return f(d / 1e9, "B")
}

/// Đọc tăng dần: mỗi file nhớ vị trí đã đọc. Không thread-safe, chỉ gọi từ một queue.
final class LogScanner {
    private struct Entry { let time: Date; let model: String; let tokens: Tokens }

    private let roots: [URL]
    private var offsets: [String: UInt64] = [:]
    private var entries: [String: Entry] = [:]   // khóa message.id + requestId

    init(roots: [URL] = LogScanner.defaultRoots) { self.roots = roots }

    static var defaultRoots: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [".claude/projects", ".config/claude/projects"].map { home.appendingPathComponent($0) }
    }

    func scan(now: Date = Date(), calendar: Calendar = .current) -> TokenSummary {
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -6, to: today)!

        for root in roots { readRoot(root.resolvingSymlinksInPath(), since: start) }
        entries = entries.filter { $0.value.time >= start }

        var s = TokenSummary()
        s.days = (0..<7).map { DayUsage(date: calendar.date(byAdding: .day, value: $0, to: start)!) }
        var models: [String: ModelUsage] = [:]
        for e in entries.values {
            let day = calendar.startOfDay(for: e.time)
            guard let i = s.days.firstIndex(where: { $0.date == day }) else { continue }
            s.days[i].tokens += e.tokens
            s.week += e.tokens
            var m = models[e.model] ?? ModelUsage(name: e.model)
            m.week += e.tokens
            if day == today {
                s.today += e.tokens
                m.today += e.tokens
            }
            models[e.model] = m
        }
        s.models = models.values.sorted { ($0.week.total, $1.name) > ($1.week.total, $0.name) }
        return s
    }

    private func readRoot(_ root: URL, since: Date) {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { return }
        for case let url as URL in files where url.pathExtension == "jsonl" {
            guard let v = try? url.resourceValues(forKeys: Set(keys)),
                  let modified = v.contentModificationDate, modified >= since,
                  let size = v.fileSize else { continue }
            var offset = offsets[url.path] ?? 0
            if UInt64(size) < offset { offset = 0 }     // file bị ghi lại
            if UInt64(size) == offset { continue }
            offsets[url.path] = readFile(url, from: offset, since: since)
        }
    }

    /// Trả về vị trí ngay sau dòng trọn vẹn cuối cùng (dòng đang ghi dở để lần sau).
    private func readFile(_ url: URL, from start: UInt64, since: Date) -> UInt64 {
        guard let h = try? FileHandle(forReadingFrom: url) else { return start }
        defer { try? h.close() }
        guard (try? h.seek(toOffset: start)) != nil else { return start }
        var offset = start
        var carry = Data()
        while let chunk = try? h.read(upToCount: 4 << 20), !chunk.isEmpty {
            carry.append(chunk)
            guard let last = carry.lastIndex(of: 10) else { continue }
            let complete = carry[carry.startIndex...last]
            for line in complete.split(separator: 10) { parse(line, since: since) }
            offset += UInt64(complete.count)
            carry = Data(carry[(last + 1)...])
        }
        return offset
    }

    private static let marker = Data("\"usage\"".utf8)

    private func parse(_ line: Data, since: Date) {
        guard line.range(of: Self.marker) != nil,
              let o = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              o["type"] as? String == "assistant",
              let m = o["message"] as? [String: Any],
              let u = m["usage"] as? [String: Any],
              let model = m["model"] as? String, model != "<synthetic>",
              let time = (o["timestamp"] as? String).flatMap(parseISO), time >= since
        else { return }

        func n(_ k: String) -> Int { (u[k] as? NSNumber)?.intValue ?? 0 }
        let t = Tokens(input: n("input_tokens"), output: n("output_tokens"),
                       cacheWrite: n("cache_creation_input_tokens"), cacheRead: n("cache_read_input_tokens"))
        let key: String
        if let id = m["id"] as? String {
            key = id + "|" + (o["requestId"] as? String ?? "")
        } else {
            key = o["uuid"] as? String ?? UUID().uuidString
        }
        // Một response ghi thành nhiều dòng (và lặp lại khi resume session): chỉ giữ bản đầy đủ nhất.
        if let old = entries[key], old.tokens.total >= t.total { return }
        entries[key] = Entry(time: entries[key]?.time ?? time, model: prettyModel(model), tokens: t)
    }
}

// MARK: - % limit

struct LimitWindow: Equatable {
    let label: String
    let percent: Double     // 0...100
    let resetsAt: Date?
}

/// API trả {"five_hour": {"utilization": 12.0, "resets_at": "..."}, "seven_day": {...}, ...}
func parseLimits(_ data: Data) -> [LimitWindow]? {
    guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
    let names = [("five_hour", "5 giờ"), ("seven_day", "Tuần"),
                 ("seven_day_opus", "Tuần · Opus"), ("seven_day_sonnet", "Tuần · Sonnet")]
    let out = names.compactMap { key, label -> LimitWindow? in
        guard let w = o[key] as? [String: Any],
              let p = (w["utilization"] as? NSNumber)?.doubleValue else { return nil }
        return LimitWindow(label: label, percent: p, resetsAt: (w["resets_at"] as? String).flatMap(parseISO))
    }
    return out.isEmpty ? nil : out
}

struct Credentials: Equatable {
    let token: String
    let expiresAt: Date?
    var isExpired: Bool { expiresAt.map { $0 <= Date() } ?? false }

    init?(json: Data) {
        guard let o = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let c = o["claudeAiOauth"] as? [String: Any],
              let t = c["accessToken"] as? String, !t.isEmpty else { return nil }
        token = t
        expiresAt = (c["expiresAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
    }
}

/// Lấy tên service từ output của `security dump-keychain`: `"svce"<blob>="tên"`
func keychainServices(in dump: Data, prefix: String) -> [String] {
    let marker = "\"svce\"<blob>=\""
    var names: [String] = []
    for line in String(decoding: dump, as: UTF8.self).split(separator: "\n") {
        guard let r = line.range(of: marker), line.hasSuffix("\"") else { continue }
        let name = String(line[r.upperBound...].dropLast())
        if name.hasPrefix(prefix), !names.contains(name) { names.append(name) }
    }
    return names
}
