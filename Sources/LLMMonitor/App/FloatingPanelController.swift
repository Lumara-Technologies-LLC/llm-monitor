import AppKit
import LLMMonitorCore
import Observation
import QuartzCore
import SwiftUI

@MainActor
final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
final class FloatingPanelController: NSObject, NSWindowDelegate {
    private static let frameDefaultsKey = "LLMMonitor.FloatingPanelFrame"
    private static let compactSize = NSSize(width: 316, height: 126)
    private static let expandedSize = NSSize(width: 390, height: 356)

    private let viewModel: MonitorViewModel
    private var panel: FloatingPanel?
    private var lastCompactMode: Bool
    private var isStopped = false
    private var isUpdatingFrame = false
    private var isOptionUnlockActive = false
    private var isDraggingHUD = false
    private var persistFrameWorkItem: DispatchWorkItem?
    private var optionFlagsGlobalMonitor: Any?
    private var optionFlagsLocalMonitor: Any?
    private var screenParametersObserver: NSObjectProtocol?

    init(viewModel: MonitorViewModel) {
        self.viewModel = viewModel
        self.lastCompactMode = viewModel.config.floatingWidgetCompact
        super.init()
        syncState()
        observeViewModel()
    }

    func stop() {
        isStopped = true
        persistFrameWorkItem?.cancel()
        persistFrameWorkItem = nil
        destroyPanel()
    }

    private func ensurePanel() -> FloatingPanel {
        if let panel {
            return panel
        }

        let targetSize = viewModel.config.floatingWidgetCompact
            ? Self.compactSize
            : Self.expandedSize
        let initialFrame = Self.initialPanelFrame(targetSize: targetSize)

        let created = FloatingPanel(
            contentRect: initialFrame,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        created.level = .floating
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // Keep background window dragging off so AppKit never hijacks clicks on HUD buttons.
        // Dragging is handled explicitly by HUDDragArea in the HUD header bar.
        created.isMovableByWindowBackground = false
        created.isReleasedWhenClosed = false
        created.backgroundColor = .clear
        created.isOpaque = false
        created.hasShadow = true
        created.hidesOnDeactivate = false
        created.delegate = self

        self.panel = created
        attachContentViewIfNeeded(to: created)
        installScreenObserverIfNeeded()
        return created
    }

    private func destroyPanel() {
        updateOptionMonitors(enabled: false)
        removeScreenObserver()
        isOptionUnlockActive = false
        isDraggingHUD = false

        guard let panel else { return }
        self.panel = nil
        panel.ignoresMouseEvents = true
        panel.orderOut(nil)
        panel.contentView = nil
        panel.delegate = nil
        panel.close()
    }

    private func attachContentViewIfNeeded(to panel: FloatingPanel) {
        guard !(panel.contentView is FloatingHUDContainerView) else { return }
        let frameSize = panel.frame.size
        let rootView = FloatingWidgetView(
            viewModel: viewModel,
            onDragStateChanged: { [weak self] dragging in
                self?.setDraggingHUD(dragging)
            },
            onDragEnded: { [weak self] frame in
                self?.persistFrameWorkItem?.cancel()
                self?.persistFrameWorkItem = nil
                self?.persistFrame(frame)
            }
        )
        let hostingView = FirstMouseHostingView(rootView: rootView)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor

        // Avoid continuous behind-window NSGlassEffectView / NSVisualEffectView refraction
        // on an always-on-top floating panel, which forces WindowServer to recomposite every
        // frame of underlying apps. Use a crisp low-cost translucent container instead.
        let container = FloatingHUDContainerView(frame: NSRect(origin: .zero, size: frameSize))
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(hostingView)

        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: container.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        panel.contentView = container
    }

    private func observeViewModel() {
        guard !isStopped else { return }
        withObservationTracking {
            _ = viewModel.isFloatingWidgetVisible
            _ = viewModel.config.floatingWidgetCompact
            _ = viewModel.config.floatingWidgetClickThrough
            syncState()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observeViewModel()
            }
        }
    }

