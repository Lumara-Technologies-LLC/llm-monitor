import AppKit
import LLMMonitorCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var viewModel: MonitorViewModel?
    private var statusBarController: StatusBarController?
    private var floatingPanelController: FloatingPanelController?
    private var dashboardWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var wakeObserver: NSObjectProtocol?
    private var wakeRefreshTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let vm = MonitorViewModel()
        self.viewModel = vm

        self.statusBarController = StatusBarController(
            viewModel: vm,
            onOpenSettings: { [weak self] in
                self?.openSettings()
            },
            onPopOut: { [weak self] in
                self?.openPopOutDashboard()
            },
            onQuit: { [weak self] in
                self?.quit()
            }
        )

        self.floatingPanelController = FloatingPanelController(viewModel: vm)

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemWake()
            }
        }

        vm.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        wakeRefreshTask?.cancel()
        wakeRefreshTask = nil

        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }

        dashboardWindow?.close()
        settingsWindow?.close()
        statusBarController?.stop()
        floatingPanelController?.stop()
        viewModel?.stop()
    }

    func openPopOutDashboard() {
        guard let viewModel else { return }

        if let existing = dashboardWindow {
            NSApp.activate()
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let styleMask: NSWindow.StyleMask
        if #available(macOS 26.0, *) {
            styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        } else {
            styleMask = [.titled, .closable, .miniaturizable, .resizable]
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 720),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        window.title = "LLMMonitor"
        window.minSize = NSSize(width: 560, height: 640)
        window.isReleasedWhenClosed = false
        window.center()

        let rootView = DashboardView(
            viewModel: viewModel,
            onOpenSettings: { [weak self] in
                self?.openSettings()
            },
            onQuit: { [weak self] in
                self?.quit()
            },
            onPopOut: nil,
            isPopOutWindow: true
        )

        if #available(macOS 26.0, *) {
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.backgroundColor = .clear
            window.isOpaque = false
            window.isMovableByWindowBackground = true

            let hostingView = NSHostingView(rootView: rootView)
            hostingView.wantsLayer = true
            hostingView.layer?.backgroundColor = NSColor.clear.cgColor

            let glassView = NSGlassEffectView(frame: window.contentLayoutRect)
            glassView.style = .regular
            glassView.contentView = hostingView
            window.contentView = glassView
        } else {
            window.contentViewController = NSHostingController(rootView: rootView)
        }
        self.dashboardWindow = window

        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func openSettings() {
        guard let viewModel else { return }

        if let existing = settingsWindow {
            NSApp.activate()
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let styleMask: NSWindow.StyleMask
        if #available(macOS 26.0, *) {
            styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        } else {
            styleMask = [.titled, .closable, .miniaturizable, .resizable]
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 600),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        window.title = "LLMMonitor Settings"
        window.minSize = NSSize(width: 660, height: 520)
        window.isReleasedWhenClosed = false
        window.center()

        let rootView = SettingsView(viewModel: viewModel)
        if #available(macOS 26.0, *) {
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.backgroundColor = .clear
            window.isOpaque = false
            window.isMovableByWindowBackground = true

            let hostingView = NSHostingView(rootView: rootView)
            hostingView.wantsLayer = true
            hostingView.layer?.backgroundColor = NSColor.clear.cgColor

            let glassView = NSGlassEffectView(frame: window.contentLayoutRect)
            glassView.style = .regular
            glassView.contentView = hostingView
            window.contentView = glassView
        } else {
            window.contentViewController = NSHostingController(rootView: rootView)
        }
        self.settingsWindow = window

        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func quit() {
        NSApp.terminate(nil)
    }

    private func handleSystemWake() {
        wakeRefreshTask?.cancel()
        wakeRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await self?.viewModel?.refreshNow()
        }
    }
}
