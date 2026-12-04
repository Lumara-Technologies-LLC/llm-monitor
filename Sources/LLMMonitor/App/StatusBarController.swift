import AppKit
import LLMMonitorCore
import Observation
import SwiftUI

@MainActor
private final class StatusPopoverPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class StatusBarController: NSObject {
    private static let popoverSize = NSSize(width: 540, height: 660)

    private let viewModel: MonitorViewModel
    private let onOpenSettings: () -> Void
    private let onPopOut: () -> Void
    private let onQuit: () -> Void

    private let statusItem: NSStatusItem
    private let cachedIcon: NSImage?
    private let statusFont: NSFont
    private var popoverPanel: StatusPopoverPanel?
    private var isStopped = false
    private var lastRenderedTitle: String?
    private var lastRenderedCritical: Bool?
    private var globalClickMonitor: Any?
    private var localEventMonitor: Any?
    private var activeSpaceObserver: NSObjectProtocol?
    private var screenParametersObserver: NSObjectProtocol?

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
        observeViewModel()
    }

    func stop() {
        isStopped = true
        closePopover()
    }

    private func configureStatusItem() {
        statusItem.isVisible = true
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageLeading
        button.image = cachedIcon
        button.target = self
        button.action = #selector(handleStatusItemClick(_:))
        button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        updateButtonAppearance()
    }

    private func makePopoverContentView() -> NSView {
        let rootView = DashboardView(
            viewModel: viewModel,
            onOpenSettings: { [weak self] in
                self?.closePopover()
                self?.onOpenSettings()
            },
            onQuit: { [weak self] in
                self?.closePopover()
                self?.onQuit()
            },
            onPopOut: { [weak self] in
                self?.closePopover()
                self?.onPopOut()
            },
            isPopOutWindow: false
        )

        let hostingView = FirstMouseHostingView(rootView: rootView)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor

        let containerRect = NSRect(origin: .zero, size: Self.popoverSize)
        if #available(macOS 26.0, *) {
            let glassView = NSGlassEffectView(frame: containerRect)
            glassView.style = .regular
            glassView.cornerRadius = 16
            glassView.contentView = hostingView
            return glassView
        } else {
            let effectView = NSVisualEffectView(frame: containerRect)
            effectView.material = .popover
            effectView.blendingMode = .behindWindow
            effectView.state = .active
            effectView.wantsLayer = true
            effectView.layer?.cornerRadius = 16
            effectView.layer?.masksToBounds = true

            hostingView.translatesAutoresizingMaskIntoConstraints = false
            effectView.addSubview(hostingView)
            NSLayoutConstraint.activate([
                hostingView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
                hostingView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
                hostingView.topAnchor.constraint(equalTo: effectView.topAnchor),
                hostingView.bottomAnchor.constraint(equalTo: effectView.bottomAnchor)
            ])
            return effectView
        }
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

    @objc
    private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseDown
            || event?.type == .rightMouseUp
            || (event?.modifierFlags.contains(.control) == true)

        if isRightClick {
            showContextMenu(from: sender)
        } else {
            togglePopover(relativeTo: sender)
        }
    }

    private func togglePopover(relativeTo button: NSStatusBarButton) {
        if popoverPanel != nil {
            closePopover()
        } else {
            openPopover(relativeTo: button)
        }
    }

    private func openPopover(relativeTo button: NSStatusBarButton) {
        let anchorRect = button.window.map {
            $0.convertToScreen(button.convert(button.bounds, to: nil))
        } ?? NSRect(x: 0, y: 0, width: 40, height: 24)

        let targetScreen = NSScreen.screens.first(where: { $0.frame.intersects(anchorRect) })
            ?? button.window?.screen
            ?? NSScreen.main
        let visibleFrame = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = Self.popoverFrame(for: anchorRect, panelSize: Self.popoverSize, visibleFrame: visibleFrame)

        let panel = StatusPopoverPanel(
            contentRect: frame,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.collectionBehavior = [.moveToActiveSpace, .transient, .ignoresCycle, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.contentView = makePopoverContentView()

        self.popoverPanel = panel
        viewModel.setPopoverVisible(true)
        panel.orderFrontRegardless()
        panel.makeKey()
        installPopoverDismissObservers()
    }

    private static func popoverFrame(
        for anchorRect: NSRect,
        panelSize: NSSize,
        visibleFrame: NSRect
    ) -> NSRect {
        let minX = visibleFrame.minX + 8
        let maxX = max(minX, visibleFrame.maxX - panelSize.width - 8)
        let x = min(max(anchorRect.midX - panelSize.width / 2, minX), maxX)

        let minY = visibleFrame.minY + 8
        let maxY = max(minY, visibleFrame.maxY - panelSize.height - 4)
        let y = min(max(anchorRect.minY - panelSize.height - 6, minY), maxY)

        return NSRect(origin: NSPoint(x: x, y: y), size: panelSize)
    }

    private func closePopover() {
        removePopoverDismissObservers()
        if let panel = popoverPanel {
            popoverPanel = nil
            panel.ignoresMouseEvents = true
            panel.orderOut(nil)
            panel.contentView = nil
            panel.close()
        }
        viewModel.setPopoverVisible(false)
    }

    private func installPopoverDismissObservers() {
        removePopoverDismissObservers()

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            guard let self else { return }
            if let btnWin = self.statusItem.button?.window, btnWin.frame.contains(NSEvent.mouseLocation) {
                return
            }
            Task { @MainActor [weak self] in
                self?.closePopover()
            }
        }

        localEventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .keyDown]
        ) { [weak self] event in
            guard let self, let panel = self.popoverPanel else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 {
                    self.closePopover()
                    return nil
                }
                return event
            }
            if let targetWindow = event.window,
               targetWindow !== panel,
               targetWindow !== self.statusItem.button?.window,
               targetWindow.level.rawValue <= NSWindow.Level.floating.rawValue {
                self.closePopover()
            }
            return event
        }

        activeSpaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.closePopover()
            }
        }

        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.closePopover()
            }
        }
    }

    private func removePopoverDismissObservers() {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let localEventMonitor {
            NSEvent.removeMonitor(localEventMonitor)
            self.localEventMonitor = nil
        }
        if let activeSpaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activeSpaceObserver)
            self.activeSpaceObserver = nil
        }
        if let screenParametersObserver {
            NotificationCenter.default.removeObserver(screenParametersObserver)
            self.screenParametersObserver = nil
        }
    }

    private func showContextMenu(from button: NSStatusBarButton) {
        closePopover()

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

        let clickThroughItem = NSMenuItem(
            title: "Click-Through Floating HUD",
            action: #selector(menuToggleHUDClickThrough),
            keyEquivalent: ""
        )
        clickThroughItem.target = self
        clickThroughItem.state = viewModel.config.floatingWidgetClickThrough ? .on : .off
        menu.addItem(clickThroughItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings...", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit LLMMonitor", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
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
    private func menuToggleHUDClickThrough() {
        viewModel.setFloatingWidgetClickThrough(!viewModel.config.floatingWidgetClickThrough)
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
