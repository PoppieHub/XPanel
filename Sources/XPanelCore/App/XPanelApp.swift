import AppKit
import Darwin
import Foundation
import LocalAuthentication
import SwiftUI

/// Блокировка окна после сна или блокировки экрана Mac (при запуске не спрашивает: Mac уже разблокирован)
@MainActor
@Observable
final class AppLock {
    var locked = false
    @ObservationIgnored private var authenticating = false

    func lockIfEnabled(_ enabled: Bool) { if enabled { locked = true } }

    /// Если пароли ещё не открыты — один общий запрос Touch ID и для окна, и для паролей
    func unlock() {
        guard locked, !authenticating else { return }
        authenticating = true
        Task { @MainActor in
            defer { authenticating = false }
            if Secrets.needsUnlock {
                if await Secrets.unlock(reason: L("lock.reason.withPasswords")) { locked = false }
                return
            }
            let ctx = LAContext()
            ctx.localizedFallbackTitle = L("lock.enterPassword")
            if (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: L("lock.reason"))) == true { locked = false }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?
    var onScreenLock: (() -> Void)?
    var onActivityChange: ((Bool) -> Void)?
    var onWake: (() -> Void)?
    var onVisibilityChange: ((Bool) -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var sigSource: DispatchSourceSignal?
    private var menuObserver: NSObjectProtocol?
    private var focusMonitor: Any?

    /// «Вид» управляет тулбаром и боковой панелью, которых в приложении нет.
    /// Меню «Вид» узнаём по командам, а не по заголовку: заголовок AppKit переводит на язык системы, а не XPanel.
    /// Меню «Окно» пропускаем — без «Вида» AppKit переносит туда «Полноэкранный режим».
    private func removeViewMenu() {
        guard let main = NSApp.mainMenu else { return }
        let viewActions: Set<Selector> = [
            #selector(NSWindow.toggleFullScreen(_:)), #selector(NSSplitViewController.toggleSidebar(_:)),
            #selector(NSWindow.toggleToolbarShown(_:)), #selector(NSWindow.runToolbarCustomizationPalette(_:)),
        ]
        for item in main.items {
            guard let menu = item.submenu, menu !== NSApp.windowsMenu, menu !== NSApp.helpMenu, item !== main.items.first else { continue }
            let byActions = menu.items.contains { $0.action.map(viewActions.contains) ?? false }
            if byActions || [L("app.menu.view"), "View"].contains(menu.title) { main.removeItem(item) }
        }
    }

    /// SwiftUI пересобирает строку меню, поэтому «Вид» убираем при каждом её появлении.
    /// По SIGTERM (pkill, завершение системой) закрываем туннели, а не оставляем висящие ssh.
    func applicationDidFinishLaunching(_ notification: Notification) {
        let ws = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(observe(ws, n) { [weak self] in self?.onScreenLock?() })
        }
        observers.append(observe(ws, NSWorkspace.didWakeNotification) { [weak self] in self?.onWake?() })
        let nc = NotificationCenter.default
        observers.append(
            observe(nc, NSApplication.didChangeOcclusionStateNotification) { [weak self] in
                self?.onVisibilityChange?(NSApp.occlusionState.contains(.visible))
            })
        observers.append(observe(nc, NSApplication.didBecomeActiveNotification) { [weak self] in self?.onActivityChange?(true) })
        observers.append(observe(nc, NSApplication.didResignActiveNotification) { [weak self] in self?.onActivityChange?(false) })
        DispatchQueue.main.async { self.removeViewMenu() }
        menuObserver = nc.addObserver(forName: NSMenu.didAddItemNotification, object: nil, queue: .main) { [weak self] n in
            let menu = (n.object as? NSMenu).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let menu, menu == NSApp.mainMenu.map(ObjectIdentifier.init) else { return }
                DispatchQueue.main.async { self?.removeViewMenu() }
            }
        }
        signal(SIGTERM, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        src.setEventHandler { [weak self] in
            self?.onTerminate?()
            exit(0)
        }
        src.resume()
        sigSource = src
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        ScannerNotifications.install()
        focusMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated { Self.resignFocusOutsideText(event) }
            return event
        }
    }
    /// Щелчок мимо поля ввода снимает с него фокус: в SwiftUI на macOS он иначе остаётся в поле (курсор мигает, Esc и стрелки уходят туда)
    private static func resignFocusOutsideText(_ event: NSEvent) {
        guard let w = event.window, w.firstResponder is NSTextView, let content = w.contentView else { return }
        var v = content.hitTest(content.convert(event.locationInWindow, from: nil))
        while let view = v {
            if view is NSTextField || view is NSTextView { return }
            v = view.superview
        }
        w.makeFirstResponder(nil)
    }