    private func syncState() {
        let compact = viewModel.config.floatingWidgetCompact
        guard viewModel.isFloatingWidgetVisible else {
            lastCompactMode = compact
            destroyPanel()
            return
        }

        let panel = ensurePanel()
        attachContentViewIfNeeded(to: panel)

        if compact != lastCompactMode {
            lastCompactMode = compact
            resizeForMode(compact: compact)
        }

        updateOptionMonitors(enabled: viewModel.config.floatingWidgetClickThrough)
        applyClickThroughState()

        let screens = NSScreen.screens
        let adjusted = Self.ensureOnScreen(
            panel.frame,
            screenFrames: screens.map(\.frame),
            visibleFrames: screens.map(\.visibleFrame)
        )
        if adjusted != panel.frame {
            isUpdatingFrame = true
            panel.setFrame(adjusted, display: true)
            isUpdatingFrame = false
        }
        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    private func setDraggingHUD(_ dragging: Bool) {
        guard isDraggingHUD != dragging else { return }
        isDraggingHUD = dragging
        applyClickThroughState()
    }

    private func applyClickThroughState() {
        guard let panel else { return }
        let effectiveClickThrough = viewModel.config.floatingWidgetClickThrough
            && !isOptionUnlockActive
            && !isDraggingHUD
        if panel.ignoresMouseEvents != effectiveClickThrough {
            panel.ignoresMouseEvents = effectiveClickThrough
        }
        let targetAlpha: CGFloat = effectiveClickThrough ? 0.88 : 1.0
        if abs(panel.alphaValue - targetAlpha) > 0.01 {
            panel.alphaValue = targetAlpha
        }
    }

    private func updateOptionMonitors(enabled: Bool) {
        if !enabled {
            if let optionFlagsGlobalMonitor {
                NSEvent.removeMonitor(optionFlagsGlobalMonitor)
                self.optionFlagsGlobalMonitor = nil
            }
            if let optionFlagsLocalMonitor {
                NSEvent.removeMonitor(optionFlagsLocalMonitor)
                self.optionFlagsLocalMonitor = nil
            }
            isOptionUnlockActive = false
            return
        }

        if optionFlagsGlobalMonitor == nil {
            isOptionUnlockActive = NSEvent.modifierFlags.contains(.option)
            optionFlagsGlobalMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: .flagsChanged
            ) { [weak self] event in
                let hasOption = event.modifierFlags.contains(.option)
                Task { @MainActor [weak self] in
                    guard let self, self.isOptionUnlockActive != hasOption else { return }
                    self.isOptionUnlockActive = hasOption
                    self.applyClickThroughState()
                }
            }
        }

        if optionFlagsLocalMonitor == nil {
            optionFlagsLocalMonitor = NSEvent.addLocalMonitorForEvents(
                matching: .flagsChanged
            ) { [weak self] event in
                let hasOption = event.modifierFlags.contains(.option)
                Task { @MainActor [weak self] in
                    guard let self, self.isOptionUnlockActive != hasOption else { return }
                    self.isOptionUnlockActive = hasOption
                    self.applyClickThroughState()
                }
                return event
            }
        }
    }

