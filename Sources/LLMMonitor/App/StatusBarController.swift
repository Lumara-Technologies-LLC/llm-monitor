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
    private let cachedIcon: NSImage?
    private let statusFont: NSFont
    private var isStopped = false
    private var lastRenderedTitle: String?
    private var lastRenderedCritical: Bool?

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
        self.statusFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)

        if let baseImage = NSImage(systemSymbolName: "cpu.fill", accessibilityDescription: "LLMMonitor") {
            let symbolConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            let configured = baseImage.withSymbolConfiguration(symbolConfig) ?? baseImage
            configured.isTemplate = true
            self.cachedIcon = configured
        } else {
            self.cachedIcon = nil
        }

        super.init()

        configureStatusItem()
        configurePopover()
        observeViewModel()
    }

    func stop() {
        isStopped = true
        popover.performClose(nil)
        popover.contentViewController = nil
        viewModel.setPopoverVisible(false)
    }

    private func configureStatusItem() {
        statusItem.isVisible = true
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageLeading
        button.image = cachedIcon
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
    }

    private func makePopoverContentViewController() -> NSViewController {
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
        return NSHostingController(rootView: rootView)
    }

    private func observeViewModel() {
        guard !isStopped else { return }
        withObservationTracking {
            _ = viewModel.snapshot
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

        let isCriticalThermal = snapshot.local.gpu.thermalState == .critical || snapshot.remote.maxTempC >= 88
        let isCritical = snapshot.overallHealth == .offline || isCriticalThermal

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

        if lastRenderedCritical != isCritical {
            lastRenderedCritical = isCritical
            button.contentTintColor = isCritical ? .systemRed : nil
        }

        if lastRenderedTitle != titleText {
            lastRenderedTitle = titleText
            button.attributedTitle = NSAttributedString(
                string: " " + titleText,
                attributes: [.font: statusFont]
            )
        }
    }

    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
        viewModel.setPopoverVisible(false)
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
            if popover.contentViewController == nil {
                popover.contentViewController = makePopoverContentViewController()
            }
            viewModel.setPopoverVisible(true)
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
