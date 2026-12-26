import Foundation

enum LimitsResult {
    case ok([LimitWindow])
    case failed(String, retryAfter: TimeInterval?)
}

/// Token đăng nhập chỉ nằm trong bộ nhớ, chỉ gửi tới api.anthropic.com.
/// Không tự refresh token: làm vậy sẽ xoay refresh token và đăng xuất Claude Code.
/// Khi hết hạn thì gọi chính Claude Code CLI để nó tự làm mới.
final class LimitsClient {
    private let session = URLSession(configuration: .ephemeral)
    private var nextRenewal = Date.distantPast

    /// Chặn (đọc Keychain), gọi từ background queue.
    func fetch(completion: @escaping (LimitsResult) -> Void) {
        var c: Credentials
        switch readCredentials() {
        case .found(let v): c = v
        case .missing(let why): return completion(.failed(why, retryAfter: nil))
        }
        if c.isExpired, Date() >= nextRenewal {
            nextRenewal = Date().addingTimeInterval(900)
            renewLogin()
            if case .found(let v) = readCredentials() { c = v }
        }
        if c.isExpired {
            return completion(.failed("Đăng nhập hết hạn, chạy claude trong Terminal", retryAfter: nil))
        }
        var r = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!, timeoutInterval: 20)
        r.setValue("Bearer " + c.token, forHTTPHeaderField: "Authorization")
        r.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        session.dataTask(with: r) { data, response, _ in
            guard let http = response as? HTTPURLResponse else {
                return completion(.failed("Không kết nối được", retryAfter: nil))
            }
            switch http.statusCode {
            case 200:
                if let w = data.flatMap(parseLimits) { completion(.ok(w)) }
                else { completion(.failed("API đổi định dạng", retryAfter: nil)) }
            case 401, 403:
                completion(.failed("Đăng nhập bị từ chối (\(http.statusCode)), mở lại Claude Code", retryAfter: nil))
            case 429:
                let s = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 0
                completion(.failed("API giới hạn tần suất, sẽ thử lại", retryAfter: max(s, 900)))
            default:
                completion(.failed("API lỗi \(http.statusCode)", retryAfter: nil))
            }
        }.resume()
    }

    /// "/usage" là lệnh cục bộ: không gọi model, không tốn token. Qua zsh -lic để có PATH của người dùng.
    private func renewLogin() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lic", "exec claude -p /usage --safe-mode --no-session-persistence"]
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        guard (try? p.run()) != nil else { return }
        if done.wait(timeout: .now() + 60) == .timedOut { p.terminate() }
    }

    private enum Login {
        case found(Credentials)
        case missing(String)
    }

    /// Tên mục Keychain có thể kèm hậu tố (khi đặt CLAUDE_CONFIG_DIR): thử tên chuẩn trước, rồi các tên còn lại.
    private func readCredentials() -> Login {
        let standard = "Claude Code-credentials"
        // dump-keychain không có -d: chỉ liệt kê thuộc tính, không đọc mật khẩu.
        let listed = keychainServices(in: security(["dump-keychain"]).output, prefix: standard)
        var found: [Credentials] = []
        var problem: String?
        for name in [standard] + listed.filter({ $0 != standard }) {
            let r = security(["find-generic-password", "-s", name, "-w"])
            if let c = Credentials(json: r.output) { found.append(c) }
            else if r.status == 0 { problem = "Mục Keychain không có đăng nhập claude.ai" }
            else if r.status != 44 { problem = "Keychain từ chối (mã \(r.status))" }   // 44: không có mục
        }
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/.credentials.json")
        if let c = (try? Data(contentsOf: file)).flatMap(Credentials.init(json:)) { found.append(c) }

        let newest = found.max { ($0.expiresAt ?? .distantPast) < ($1.expiresAt ?? .distantPast) }
        if let c = newest { return .found(c) }
        return .missing(problem ?? "chưa đăng nhập Claude Code CLI")
    }

    private func security(_ arguments: [String]) -> (status: Int32, output: Data) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = arguments
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return (-1, Data()) }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, data)
    }
}