    private func installScreenObserverIfNeeded() {
        guard screenParametersObserver == nil else { return }
        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let panel = self.panel else { return }
                let screens = NSScreen.screens
                let adjusted = Self.ensureOnScreen(
                    panel.frame,
                    screenFrames: screens.map(\.frame),
                    visibleFrames: screens.map(\.visibleFrame)
                )
                if adjusted != panel.frame {
                    self.isUpdatingFrame = true
                    panel.setFrame(adjusted, display: true)
                    self.isUpdatingFrame = false
                }
            }
        }
    }

    private func removeScreenObserver() {
        if let screenParametersObserver {
            NotificationCenter.default.removeObserver(screenParametersObserver)
            self.screenParametersObserver = nil
        }
    }

    private func resizeForMode(compact: Bool) {
        guard let panel else { return }
        let targetSize = compact ? Self.compactSize : Self.expandedSize
        let current = panel.frame
        let candidate = NSRect(
            x: current.maxX - targetSize.width,
            y: current.maxY - targetSize.height,
            width: targetSize.width,
            height: targetSize.height
        )
        let screens = NSScreen.screens
        let targetFrame = Self.ensureOnScreen(
            candidate,
            screenFrames: screens.map(\.frame),
            visibleFrames: screens.map(\.visibleFrame)
        )
        isUpdatingFrame = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(targetFrame, display: true)
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, let panel = self.panel else { return }
                self.isUpdatingFrame = false
                panel.invalidateShadow()
                self.persistFrame(targetFrame)
            }
        }
    }

    func windowDidMove(_ notification: Notification) {
        guard !isUpdatingFrame, let panel else { return }
        schedulePersistFrame(panel.frame)
    }

    func windowDidResize(_ notification: Notification) {
        guard !isUpdatingFrame, let panel else { return }
        schedulePersistFrame(panel.frame)
    }

    private func schedulePersistFrame(_ frame: NSRect) {
        persistFrameWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.persistFrame(frame)
        }
        persistFrameWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    private func persistFrame(_ frame: NSRect) {
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: Self.frameDefaultsKey)
    }

    private static func initialPanelFrame(targetSize: NSSize) -> NSRect {
        let screens = NSScreen.screens
        let screenFrames = screens.map(\.frame)
        let visibleFrames = screens.map(\.visibleFrame)
        if let saved = UserDefaults.standard.string(forKey: frameDefaultsKey) {
            let parsed = NSRectFromString(saved)
            if parsed.width >= 180, parsed.height >= 80 {
                let sized = NSRect(
                    x: parsed.maxX - targetSize.width,
                    y: parsed.maxY - targetSize.height,
                    width: targetSize.width,
                    height: targetSize.height
                )
                return ensureOnScreen(sized, screenFrames: screenFrames, visibleFrames: visibleFrames)
            }
        }

        return defaultTopRightFrame(size: targetSize, visibleFrames: visibleFrames)
    }

    private static func ensureOnScreen(
        _ rect: NSRect,
        screenFrames: [NSRect],
        visibleFrames: [NSRect]
    ) -> NSRect {
        guard !screenFrames.isEmpty else { return rect }
        let isReachable = screenFrames.contains { screen in
            let overlap = screen.intersection(rect)
            return !overlap.isNull && overlap.width >= 80 && overlap.height >= 40
        }
        if isReachable {
            return rect
        }
        return clampFrame(rect, visibleFrames: visibleFrames)
    }

    private static func defaultTopRightFrame(size: NSSize, visibleFrames: [NSRect]) -> NSRect {
        let screenFrame = NSScreen.main?.visibleFrame
            ?? visibleFrames.first
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let margin: CGFloat = 16
        return NSRect(
            x: screenFrame.maxX - size.width - margin,
            y: screenFrame.maxY - size.height - margin,
            width: size.width,
            height: size.height
        )
    }

    private static func clampFrame(_ rect: NSRect, visibleFrames: [NSRect]) -> NSRect {
        guard !visibleFrames.isEmpty else {
            return rect
        }

        let bestScreen = visibleFrames.max { lhs, rhs in
            let leftArea = lhs.intersection(rect).area
            let rightArea = rhs.intersection(rect).area
            return leftArea < rightArea
        }

        let targetScreen: NSRect
        if let bestScreen, bestScreen.intersection(rect).area > 0 {
            targetScreen = bestScreen
        } else {
            return defaultTopRightFrame(size: rect.size, visibleFrames: visibleFrames)
        }

        let width = min(rect.width, targetScreen.width)
        let height = min(rect.height, targetScreen.height)
        let minX = targetScreen.minX
        let maxX = max(minX, targetScreen.maxX - width)
        let minY = targetScreen.minY
        let maxY = max(minY, targetScreen.maxY - height)

        let clampedX = min(max(rect.origin.x, minX), maxX)
        let clampedY = min(max(rect.origin.y, minY), maxY)

        return NSRect(x: clampedX, y: clampedY, width: width, height: height)
    }
}

private final class FloatingHUDContainerView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.masksToBounds = true
        layer?.borderWidth = 0.75
        applyAppearanceColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearanceColors()
    }

    private func applyAppearanceColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.92).cgColor
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
        }
    }
}

private extension NSRect {
    var area: CGFloat {
        guard !isNull, !isEmpty else { return 0 }
        return width * height
    }
}
