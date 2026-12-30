import AppKit
import SwiftUI
import Combine

final class FloatingCaptionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class CaptionPanelController: NSObject, NSWindowDelegate {
    let panel: FloatingCaptionPanel
    private let settings: AppSettings
    private var cancellables = Set<AnyCancellable>()
    private var isApplyingProgrammaticFrame = false
    private var isUserLiveResizing = false

    init(
        settings: AppSettings,
        engine: BilingualASREngine,
        audio: AudioCaptureManager,
        onOpenTranscript: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.settings = settings

        let initialRect = NSRect(
            x: settings.customX,
            y: settings.customY,
            width: settings.overlayWidth,
            height: settings.overlayHeight
        )

        self.panel = FloatingCaptionPanel(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )

        super.init()

        panel.delegate = self
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.minSize = NSSize(width: 460, height: 105)
        panel.maxSize = NSSize(width: 1800, height: 520)

        let rootView = CaptionOverlayView(
            settings: settings,
            engine: engine,
            audio: audio,
            onSelectPosition: { [weak self] preset in
                self?.applyPreset(preset, animate: true)
            },
            onOpenTranscript: onOpenTranscript,
            onOpenSettings: onOpenSettings
        )

        let hosting = NSHostingView(rootView: rootView)
        // Prevent SwiftUI content changes during live caption streaming from ever resizing the NSPanel!
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: initialRect.size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        applyInitialPosition()
        observeSettings()
    }

    private func observeSettings() {
        settings.$clickThrough
            .receive(on: RunLoop.main)
            .sink { [weak self] clickThrough in
                self?.panel.ignoresMouseEvents = clickThrough
            }
            .store(in: &cancellables)

        settings.$overlayWidth
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] newWidth in
                guard let self = self, !self.isApplyingProgrammaticFrame else { return }
                var f = self.panel.frame
                if abs(Double(f.width) - newWidth) > 2 {
                    f.size.width = CGFloat(newWidth)
                    if self.settings.positionPreset != .custom {
                        self.applyPreset(self.settings.positionPreset, animate: false)
                    } else {
                        self.setFrameProgrammatically(f, animate: false)
                    }
                }
            }
            .store(in: &cancellables)

        settings.$overlayHeight
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] newHeight in
                guard let self = self, !self.isApplyingProgrammaticFrame else { return }
                var f = self.panel.frame
                if abs(Double(f.height) - newHeight) > 2 {
                    f.size.height = CGFloat(newHeight)
                    if self.settings.positionPreset != .custom {
                        self.applyPreset(self.settings.positionPreset, animate: false)
                    } else {
                        self.setFrameProgrammatically(f, animate: false)
                    }
                }
            }
            .store(in: &cancellables)
    }

    private func applyInitialPosition() {
        if settings.positionPreset == .custom {
            let candidate = NSRect(
                x: settings.customX,
                y: settings.customY,
                width: settings.overlayWidth,
                height: settings.overlayHeight
            )
            let onAnyScreen = NSScreen.screens.contains { $0.visibleFrame.intersects(candidate) }
            if onAnyScreen {
                setFrameProgrammatically(candidate, animate: false)
                return
            }
        }
        let preset = (settings.positionPreset == .custom) ? .bottomCenter : settings.positionPreset
        applyPreset(preset, animate: false)
    }

    func applyPreset(_ preset: CaptionPositionPreset, animate: Bool) {
        settings.positionPreset = preset
        guard preset != .custom else { return }

        let targetScreen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = targetScreen?.visibleFrame else { return }

        let w = min(CGFloat(settings.overlayWidth), visible.width - 32)
        let h = min(CGFloat(settings.overlayHeight), visible.height - 32)
        let marginX: CGFloat = 24
        let marginY: CGFloat = 22

        let x: CGFloat
        let y: CGFloat

        switch preset {
        case .topCenter:
            x = visible.midX - w / 2
            y = visible.maxY - h - marginY
        case .bottomCenter:
            x = visible.midX - w / 2
            y = visible.minY + marginY
        case .topLeft:
            x = visible.minX + marginX
            y = visible.maxY - h - marginY
        case .topRight:
            x = visible.maxX - w - marginX
            y = visible.maxY - h - marginY
        case .bottomLeft:
            x = visible.minX + marginX
            y = visible.minY + marginY
        case .bottomRight:
            x = visible.maxX - w - marginX
            y = visible.minY + marginY
        case .custom:
            return
        }

        let targetRect = NSRect(x: round(x), y: round(y), width: round(w), height: round(h))
        settings.customX = Double(targetRect.origin.x)
        settings.customY = Double(targetRect.origin.y)
        setFrameProgrammatically(targetRect, animate: animate)
    }

    private func setFrameProgrammatically(_ rect: NSRect, animate: Bool) {
        isApplyingProgrammaticFrame = true
        panel.setFrame(rect, display: true, animate: animate)
        DispatchQueue.main.asyncAfter(deadline: .now() + (animate ? 0.25 : 0.05)) { [weak self] in
            self?.isApplyingProgrammaticFrame = false
        }
    }

    func show() {
        panel.orderFrontRegardless()
    }

    func toggleVisibility() {
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
        }
    }

    // MARK: - NSWindowDelegate

    func windowWillStartLiveResize(_ notification: Notification) {
        isUserLiveResizing = true
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        isUserLiveResizing = false
        let f = panel.frame
        isApplyingProgrammaticFrame = true
        settings.overlayWidth = Double(f.size.width)
        settings.overlayHeight = Double(f.size.height)
        settings.customX = Double(f.origin.x)
        settings.customY = Double(f.origin.y)
        isApplyingProgrammaticFrame = false
    }

    func windowDidMove(_ notification: Notification) {
        guard !isApplyingProgrammaticFrame, !isUserLiveResizing else { return }
        let f = panel.frame
        settings.customX = Double(f.origin.x)
        settings.customY = Double(f.origin.y)
        if settings.positionPreset != .custom {
            settings.positionPreset = .custom
        }
    }

    func windowDidResize(_ notification: Notification) {
        // Only record size changes initiated by explicit user mouse live-resizing,
        // never from internal layout passes.
        guard !isApplyingProgrammaticFrame, isUserLiveResizing || panel.inLiveResize else { return }
        let f = panel.frame
        isApplyingProgrammaticFrame = true
        settings.overlayWidth = Double(f.size.width)
        settings.overlayHeight = Double(f.size.height)
        isApplyingProgrammaticFrame = false
    }
}
