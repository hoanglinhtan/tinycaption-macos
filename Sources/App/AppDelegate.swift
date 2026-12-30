import AppKit
import SwiftUI
import Carbon.HIToolbox
import Combine

private var sharedHotKeyAppDelegate: AppDelegate? = nil

private func carbonHotKeyHandler(
    nextHandler: EventHandlerCallRef?,
    event: EventRef?,
    userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event = event else { return noErr }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    if status == noErr {
        DispatchQueue.main.async {
            sharedHotKeyAppDelegate?.handleGlobalHotKey(id: hotKeyID.id)
        }
    }
    return noErr
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings = AppSettings()
    lazy var engine = BilingualASREngine(settings: settings)
    lazy var audio = AudioCaptureManager(settings: settings, asrEngine: engine)

    private var captionController: CaptionPanelController!
    private var transcriptWindow: NSWindow? = nil
    private var settingsWindow: NSWindow? = nil
    private var statusItem: NSStatusItem!
    private var cancellables = Set<AnyCancellable>()

    private var hotKeyToggleCaption: EventHotKeyRef? = nil
    private var hotKeyToggleClickThrough: EventHotKeyRef? = nil
    private var hotKeyHandlerRef: EventHandlerRef? = nil

    func applicationDidFinishLaunching(_ notification: Notification) {
        sharedHotKeyAppDelegate = self
        NSApp.setActivationPolicy(.accessory) // Clean floating overlay + Menu Bar app without cluttering Cmd+Tab unless windows open

        captionController = CaptionPanelController(
            settings: settings,
            engine: engine,
            audio: audio,
            onOpenTranscript: { [weak self] in self?.showTranscriptWindow() },
            onOpenSettings: { [weak self] in self?.showSettingsWindow() }
        )
        captionController.show()

        setupMenuBarStatusItem()
        registerGlobalHotKeys()
        audio.startInitialCapture()

        // Launch optional CLI self-test mode if `--demo-test` passed (useful for automated verification)
        if CommandLine.arguments.contains("--demo-test") {
            engine.$isReady
                .filter { $0 }
                .first()
                .sink { [weak self] _ in
                    self?.audio.runBilingualDemoTest()
                }
                .store(in: &cancellables)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        audio.stopAll()
        if let hk1 = hotKeyToggleCaption { UnregisterEventHotKey(hk1) }
        if let hk2 = hotKeyToggleClickThrough { UnregisterEventHotKey(hk2) }
    }

    // MARK: - Menu Bar Status Item

    private func setupMenuBarStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateStatusButtonAppearance()

        Publishers.CombineLatest3(settings.$isListening, settings.$clickThrough, settings.$languageMode)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _ in
                self?.updateStatusButtonAppearance()
                self?.rebuildMenu()
            }
            .store(in: &cancellables)

        Publishers.CombineLatest3(settings.$captureMeetingAudio, settings.$captureMicAudio, settings.$positionPreset)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _ in
                self?.rebuildMenu()
            }
            .store(in: &cancellables)

        rebuildMenu()
    }

    private func updateStatusButtonAppearance() {
        guard let button = statusItem.button else { return }
        let iconName = settings.isListening ? "captions.bubble.fill" : "captions.bubble"
        button.image = NSImage(systemSymbolName: iconName, accessibilityDescription: "TinyCaption")
        button.imagePosition = .imageLeading
        button.title = settings.clickThrough ? " 🔒" : ""
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        let listenTitle = settings.isListening ? "● Đang nghe Live Caption (Bấm để tạm dừng)" : "▶ Tiếp tục nghe Live Caption"
        let listenItem = NSMenuItem(title: listenTitle, action: #selector(toggleListening), keyEquivalent: "")
        listenItem.target = self
        menu.addItem(listenItem)

        let showHideItem = NSMenuItem(title: "Ẩn / Hiện khung Caption", action: #selector(toggleOverlayVisibility), keyEquivalent: "c")
        showHideItem.keyEquivalentModifierMask = [.option, .command]
        showHideItem.target = self
        menu.addItem(showHideItem)

        let clickThroughItem = NSMenuItem(
            title: settings.clickThrough ? "✓ Chế độ Click-through (Bấm để mở khoá)" : "Bật chế độ Click-through",
            action: #selector(toggleClickThrough),
            keyEquivalent: "l"
        )
        clickThroughItem.keyEquivalentModifierMask = [.option, .command]
        clickThroughItem.target = self
        menu.addItem(clickThroughItem)

        menu.addItem(.separator())

        // Audio Sources
        let meetingItem = NSMenuItem(
            title: (settings.captureMeetingAudio ? "✓ " : "   ") + "🔊 Bắt âm thanh cuộc họp (System Audio)",
            action: #selector(toggleMeetingAudio),
            keyEquivalent: ""
        )
        meetingItem.target = self
        menu.addItem(meetingItem)

        let micItem = NSMenuItem(
            title: (settings.captureMicAudio ? "✓ " : "   ") + "🎙️ Bắt Microphone của tôi",
            action: #selector(toggleMicAudio),
            keyEquivalent: ""
        )
        micItem.target = self
        menu.addItem(micItem)

        menu.addItem(.separator())

        // Language Mode Submenu
        let langMenu = NSMenu()
        for mode in LanguageMode.allCases {
            let item = NSMenuItem(
                title: (settings.languageMode == mode ? "✓ " : "   ") + mode.menuTitle,
                action: #selector(selectLanguageMode(_:)),
                keyEquivalent: ""
            )
            item.representedObject = mode.rawValue
            item.target = self
            langMenu.addItem(item)
        }
        let langRoot = NSMenuItem(title: "Ngôn ngữ: \(settings.languageMode.shortLabel)", action: nil, keyEquivalent: "")
        langRoot.submenu = langMenu
        menu.addItem(langRoot)

        // Position Presets Submenu
        let posMenu = NSMenu()
        for preset in CaptionPositionPreset.selectablePresets {
            let item = NSMenuItem(
                title: (settings.positionPreset == preset ? "✓ " : "   ") + preset.title,
                action: #selector(selectPositionPreset(_:)),
                keyEquivalent: ""
            )
            item.representedObject = preset.rawValue
            item.target = self
            posMenu.addItem(item)
        }
        let posRoot = NSMenuItem(title: "Vị trí đặt Caption", action: nil, keyEquivalent: "")
        posRoot.submenu = posMenu
        menu.addItem(posRoot)

        menu.addItem(.separator())

        let demoItem = NSMenuItem(title: "▶ Chạy thử hội thoại mẫu (Anh + Việt)", action: #selector(runDemoTest), keyEquivalent: "")
        demoItem.target = self
        menu.addItem(demoItem)

        let transcriptItem = NSMenuItem(title: "📝 Mở Biên bản cuộc họp (Transcript)…", action: #selector(showTranscriptWindow), keyEquivalent: "t")
        transcriptItem.keyEquivalentModifierMask = [.command]
        transcriptItem.target = self
        menu.addItem(transcriptItem)

        let settingsItem = NSMenuItem(title: "⚙️ Cấu hình vị trí & giao diện…", action: #selector(showSettingsWindow), keyEquivalent: ",")
        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Thoát TinyCaption", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.keyEquivalentModifierMask = [.command]
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    // MARK: - Global Carbon HotKeys (⌥⌘C and ⌥⌘L — works without Accessibility prompts!)

    private func registerGlobalHotKeys() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), carbonHotKeyHandler, 1, &eventType, nil, &hotKeyHandlerRef)

        let modifiers = UInt32(optionKey | cmdKey)
        // ⌥⌘C -> keyCode kVK_ANSI_C (8), id = 1
        let id1 = EventHotKeyID(signature: OSType(0x54434150), id: 1)
        RegisterEventHotKey(UInt32(kVK_ANSI_C), modifiers, id1, GetApplicationEventTarget(), 0, &hotKeyToggleCaption)

        // ⌥⌘L -> keyCode kVK_ANSI_L (37), id = 2
        let id2 = EventHotKeyID(signature: OSType(0x54434150), id: 2)
        RegisterEventHotKey(UInt32(kVK_ANSI_L), modifiers, id2, GetApplicationEventTarget(), 0, &hotKeyToggleClickThrough)
    }

    func handleGlobalHotKey(id: UInt32) {
        switch id {
        case 1:
            toggleOverlayVisibility()
        case 2:
            toggleClickThrough()
        default:
            break
        }
    }

    // MARK: - Actions

    @objc private func toggleListening() {
        settings.isListening.toggle()
    }

    @objc private func toggleOverlayVisibility() {
        captionController.toggleVisibility()
    }

    @objc private func toggleClickThrough() {
        settings.clickThrough.toggle()
        if !settings.clickThrough {
            captionController.show()
        }
    }

    @objc private func toggleMeetingAudio() {
        settings.captureMeetingAudio.toggle()
    }

    @objc private func toggleMicAudio() {
        settings.captureMicAudio.toggle()
    }

    @objc private func selectLanguageMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let mode = LanguageMode(rawValue: raw) {
            settings.languageMode = mode
        }
    }

    @objc private func selectPositionPreset(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let preset = CaptionPositionPreset(rawValue: raw) {
            captionController.show()
            captionController.applyPreset(preset, animate: true)
        }
    }

    @objc private func runDemoTest() {
        captionController.show()
        audio.runBilingualDemoTest()
    }

    @objc func showTranscriptWindow() {
        if transcriptWindow == nil {
            let view = TranscriptWindowView(settings: settings, engine: engine)
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 760, height: 480),
                styleMask: [.titled, .closable, .resizable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            win.title = "TinyCaption — Biên bản cuộc họp (Offline Transcript)"
            win.contentView = NSHostingView(rootView: view)
            win.center()
            win.isReleasedWhenClosed = false
            transcriptWindow = win
        }
        NSApp.activate(ignoringOtherApps: true)
        transcriptWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func showSettingsWindow() {
        if settingsWindow == nil {
            let view = SettingsWindowView(
                settings: settings,
                engine: engine,
                audio: audio,
                onSelectPosition: { [weak self] preset in
                    self?.captionController.show()
                    self?.captionController.applyPreset(preset, animate: true)
                }
            )
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 580, height: 590),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            win.title = "TinyCaption — Cấu hình Vị trí & Ngôn ngữ"
            win.contentView = NSHostingView(rootView: view)
            win.center()
            win.isReleasedWhenClosed = false
            settingsWindow = win
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
