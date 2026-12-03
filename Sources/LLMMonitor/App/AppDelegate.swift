import AppKit
import LLMMonitorCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var viewModel: MonitorViewModel?
    private let alertNotifier = AlertNotifier()
    private var statusBarController: StatusBarController?
    private var floatingPanelController: FloatingPanelController?
    private var dashboardWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var powerStateObserver: NSObjectProtocol?
    private var wakeRefreshTask: Task<Void, Never>?
    private var isScreenAsleep = false
    private var isSystemAsleep = false
    private var isScreenLocked = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let vm = MonitorViewModel()
        self.viewModel = vm
        vm.onAlerts = { [weak self] alerts in
            self?.alertNotifier.deliver(alerts)
        }
        if vm.config.enableQuotaAlerts || vm.config.enableThermalAlerts {
            alertNotifier.requestAuthorizationIfNeeded()
        }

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

        let workspaceNC = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            workspaceNC.addObserver(
                forName: NSWorkspace.willSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isSystemAsleep = true
                    self?.syncSystemPauseState()
                }
            }
        )
        workspaceObservers.append(
            workspaceNC.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isSystemAsleep = false
                    self?.isScreenAsleep = false
                    self?.syncSystemPauseState()
                    self?.handleSystemWake()
                }
            }
        )
        workspaceObservers.append(
            workspaceNC.addObserver(
                forName: NSWorkspace.screensDidSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isScreenAsleep = true
                    self?.syncSystemPauseState()
                }
            }
        )
        workspaceObservers.append(
            workspaceNC.addObserver(
                forName: NSWorkspace.screensDidWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isScreenAsleep = false
                    self?.syncSystemPauseState()
                }
            }
        )

        let distributedNC = DistributedNotificationCenter.default()
        distributedObservers.append(
            distributedNC.addObserver(
                forName: Notification.Name("com.apple.screenIsLocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isScreenLocked = true
                    self?.syncSystemPauseState()
                }
            }
        )
        distributedObservers.append(
            distributedNC.addObserver(
                forName: Notification.Name("com.apple.screenIsUnlocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isScreenLocked = false
                    self?.syncSystemPauseState()
                }
            }
        )

        vm.setLowPowerMode(ProcessInfo.processInfo.isLowPowerModeEnabled)
        powerStateObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.viewModel?.setLowPowerMode(ProcessInfo.processInfo.isLowPowerModeEnabled)
            }
        }

        vm.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        wakeRefreshTask?.cancel()
        wakeRefreshTask = nil

        if let powerStateObserver {
            NotificationCenter.default.removeObserver(powerStateObserver)
            self.powerStateObserver = nil
        }

        let workspaceNC = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            workspaceNC.removeObserver(observer)
        }
        workspaceObservers.removeAll()

        let distributedNC = DistributedNotificationCenter.default()
        for observer in distributedObservers {
            distributedNC.removeObserver(observer)
        }
        distributedObservers.removeAll()

        dashboardWindow?.close()
        dashboardWindow = nil
        settingsWindow?.close()
        settingsWindow = nil
        statusBarController?.stop()
        floatingPanelController?.stop()
        viewModel?.stop()
    }

    func windowWillClose(_ notification: Notification) {
        guard let closedWindow = notification.object as? NSWindow else { return }
        if closedWindow === dashboardWindow {
            dashboardWindow = nil
            viewModel?.setDashboardWindowVisible(false)
            closedWindow.contentView = nil
            closedWindow.delegate = nil
        } else if closedWindow === settingsWindow {
            settingsWindow = nil
            closedWindow.contentView = nil
            closedWindow.delegate = nil
        }
    }

    func windowDidMiniaturize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === dashboardWindow else { return }
        viewModel?.setDashboardWindowVisible(false)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === dashboardWindow else { return }
        viewModel?.setDashboardWindowVisible(true)
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === dashboardWindow else { return }
        let visible = !window.isMiniaturized && window.occlusionState.contains(.visible)
        viewModel?.setDashboardWindowVisible(visible)
    }

    func openPopOutDashboard() {
        guard let viewModel else { return }

        if let existing = dashboardWindow {
            NSApp.activate()
            existing.makeKeyAndOrderFront(nil)
            viewModel.setDashboardWindowVisible(true)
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
        window.delegate = self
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
            window.isMovableByWindowBackground = false

            let hostingView = FirstMouseHostingView(rootView: rootView)
            hostingView.wantsLayer = true
            hostingView.layer?.backgroundColor = NSColor.clear.cgColor

            let glassView = NSGlassEffectView(frame: window.contentLayoutRect)
            glassView.style = .regular
            glassView.contentView = hostingView
            window.contentView = glassView
        } else {
            window.contentView = FirstMouseHostingView(rootView: rootView)
        }
        self.dashboardWindow = window
        viewModel.setDashboardWindowVisible(true)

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
        window.delegate = self
        window.center()

        let rootView = SettingsView(viewModel: viewModel)
        if #available(macOS 26.0, *) {
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.backgroundColor = .clear
            window.isOpaque = false
            window.isMovableByWindowBackground = false

            let hostingView = FirstMouseHostingView(rootView: rootView)
            hostingView.wantsLayer = true
            hostingView.layer?.backgroundColor = NSColor.clear.cgColor

            let glassView = NSGlassEffectView(frame: window.contentLayoutRect)
            glassView.style = .regular
            glassView.contentView = hostingView
            window.contentView = glassView
        } else {
            window.contentView = FirstMouseHostingView(rootView: rootView)
        }
        self.settingsWindow = window

        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func quit() {
        NSApp.terminate(nil)
    }

    private func syncSystemPauseState() {
        let shouldPause = isScreenAsleep || isSystemAsleep || isScreenLocked
        viewModel?.setSystemPaused(shouldPause)
    }

    private func handleSystemWake() {
        wakeRefreshTask?.cancel()
        wakeRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            guard let self, !self.isScreenLocked, !self.isScreenAsleep, !self.isSystemAsleep else { return }
            await self.viewModel?.refreshNow()
        }
    }
}
