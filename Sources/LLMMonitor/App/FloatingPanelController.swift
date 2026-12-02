import AppKit
import LLMMonitorCore
import Observation
import QuartzCore
import SwiftUI

@MainActor
final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class FloatingPanelController: NSObject, NSWindowDelegate {
    private static let frameDefaultsKey = "LLMMonitor.FloatingPanelFrame"
    private static let compactSize = NSSize(width: 316, height: 126)
    private static let expandedSize = NSSize(width: 390, height: 356)

    private let viewModel: MonitorViewModel
    private let panel: FloatingPanel
    private var lastCompactMode: Bool
    private var isStopped = false
    private var isUpdatingFrame = false
    private var persistFrameWorkItem: DispatchWorkItem?

    init(viewModel: MonitorViewModel) {
        self.viewModel = viewModel
        self.lastCompactMode = viewModel.config.floatingWidgetCompact

        let initialSize = viewModel.config.floatingWidgetCompact
            ? Self.compactSize
            : Self.expandedSize
        let initialFrame = Self.initialPanelFrame(targetSize: initialSize)

        let panel = FloatingPanel(
            contentRect: initialFrame,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // Keep background window dragging off so AppKit never hijacks clicks on HUD buttons.
        // Dragging is handled explicitly by HUDDragArea in the HUD header bar.
        panel.isMovableByWindowBackground = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = viewModel.config.floatingWidgetClickThrough
        panel.alphaValue = viewModel.config.floatingWidgetClickThrough ? 0.84 : 1.0

        self.panel = panel

        super.init()

        panel.delegate = self
        syncState()
        observeViewModel()
    }

    func stop() {
        isStopped = true
        persistFrameWorkItem?.cancel()
        persistFrameWorkItem = nil
        panel.orderOut(nil)
        panel.contentView = nil
    }

    private func attachContentViewIfNeeded() {
        guard panel.contentView == nil else { return }
        let frameSize = panel.frame.size
        let hostingView = FirstMouseHostingView(rootView: FloatingWidgetView(viewModel: viewModel))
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
        if compact != lastCompactMode {
            lastCompactMode = compact
            resizeForMode(compact: compact)
        }

        let clickThrough = viewModel.config.floatingWidgetClickThrough
        if panel.ignoresMouseEvents != clickThrough {
            panel.ignoresMouseEvents = clickThrough
        }
        let targetAlpha: CGFloat = clickThrough ? 0.84 : 1.0
        if abs(panel.alphaValue - targetAlpha) > 0.01 {
            panel.alphaValue = targetAlpha
        }

        if viewModel.isFloatingWidgetVisible {
            attachContentViewIfNeeded()
            let clamped = Self.clampFrame(panel.frame, visibleFrames: NSScreen.screens.map(\.visibleFrame))
            if clamped != panel.frame {
                isUpdatingFrame = true
                panel.setFrame(clamped, display: true)
                isUpdatingFrame = false
            }
            if !panel.isVisible {
                panel.orderFrontRegardless()
            }
        } else {
            if panel.isVisible {
                panel.orderOut(nil)
            }
            if panel.contentView != nil {
                panel.contentView = nil
            }
        }
    }

    private func resizeForMode(compact: Bool) {
        let targetSize = compact ? Self.compactSize : Self.expandedSize
        let current = panel.frame
        let candidate = NSRect(
            x: current.maxX - targetSize.width,
            y: current.maxY - targetSize.height,
            width: targetSize.width,
            height: targetSize.height
        )
        let clamped = Self.clampFrame(candidate, visibleFrames: NSScreen.screens.map(\.visibleFrame))
        isUpdatingFrame = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(clamped, display: true)
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isUpdatingFrame = false
                self.panel.invalidateShadow()
                self.persistFrame(clamped)
            }
        }
    }

    func windowDidMove(_ notification: Notification) {
        guard !isUpdatingFrame else { return }
        schedulePersistFrame(panel.frame)
    }

    func windowDidResize(_ notification: Notification) {
        guard !isUpdatingFrame else { return }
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
        let visibleFrames = NSScreen.screens.map(\.visibleFrame)
        if let saved = UserDefaults.standard.string(forKey: frameDefaultsKey) {
            let parsed = NSRectFromString(saved)
            if parsed.width >= 180, parsed.height >= 80 {
                let sized = NSRect(
                    x: parsed.maxX - targetSize.width,
                    y: parsed.maxY - targetSize.height,
                    width: targetSize.width,
                    height: targetSize.height
                )
                return clampFrame(sized, visibleFrames: visibleFrames)
            }
        }

        return defaultTopRightFrame(size: targetSize, visibleFrames: visibleFrames)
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

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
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