    /// Наблюдатели с очередью .main вызываются на главном потоке, но тип замыкания этого не выражает
    private func observe(
        _ center: NotificationCenter, _ name: Notification.Name, _ body: @escaping @MainActor () -> Void
    ) -> NSObjectProtocol {
        center.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { body() } }
    }

    func applicationWillTerminate(_ notification: Notification) { onTerminate?() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

public enum XPanelEntry {
    /// Демо не трогает настоящие данные, пароли и Touch ID. Восстановление окон AppKit выключено: после обновления
    /// оно не находит окно SwiftUI, и XPanel запускался без окна (размер и положение окна запоминаются отдельно).
    @MainActor
    public static func run() {
        Askpass.runIfNeeded()
        if CommandLine.arguments.dropFirst().first == "--mcp" {
            MCPBridge.run(path: ControlSocket.defaultPath)
            return
        }
        if ProcessInfo.processInfo.environment["XPANEL_DEMO"] != nil {
            AppPaths.support = FileManager.default.temporaryDirectory.appendingPathComponent("xpanel-demo-\(UUID().uuidString)")
            Secrets.memoryOnly = true
            TariffStore.suiteName = "xpanel.demo.\(UUID().uuidString)"
        }
        UserDefaults.standard.register(defaults: ["ApplePersistenceIgnoreState": true])
        if ProcessInfo.processInfo.environment["XPANEL_DEMO"] == nil { TunnelRegistry.cleanupStaleSync() }
        XPanelApp.main()
    }
}

struct XPanelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var store = DemoServers.enabled ? ServerStore.preview(DemoServers.list()) : ServerStore()
    @State private var tunnels = TunnelManager()
    @State private var theme = ThemeStore()
    @State private var lock = AppLock()
    @State private var updates = AppUpdates()
    @State private var ui = UIState()

    var body: some Scene {
        WindowGroup("XPanel") {
            mainWindow
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unifiedCompact(showsTitle: false))
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("app.menu.settings") { ui.route = .appSettings }
                    .keyboardShortcut(",")
                Button("app.menu.lock") { lock.locked = true }
                    .keyboardShortcut("l", modifiers: [.command, .control])
                    .disabled(!theme.requireUnlock)
            }
            CommandGroup(replacing: .newItem) {
                Button("app.menu.newServer") { ui.route = .newServer }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .appInfo) {
                Button("app.about") { ui.route = .about }
                Button("updates.check") { updates.check() }.disabled(!updates.configured)
            }
            ServerCommands(ui: ui, store: store, tunnels: tunnels)
            CommandGroup(replacing: .help) {}
            CommandGroup(replacing: .toolbar) {}
            CommandGroup(replacing: .sidebar) {}
        }
    }

    private var mainWindow: some View {
        ZStack {
            RootView(updates: updates)
                .blur(radius: lock.locked ? 24 : 0)
                .allowsHitTesting(!lock.locked)
            if lock.locked { LockView(lock: lock) }
            ControlSwitch()
        }
        .overlay { ConfirmOverlay() }
        .buttonStyle(.ds(.secondary))
        .toggleStyle(.ds)
        .environment(store)
        .environment(tunnels)
        .environment(theme)
        .environment(ui)
        .tint(theme.current.accent)
        .frame(minWidth: 760, minHeight: 540)
        .onAppear {
            theme.apply()
            updates.start()
            let s = store
            ScannerMonitor.servers = { s.servers }
            let t = tunnels
            appDelegate.onTerminate = {
                MainActor.assumeIsolated {
                    ControlHost.shared.stop()
                    t.stopAll()
                }
            }
            let l = lock
            appDelegate.onScreenLock = { MainActor.assumeIsolated { l.lockIfEnabled(theme.requireUnlock) } }
            appDelegate.onWake = { MainActor.assumeIsolated { t.systemDidWake() } }
            appDelegate.onVisibilityChange = { visible in MainActor.assumeIsolated { t.windowVisibilityChanged(visible) } }
            appDelegate.onActivityChange = { active in
                MainActor.assumeIsolated {
                    if active, l.locked { l.unlock() }
                }
            }
        }
        .onChange(of: theme.requireUnlock) { if !theme.requireUnlock { lock.locked = false } }
    }
}

struct LockView: View {
    @Environment(ThemeStore.self) var theme
    let lock: AppLock
    var body: some View {
        ZStack {
            theme.current.canvas.opacity(0.85).ignoresSafeArea()
            StateScreen(title: L("lock.title")) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84)
            } actions: {
                Button("lock.unlock") { lock.unlock() }
                    .buttonStyle(.ds(.primary, .large))
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}
