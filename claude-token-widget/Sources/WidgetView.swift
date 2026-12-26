import SwiftUI

final class UsageModel: ObservableObject {
    @Published var summary: TokenSummary?
    @Published var limits: [LimitWindow] = []
    @Published var limitsError: String?

    private let queue = DispatchQueue(label: "claude-token-widget.scan", qos: .utility)
    private let scanner = LogScanner()
    private let client = LimitsClient()
    private var nextLimits = Date.distantPast
    private var fetching = false
    private var rateLimited = false

    /// Gọi từ main thread. Log quét mỗi lần gọi; % limit 5 phút một lần, hoặc ngay khi force
    /// (trừ lúc API đang giới hạn tần suất).
    func refresh(force: Bool = false) {
        queue.async {
            let s = self.scanner.scan()
            DispatchQueue.main.async { if self.summary != s { self.summary = s } }
        }
        guard !fetching, Date() >= nextLimits || (force && !rateLimited) else { return }
        fetching = true
        DispatchQueue.global(qos: .utility).async {
            self.client.fetch { result in
                DispatchQueue.main.async {
                    self.fetching = false
                    switch result {
                    case .ok(let w):
                        self.limits = w
                        self.limitsError = nil
                        self.rateLimited = false
                        self.nextLimits = Date().addingTimeInterval(300)
                    case .failed(let msg, let wait):
                        self.limitsError = msg
                        self.rateLimited = wait != nil
                        self.nextLimits = Date().addingTimeInterval(wait ?? 300)
                    }
                }
            }
        }
    }
}

struct WidgetView: View {
    static let width: CGFloat = 344
    static let maxModelRows = 5
    private static let accent = Color(red: 0.85, green: 0.47, blue: 0.34)

    @ObservedObject var model: UsageModel
    /// Báo chiều cao thật của nội dung để cửa sổ co giãn theo.
    var onHeight: (CGFloat) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            limitsSection
            Divider()
            if let s = model.summary {
                HStack(alignment: .top) {
                    figure("Hôm nay", s.today)
                    figure("7 ngày", s.week)
                }
                chart(s.days)
                modelTable(s.models)
            } else {
                Text("Đang đọc log…").foregroundColor(.secondary)
            }
        }
        .font(.system(size: 12))
        .padding(18)
        .frame(width: Self.width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .background(GeometryReader { g in
            Color.clear
                .onAppear { onHeight(g.size.height) }
                .onChange(of: g.size.height) { onHeight($0) }
        })
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: limit

    private var limitsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(model.limits.prefix(3), id: \.label) { limitRow($0) }
            if let e = model.limitsError {
                Text(model.limits.isEmpty ? "Limit: " + e : "Số cũ. " + e)
                    .font(.system(size: 11)).foregroundColor(.orange).lineLimit(1).minimumScaleFactor(0.8)
            } else if model.limits.isEmpty {
                Text("Đang lấy limit…").foregroundColor(.secondary)
            }
        }
    }

    private func limitRow(_ w: LimitWindow) -> some View {
        let color: Color = w.percent >= 90 ? .red : w.percent >= 75 ? .orange : Self.accent
        return VStack(spacing: 4) {
            HStack(spacing: 6) {
                Text(w.label).fontWeight(.semibold)
                Text(resetText(w.resetsAt)).font(.system(size: 11)).foregroundColor(.secondary)
                Spacer()
                Text("\(Int(w.percent.rounded()))%").fontWeight(.semibold).monospacedDigit()
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule().fill(color)
                        .frame(width: g.size.width * min(max(w.percent, 0), 100) / 100)
                }
            }
            .frame(height: 6)
        }
    }

    private func resetText(_ d: Date?) -> String {
        guard let d = d else { return "" }
        if d <= Date() { return "đã reset, chờ cập nhật" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "vi_VN")
        f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : "HH:mm EEE d/M"
        return "reset " + f.string(from: d)
    }

    // MARK: token

    private func figure(_ title: String, _ t: Tokens) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 11)).foregroundColor(.secondary)
            Text(shortNumber(t.total)).font(.system(size: 26, weight: .semibold)).monospacedDigit()
            Text("in \(shortNumber(t.input + t.cacheWrite)) · out \(shortNumber(t.output)) · cache \(shortNumber(t.cacheRead))")
                .font(.system(size: 10)).foregroundColor(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chart(_ days: [DayUsage]) -> some View {
        let peak = max(days.map { $0.tokens.total }.max() ?? 0, 1)
        return HStack(alignment: .bottom, spacing: 8) {
            ForEach(days, id: \.date) { d in
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(d.date == days.last?.date ? Self.accent : Self.accent.opacity(0.35))
                        .frame(height: max(2, 34 * CGFloat(d.tokens.total) / CGFloat(peak)))
                    Text(weekday(d.date)).font(.system(size: 10)).foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 50, alignment: .bottom)
    }

    private func weekday(_ d: Date) -> String {
        let n = Calendar.current.component(.weekday, from: d)
        return n == 1 ? "CN" : "T\(n)"
    }

    /// Model thừa gộp vào "Khác".
    private func modelTable(_ all: [ModelUsage]) -> some View {
        let limit = Self.maxModelRows
        var rows = all
        if all.count > limit {
            var other = ModelUsage(name: "Khác")
            for m in all[(limit - 1)...] {
                other.today += m.today
                other.week += m.week
            }
            rows = Array(all[..<(limit - 1)]) + [other]
        }
        return VStack(spacing: 4) {
            if !rows.isEmpty {
                HStack {
                    Text("Token theo model")
                    Spacer()
                    Text("Hôm nay").frame(width: 70, alignment: .trailing)
                    Text("7 ngày").frame(width: 70, alignment: .trailing)
                }
                .font(.system(size: 11)).foregroundColor(.secondary)
            }
            ForEach(rows, id: \.name) { m in
                HStack {
                    Text(m.name).lineLimit(1)
                    Spacer()
                    Text(shortNumber(m.today.total)).frame(width: 70, alignment: .trailing)
                    Text(shortNumber(m.week.total)).foregroundColor(.secondary).frame(width: 70, alignment: .trailing)
                }
                .monospacedDigit()
            }
        }
    }
}
