import AppKit
import LLMMonitorCore
import Observation
import SwiftUI

@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let viewModel: MonitorViewModel
    private let onOpenSettings: () -> Void
    private let onPopOut: () -> Void
    private let onQuit: () -> Void

    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private var isStopped = false

    init(
        viewModel: MonitorViewModel,
        onOpenSettings: @escaping () -> Void,
        onPopOut: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.onOpenSettings = onOpenSettings
        self.onPopOut = onPopOut
        self.onQuit = onQuit
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()

        super.init()

        configureStatusItem()
        configurePopover()
        observeViewModel()
    }

    func stop() {
        isStopped = true
        popover.performClose(nil)
    }

    private func configureStatusItem() {
        statusItem.isVisible = true
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageLeading
        button.target = self
        button.action = #selector(handleStatusItemClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateButtonAppearance()
    }

    private func configurePopover() {
        popover.contentSize = NSSize(width: 540, height: 660)
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        let rootView = DashboardView(
            viewModel: viewModel,
            onOpenSettings: { [weak self] in
                self?.popover.performClose(nil)
                self?.onOpenSettings()
            },
            onQuit: { [weak self] in
                self?.popover.performClose(nil)
                self?.onQuit()
            },
            onPopOut: { [weak self] in
                self?.popover.performClose(nil)
                self?.onPopOut()
            },
            isPopOutWindow: false
        )
        popover.contentViewController = NSHostingController(rootView: rootView)
    }

    private func observeViewModel() {
        guard !isStopped else { return }
        withObservationTracking {
            _ = viewModel.snapshot
            _ = viewModel.isRefreshing
            _ = viewModel.isFloatingWidgetVisible
            updateButtonAppearance()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observeViewModel()
            }
        }
    }

    private func updateButtonAppearance() {
        guard let button = statusItem.button else { return }
        let snapshot = viewModel.snapshot

        let symbolName = "cpu.fill"
        if let baseImage = NSImage(systemSymbolName: symbolName, accessibilityDescription: "LLMMonitor") {
            let symbolConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            let configured = baseImage.withSymbolConfiguration(symbolConfig) ?? baseImage
            configured.isTemplate = true
            button.image = configured
        }

        let isCriticalThermal = snapshot.local.gpu.thermalState == .critical || snapshot.remote.maxTempC >= 88
        if snapshot.overallHealth == .offline || isCriticalThermal {
            button.contentTintColor = .systemRed
        } else {
            button.contentTintColor = nil
        }

        let fleetGPUs = snapshot.remote.totalGPUs
        let titleText: String
        if snapshot.local.gpu.available {
            let gpuPct = Int(snapshot.local.gpu.deviceUtilizationPct.rounded())
            if fleetGPUs > 0 {
                titleText = "\(gpuPct)%·\(fleetGPUs)G"
            } else {
                titleText = "\(gpuPct)%"
            }
        } else if fleetGPUs > 0 {
            titleText = "\(fleetGPUs)G"
        } else {
            titleText = "--%"
        }

        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        button.attributedTitle = NSAttributedString(
            string: " " + titleText,
            attributes: [.font: font]
        )
    }

    @objc
    private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || (event?.modifierFlags.contains(.control) == true)

        if isRightClick {
            showContextMenu(from: sender)
        } else {
            togglePopover(relativeTo: sender)
        }
    }

    private func togglePopover(relativeTo button: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func showContextMenu(from button: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
        }

        let menu = NSMenu()

        let refreshItem = NSMenuItem(title: "Refresh Now", action: #selector(menuRefreshNow), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let popOutItem = NSMenuItem(title: "Open Dashboard Window", action: #selector(menuOpenPopOut), keyEquivalent: "d")
        popOutItem.target = self
        menu.addItem(popOutItem)

        let widgetTitle = viewModel.isFloatingWidgetVisible ? "Hide Floating HUD" : "Show Floating HUD"
        let toggleWidgetItem = NSMenuItem(title: widgetTitle, action: #selector(menuToggleFloatingWidget), keyEquivalent: "w")
        toggleWidgetItem.target = self
        menu.addItem(toggleWidgetItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings...", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit LLMMonitor", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        button.performClick(nil)
        statusItem.menu = nil
    }

    @objc
    private func menuRefreshNow() {
        Task { [weak self] in
            await self?.viewModel.refreshNow()
        }
    }

    @objc
    private func menuOpenPopOut() {
        onPopOut()
    }

    @objc
    private func menuToggleFloatingWidget() {
        viewModel.toggleFloatingWidget()
    }

    @objc
    private func menuOpenSettings() {
        onOpenSettings()
    }

    @objc
    private func menuQuit() {
        onQuit()
    }
}
