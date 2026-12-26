import Foundation

enum LimitsResult {
    case ok([LimitWindow])
    case failed(String, retryAfter: TimeInterval?)
}

/// Token đăng nhập chỉ nằm trong bộ nhớ, chỉ gửi tới api.anthropic.com.
/// Không tự refresh token: làm vậy sẽ xoay refresh token và đăng xuất Claude Code.
final class LimitsClient {
    private let session = URLSession(configuration: .ephemeral)

    /// Chặn (đọc Keychain), gọi từ background queue.
    func fetch(completion: @escaping (LimitsResult) -> Void) {
        guard let c = readCredentials() else {
            return completion(.failed("Không đọc được đăng nhập Claude Code", retryAfter: nil))
        }
        if let e = c.expiresAt, e <= Date() {
            return completion(.failed("Đăng nhập hết hạn, mở Claude Code để làm mới", retryAfter: nil))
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

    private func readCredentials() -> Credentials? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", "Claude Code-credentials", "-w"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        if (try? p.run()) != nil {
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            if p.terminationStatus == 0, let c = Credentials(json: data) { return c }
        }
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/.credentials.json")
        return (try? Data(contentsOf: file)).flatMap(Credentials.init(json:))
    }
}
