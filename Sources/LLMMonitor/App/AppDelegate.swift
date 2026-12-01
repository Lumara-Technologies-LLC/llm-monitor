import AppKit
import LLMMonitorCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var viewModel: MonitorViewModel?
    private var statusBarController: StatusBarController?
    private var floatingPanelController: FloatingPanelController?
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

        statusBarController?.stop()
        floatingPanelController?.stop()
        viewModel?.stop()
    }

    func openSettings() {
        guard let viewModel else { return }

        if let existing = settingsWindow {
            NSApp.activate()
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 620),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "LLMMonitor Settings"
        window.isReleasedWhenClosed = false
        window.center()
        window.contentViewController = NSHostingController(rootView: SettingsView(viewModel: viewModel))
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
