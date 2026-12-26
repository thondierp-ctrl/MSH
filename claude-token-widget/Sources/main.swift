import AppKit
import ServiceManagement
import SwiftUI

/// Nhận mọi chuột của widget: kéo để di chuyển, chuột phải để mở menu.
final class WidgetContainer: NSView {
    var makeMenu: (() -> NSMenu)?
    var userDragged = false

    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        userDragged = true
        window?.performDrag(with: event)
    }
    override func rightMouseDown(with event: NSEvent) {
        if let m = makeMenu?() { NSMenu.popUpContextMenu(m, with: event, for: self) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = UsageModel()
    private var panel: NSPanel!
    private let container = WidgetContainer(frame: NSRect(x: 0, y: 0, width: WidgetView.width, height: 344))
    private var timer: Timer?
    private let topLeftKey = "widgetTopLeft"

    func applicationDidFinishLaunching(_ note: Notification) {
        let rect = container.frame
        panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        // Ngay trên icon desktop, dưới mọi cửa sổ ứng dụng.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false

        container.makeMenu = { [weak self] in self?.menu() ?? NSMenu() }
        let view = WidgetView(model: model) { [weak self] h in
            // Đợi SwiftUI layout xong rồi mới đổi cỡ cửa sổ.
            DispatchQueue.main.async { self?.resize(height: h) }
        }
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        host.frame = rect
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        panel.contentView = container

        place()
        panel.delegate = self
        panel.orderFrontRegardless()

        model.refresh()
        let t = Timer(timeInterval: 60, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
        t.tolerance = 10
        RunLoop.main.add(t, forMode: .common)
        timer = t

        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(refresh), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    /// Vị trí đã lưu nếu còn nằm trên một màn hình, không thì góc trên bên phải.
    /// Lưu góc trên bên trái vì chiều cao thay đổi theo nội dung.
    private func place() {
        let size = panel.frame.size
        let saved = UserDefaults.standard
        if let old = saved.string(forKey: "widgetOrigin") {     // bản cũ: góc dưới, cao cố định 344
            let p = NSPointFromString(old)
            saved.set(NSStringFromPoint(NSPoint(x: p.x, y: p.y + 344)), forKey: topLeftKey)
            saved.removeObject(forKey: "widgetOrigin")
        }
        if let s = saved.string(forKey: topLeftKey) {
            let p = NSPointFromString(s)
            let r = NSRect(x: p.x, y: p.y - size.height, width: size.width, height: size.height)
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(r.insetBy(dx: 60, dy: 60)) }) {
                panel.setFrameTopLeftPoint(p)
                return
            }
        }
        guard let v = NSScreen.main?.visibleFrame else { return }
        panel.setFrameTopLeftPoint(NSPoint(x: v.maxX - size.width - 24, y: v.maxY - 24))
    }

    /// Giữ nguyên mép trên.
    private func resize(height: CGFloat) {
        let h = height.rounded(.up)
        var f = panel.frame
        guard h > 0, h != f.height else { return }
        f.origin.y = f.maxY - h
        f.size.height = h
        panel.setFrame(f, display: true)
    }

    func windowDidMove(_ note: Notification) {
        // Chỉ lưu khi người dùng kéo, không lưu khi macOS tự dời lúc đổi màn hình.
        if container.userDragged {
            let f = panel.frame
            UserDefaults.standard.set(NSStringFromPoint(NSPoint(x: f.minX, y: f.maxY)), forKey: topLeftKey)
        }
    }

    private func menu() -> NSMenu {
        let m = NSMenu()
        m.addItem(withTitle: "Làm mới", action: #selector(refreshNow), keyEquivalent: "").target = self
        let login = m.addItem(withTitle: "Mở khi đăng nhập", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        m.addItem(.separator())
        m.addItem(withTitle: "Thoát", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "").target = NSApp
        return m
    }

    @objc private func refresh() { model.refresh() }
    @objc private func refreshNow() { model.refresh(force: true) }
    @objc private func screensChanged() {
        container.userDragged = false
        place()
    }

    @objc private func toggleLogin() {
        let s = SMAppService.mainApp
        do {
            if s.status == .enabled { try s.unregister() } else { try s.register() }
        } catch {
            let a = NSAlert(error: error)
            NSApp.activate(ignoringOtherApps: true)
            a.runModal()
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
