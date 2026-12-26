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
    private let container = WidgetContainer(frame: NSRect(origin: .zero, size: WidgetView.size))
    private var timer: Timer?
    private let originKey = "widgetOrigin"

    func applicationDidFinishLaunching(_ note: Notification) {
        let rect = NSRect(origin: .zero, size: WidgetView.size)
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
        let host = NSHostingView(rootView: WidgetView(model: model))
        host.frame = rect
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
    private func place() {
        if let s = UserDefaults.standard.string(forKey: originKey) {
            let r = NSRect(origin: NSPointFromString(s), size: WidgetView.size)
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(r.insetBy(dx: 60, dy: 60)) }) {
                panel.setFrameOrigin(r.origin)
                return
            }
        }
        guard let v = NSScreen.main?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: v.maxX - WidgetView.size.width - 24,
                                     y: v.maxY - WidgetView.size.height - 24))
    }

    func windowDidMove(_ note: Notification) {
        // Chỉ lưu khi người dùng kéo, không lưu khi macOS tự dời lúc đổi màn hình.
        if container.userDragged {
            UserDefaults.standard.set(NSStringFromPoint(panel.frame.origin), forKey: originKey)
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
