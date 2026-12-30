import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Transcript History Window View

struct TranscriptWindowView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var engine: BilingualASREngine

    @State private var searchText: String = ""
    @State private var sourceFilter: String = "all" // "all", "meeting", "mic"
    @State private var copiedBanner: Bool = false

    private var filteredEntries: [TranscriptEntry] {
        engine.transcriptEntries.filter { entry in
            if sourceFilter == "meeting" && entry.source != .meeting { return false }
            if sourceFilter == "mic" && entry.source != .mic { return false }
            if !searchText.isEmpty {
                return entry.text.localizedCaseInsensitiveContains(searchText)
            }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Toolbar
            HStack(spacing: 10) {
                TextField("Tìm trong biên bản cuộc họp…", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)

                Picker("Nguồn", selection: $sourceFilter) {
                    Text("Tất cả (\(engine.transcriptEntries.count))").tag("all")
                    Text("Họp").tag("meeting")
                    Text("Tôi").tag("mic")
                }
                .pickerStyle(.segmented)
                .frame(width: 220)

                Spacer()

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(engine.formattedPlainTextTranscript(), forType: .string)
                    copiedBanner = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copiedBanner = false }
                } label: {
                    Label(copiedBanner ? "Đã sao chép!" : "Sao chép", systemImage: copiedBanner ? "checkmark" : "doc.on.doc")
                }
                .disabled(engine.transcriptEntries.isEmpty)

                Button {
                    exportFile(markdown: true)
                } label: {
                    Label("Xuất .md", systemImage: "arrow.down.doc")
                }
                .disabled(engine.transcriptEntries.isEmpty)

                Button {
                    exportFile(markdown: false)
                } label: {
                    Label("Xuất .txt", systemImage: "doc.plaintext")
                }
                .disabled(engine.transcriptEntries.isEmpty)

                Button(role: .destructive) {
                    engine.clearTranscript()
                } label: {
                    Label("Xoá", systemImage: "trash")
                }
                .disabled(engine.transcriptEntries.isEmpty)
            }
            .padding(12)

            Divider()

            // Transcript list
            if filteredEntries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "captions.bubble")
                        .font(.system(size: 36))
                        .foregroundColor(.secondary)
                    Text(engine.transcriptEntries.isEmpty ? "Chưa có nội dung cuộc họp nào được ghi nhận." : "Không tìm thấy kết quả phù hợp.")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List(filteredEntries) { entry in
                        HStack(alignment: .top, spacing: 10) {
                            Text(entry.timeString)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundColor(.secondary)
                                .frame(width: 62, alignment: .leading)

                            SpeakerTagBadge(source: entry.source, language: entry.language, fontSize: 16)
                                .frame(width: 72, alignment: .leading)

                            Text(entry.text)
                                .font(.system(size: 14))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 3)
                        .id(entry.id)
                    }
                    .onChange(of: engine.transcriptEntries.count) { _ in
                        if let last = filteredEntries.last {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }

            Divider()

            // Footer auto-save status
            HStack {
                Toggle("Tự động lưu biên bản vào ~/Documents/TinyCaption", isOn: $settings.autoSaveTranscript)
                    .font(.system(size: 12))
                Spacer()
                if let path = engine.autoSavedFilePath {
                    Button("Mở trong Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                    }
                    .font(.system(size: 12))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(minWidth: 680, minHeight: 420)
    }

    private func exportFile(markdown: Bool) {
        let panel = NSSavePanel()
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd_HH-mm"
        let ext = markdown ? "md" : "txt"
        panel.nameFieldStringValue = "Meeting_Transcript_\(df.string(from: Date())).\(ext)"
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            let content = markdown ? engine.formattedMarkdownTranscript() : engine.formattedPlainTextTranscript()
            try? content.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

// MARK: - Settings Window View

struct SettingsWindowView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var engine: BilingualASREngine
    @ObservedObject var audio: AudioCaptureManager
    let onSelectPosition: (CaptionPositionPreset) -> Void

    private let gridPresets: [[CaptionPositionPreset]] = [
        [.topLeft, .topCenter, .topRight],
        [.bottomLeft, .bottomCenter, .bottomRight]
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Section 1: Screen Position Configurator
                GroupBox(label: Label("Vị trí & Kích thước khung Caption", systemImage: "macwindow.on.rectangle").font(.headline)) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Chọn nhanh vị trí trên màn hình (hoặc dùng chuột kéo trực tiếp khung phụ đề tới bất kỳ đâu):")
                            .font(.system(size: 12.5))
                            .foregroundColor(.secondary)

                        VStack(spacing: 8) {
                            ForEach(0..<gridPresets.count, id: \.self) { row in
                                HStack(spacing: 8) {
                                    ForEach(gridPresets[row]) { preset in
                                        Button {
                                            onSelectPosition(preset)
                                        } label: {
                                            Text(preset.title)
                                                .font(.system(size: 12, weight: settings.positionPreset == preset ? .bold : .medium))
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 8)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 8)
                                                        .fill(settings.positionPreset == preset ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.10))
                                                )
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 8)
                                                        .stroke(settings.positionPreset == preset ? Color.accentColor : Color.clear, lineWidth: 1.5)
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        if settings.positionPreset == .custom {
                            Text("Hiện tại: Đang dùng vị trí tự kéo (X: \(Int(settings.customX)), Y: \(Int(settings.customY)))")
                                .font(.system(size: 11.5))
                                .foregroundColor(.secondary)
                        }

                        Divider()

                        HStack {
                            Text("Chiều rộng khung:")
                                .frame(width: 140, alignment: .leading)
                            Slider(value: $settings.overlayWidth, in: 460...1400, step: 10)
                            Text("\(Int(settings.overlayWidth)) px")
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 65, alignment: .trailing)
                        }

                        HStack {
                            Text("Chiều cao khung:")
                                .frame(width: 140, alignment: .leading)
                            Slider(value: $settings.overlayHeight, in: 110...420, step: 5)
                            Text("\(Int(settings.overlayHeight)) px")
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 65, alignment: .trailing)
                        }

                        HStack {
                            Text("Cỡ chữ phụ đề:")
                                .frame(width: 140, alignment: .leading)
                            Slider(value: $settings.fontSize, in: 13...36, step: 1)
                            Text("\(Int(settings.fontSize)) pt")
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 65, alignment: .trailing)
                        }

                        HStack {
                            Text("Độ đậm nền:")
                                .frame(width: 140, alignment: .leading)
                            Slider(value: $settings.backgroundOpacity, in: 0.25...0.98, step: 0.02)
                            Text("\(Int(settings.backgroundOpacity * 100))%")
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 65, alignment: .trailing)
                        }

                        HStack {
                            Text("Số dòng hiển thị:")
                                .frame(width: 140, alignment: .leading)
                            Stepper(value: $settings.maxVisibleLines, in: 1...6) {
                                Text("\(settings.maxVisibleLines) dòng gần nhất")
                            }
                            Spacer()
                            Toggle("Chế độ Click-through (⌥⌘L)", isOn: $settings.clickThrough)
                        }
                    }
                    .padding(10)
                }

                // Section 2: Language & Meeting Context Biasing
                GroupBox(label: Label("Ngôn ngữ cuộc họp (Anh ★ / Việt Offline)", systemImage: "globe.asia.australia.fill").font(.headline)) {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("Chế độ nhận dạng:", selection: $settings.languageMode) {
                            ForEach(LanguageMode.allCases) { mode in
                                Text(mode.menuTitle).tag(mode)
                            }
                        }
                        .pickerStyle(.radioGroup)

                        Divider()

                        Text("Từ khoá chuyên ngành / Tên dự án / Tên đồng nghiệp (Context Biasing):")
                            .font(.system(size: 12.5, weight: .medium))
                        TextField("Ví dụ: Kubernetes, Cloudflare, Sprint Review, Nguyễn Minh…", text: $settings.contextKeywords)
                            .textFieldStyle(.roundedBorder)
                        Text("Giúp tinyasr ưu tiên nhận diện chính xác tên riêng và thuật ngữ tiếng Anh/Việt trong cuộc họp.")
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                    .padding(10)
                }

                // Section 3: Audio Sources & Shortcuts
                GroupBox(label: Label("Nguồn âm thanh & Phím tắt toàn cục", systemImage: "waveform.circle.fill").font(.headline)) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 20) {
                            Toggle("Bắt âm thanh cuộc họp (System Audio)", isOn: $settings.captureMeetingAudio)
                            Toggle("Bắt Microphone của tôi", isOn: $settings.captureMicAudio)
                        }

                        HStack(spacing: 10) {
                            Button("Quyền Screen Recording (System Audio)") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            Button("Quyền Microphone") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                        }
                        .padding(.top, 2)

                        Divider()

                        Text("Phím tắt nhanh mọi lúc:  •  ⌥⌘C : Ẩn / Hiện khung phụ đề   •  ⌥⌘L : Bật / Tắt Click-through")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                    .padding(10)
                }
            }
            .padding(16)
        }
        .frame(width: 580, height: 590)
    }
}
