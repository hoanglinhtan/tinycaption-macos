import SwiftUI
import AppKit

struct MiniLevelMeter: View {
    let level: Float
    let active: Bool
    let tint: Color

    var body: some View {
        HStack(spacing: 1.5) {
            ForEach(0..<4, id: \.self) { bar in
                let threshold = Float(bar) * 0.22 + 0.05
                let lit = active && level >= threshold
                RoundedRectangle(cornerRadius: 1)
                    .fill(lit ? tint : Color.white.opacity(0.22))
                    .frame(width: 2.5, height: CGFloat(5 + bar * 2))
            }
        }
        .frame(height: 12)
    }
}

struct SpeakerTagBadge: View {
    let source: AudioSourceKind
    let language: String
    let fontSize: Double

    private var badgeColor: Color {
        switch source {
        case .meeting:
            return Color(red: 0.25, green: 0.66, blue: 1.0)
        case .mic:
            return Color(red: 0.20, green: 0.84, blue: 0.60)
        }
    }

    var body: some View {
        Text("\(source.badgeTitle.uppercased()) · \(language.uppercased())")
            .font(.system(size: max(10, fontSize * 0.56), weight: .bold, design: .rounded))
            .foregroundColor(.black.opacity(0.88))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(badgeColor)
            )
    }
}

struct CaptionOverlayView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var engine: BilingualASREngine
    @ObservedObject var audio: AudioCaptureManager

    let onSelectPosition: (CaptionPositionPreset) -> Void
    let onOpenTranscript: () -> Void
    let onOpenSettings: () -> Void

    private var recentCommittedEntries: [TranscriptEntry] {
        let liveCount = (engine.meetingLiveLine != nil ? 1 : 0) + (engine.micLiveLine != nil ? 1 : 0)
        let keepCommitted = max(1, settings.maxVisibleLines - min(liveCount, settings.maxVisibleLines - 1))
        return Array(engine.transcriptEntries.suffix(keepCommitted))
    }

    private var orderedLiveLines: [LiveLineItem] {
        [engine.meetingLiveLine, engine.micLiveLine]
            .compactMap { $0 }
            .sorted { $0.updatedAt < $1.updatedAt }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if settings.clickThrough {
                clickThroughHeader
            } else {
                interactiveControlBar
            }

            if let warn = audio.warningMessage, !settings.clickThrough {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.yellow)
                        .font(.system(size: 11))
                    Text(warn)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.yellow.opacity(0.95))
                        .lineLimit(2)
                    Spacer()
                    Button("Cấp quyền") {
                        audio.requestScreenAudioPermissionAndRetry()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.22)))
                    .foregroundColor(.white)

                    Button("Mở Cài đặt") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.14)))
                    .foregroundColor(.white)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.orange.opacity(0.18)))
            }

            captionLinesBody
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(red: 0.07, green: 0.08, blue: 0.11).opacity(settings.backgroundOpacity))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            settings.clickThrough ? Color.white.opacity(0.10) : Color.white.opacity(0.22),
                            lineWidth: 1
                        )
                )
        )
    }

    private var clickThroughHeader: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(settings.isListening ? Color.green : Color.gray)
                .frame(width: 7, height: 7)
            Text("TinyCaption · \(settings.languageMode.shortLabel)")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white.opacity(0.65))
            Spacer()
            HStack(spacing: 4) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 10))
                Text("Click-through đang bật (Mở khoá: ⌥⌘L hoặc icon CC trên Menu Bar)")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundColor(.white.opacity(0.65))
        }
    }

    private var interactiveControlBar: some View {
        HStack(spacing: 7) {
            // Listen / Pause pill
            Button {
                settings.isListening.toggle()
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill( !engine.isReady ? Color.orange : (settings.isListening ? Color.green : Color.gray) )
                        .frame(width: 8, height: 8)
                    Text(!engine.isReady ? "Đang nạp…" : (settings.isListening ? "Live" : "Tạm dừng"))
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.white.opacity(0.13)))
                .foregroundColor(.white)
            }
            .buttonStyle(.plain)
            .help("Tạm dừng hoặc tiếp tục nhận dạng phụ đề")

            // Meeting System Audio toggle
            Button {
                settings.captureMeetingAudio.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: settings.captureMeetingAudio ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.system(size: 11))
                    Text("Họp")
                        .font(.system(size: 11.5, weight: .semibold))
                    MiniLevelMeter(
                        level: audio.meetingLevel,
                        active: settings.isListening && settings.captureMeetingAudio,
                        tint: Color(red: 0.30, green: 0.72, blue: 1.0)
                    )
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(
                        settings.captureMeetingAudio
                            ? Color(red: 0.20, green: 0.55, blue: 0.95).opacity(0.35)
                            : Color.white.opacity(0.08)
                    )
                )
                .foregroundColor(settings.captureMeetingAudio ? .white : .white.opacity(0.5))
            }
            .buttonStyle(.plain)
            .help("Bật/Tắt bắt âm thanh cuộc họp (System Audio)")

            // User Microphone toggle
            Button {
                settings.captureMicAudio.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: settings.captureMicAudio ? "mic.fill" : "mic.slash.fill")
                        .font(.system(size: 11))
                    Text("Tôi")
                        .font(.system(size: 11.5, weight: .semibold))
                    MiniLevelMeter(
                        level: audio.micLevel,
                        active: settings.isListening && settings.captureMicAudio,
                        tint: Color(red: 0.22, green: 0.88, blue: 0.62)
                    )
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(
                        settings.captureMicAudio
                            ? Color(red: 0.16, green: 0.72, blue: 0.50).opacity(0.35)
                            : Color.white.opacity(0.08)
                    )
                )
                .foregroundColor(settings.captureMicAudio ? .white : .white.opacity(0.5))
            }
            .buttonStyle(.plain)
            .help("Bật/Tắt bắt Microphone của bạn")

            Divider()
                .frame(height: 14)
                .overlay(Color.white.opacity(0.2))

            // Language Mode switcher (AUTO EN★ / EN / VI)
            HStack(spacing: 2) {
                ForEach(LanguageMode.allCases) { mode in
                    Button {
                        settings.languageMode = mode
                    } label: {
                        Text(mode.shortLabel)
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                Capsule().fill(
                                    settings.languageMode == mode
                                        ? Color.white.opacity(0.90)
                                        : Color.clear
                                )
                            )
                            .foregroundColor(settings.languageMode == mode ? .black : .white.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(Capsule().fill(Color.white.opacity(0.10)))
            .help("Chế độ ngôn ngữ: Tự động ưu tiên Tiếng Anh, chỉ Tiếng Anh, hoặc chỉ Tiếng Việt")

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                // Quick Demo Test button
                Button {
                    audio.runBilingualDemoTest()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: audio.isRunningDemo ? "waveform" : "play.fill")
                            .font(.system(size: 10))
                        Text(audio.isRunningDemo ? "Đang thử…" : "Thử EN/VI")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.white.opacity(0.11)))
                    .foregroundColor(.white.opacity(0.88))
                }
                .buttonStyle(.plain)
                .disabled(!engine.isReady || audio.isRunningDemo)
                .help("Chạy đoạn hội thoại mẫu Tiếng Anh + Tiếng Việt để kiểm tra nhanh phụ đề")

                // Position quick menu
                Menu {
                    Section("Vị trí đặt khung phụ đề") {
                        ForEach(CaptionPositionPreset.selectablePresets) { preset in
                            Button {
                                onSelectPosition(preset)
                            } label: {
                                if settings.positionPreset == preset {
                                    Text("✓ \(preset.title)")
                                } else {
                                    Text("   \(preset.title)")
                                }
                            }
                        }
                    }
                    Divider()
                    Section("Cỡ chữ nhanh") {
                        Button("Chữ lớn hơn (A+)") { settings.fontSize = min(36, settings.fontSize + 2) }
                        Button("Chữ nhỏ hơn (A-)") { settings.fontSize = max(13, settings.fontSize - 2) }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "pip.swap")
                            .font(.system(size: 11))
                        Text("Vị trí")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
                    .foregroundColor(.white)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Chọn nhanh vị trí khung phụ đề trên màn hình (hoặc kéo-thả trực tiếp khung này)")

                // Click-through lock button
                Button {
                    settings.clickThrough = true
                } label: {
                    Image(systemName: "hand.point.up.left.and.text")
                        .font(.system(size: 12))
                        .padding(5)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                        .foregroundColor(.white.opacity(0.9))
                }
                .buttonStyle(.plain)
                .help("Bật Click-through: bấm chuột xuyên qua khung phụ đề (Nhấn ⌥⌘L để mở khoá lại)")

                // Transcript window button
                Button(action: onOpenTranscript) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 12))
                        .padding(5)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                        .foregroundColor(.white.opacity(0.9))
                }
                .buttonStyle(.plain)
                .help("Mở cửa sổ lịch sử & xuất biên bản cuộc họp")

                // Settings window button
                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 12))
                        .padding(5)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                        .foregroundColor(.white.opacity(0.9))
                }
                .buttonStyle(.plain)
                .help("Cấu hình vị trí, cỡ chữ, độ mờ và từ khoá cuộc họp")
            }
        }
    }

    private var liveScrollSignature: String {
        let c = engine.transcriptEntries.count
        let lastID = engine.transcriptEntries.last?.id.uuidString ?? ""
        let mOpen = engine.meetingLiveLine?.partialOpen ?? ""
        let mTail = engine.meetingLiveLine?.partialTail ?? ""
        let uOpen = engine.micLiveLine?.partialOpen ?? ""
        let uTail = engine.micLiveLine?.partialTail ?? ""
        return "\(c)|\(lastID)|\(mOpen.count)|\(mTail.count)|\(uOpen.count)|\(uTail.count)"
    }

    private var captionLinesBody: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 6) {
                        if recentCommittedEntries.isEmpty && orderedLiveLines.isEmpty {
                            HStack(spacing: 8) {
                                Text(
                                    !engine.isReady
                                        ? engine.statusMessage
                                        : (settings.isListening
                                            ? "Đang lắng nghe cuộc họp (Tiếng Anh ★ & Tiếng Việt)… Kéo khung này đến vị trí bất kỳ hoặc chọn nút Vị trí."
                                            : "Đang tạm dừng nhận dạng. Bấm Live để tiếp tục.")
                                )
                                .font(.system(size: max(14, settings.fontSize * 0.82), weight: .medium))
                                .foregroundColor(.white.opacity(0.55))
                                .lineLimit(2)
                            }
                            .padding(.top, 4)
                        } else {
                            ForEach(recentCommittedEntries) { entry in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    SpeakerTagBadge(source: entry.source, language: entry.language, fontSize: settings.fontSize)
                                    Text(entry.text)
                                        .font(.system(size: settings.fontSize, weight: .medium))
                                        .foregroundColor(.white.opacity(0.94))
                                        .shadow(color: .black.opacity(0.55), radius: 2, x: 0, y: 1)
                                        .multilineTextAlignment(.leading)
                                }
                                .frame(maxWidth: max(120, geo.size.width - 4), alignment: .leading)
                            }

                            ForEach(orderedLiveLines) { live in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    SpeakerTagBadge(source: live.source, language: live.language, fontSize: settings.fontSize)
                                    (
                                        Text(live.partialOpen)
                                            .font(.system(size: settings.fontSize, weight: .semibold))
                                            .foregroundColor(Color(red: 1.0, green: 0.96, blue: 0.78))
                                        +
                                        Text(live.partialTail.isEmpty ? "" : (live.partialOpen.isEmpty ? live.partialTail : " " + live.partialTail))
                                            .font(.system(size: settings.fontSize, weight: .regular))
                                            .foregroundColor(.white.opacity(0.58))
                                        +
                                        Text(" ▍")
                                            .font(.system(size: settings.fontSize * 0.82, weight: .bold))
                                            .foregroundColor(.green.opacity(0.85))
                                    )
                                    .shadow(color: .black.opacity(0.55), radius: 2, x: 0, y: 1)
                                    .multilineTextAlignment(.leading)
                                }
                                .frame(maxWidth: max(120, geo.size.width - 4), alignment: .leading)
                            }
                        }

                        Color.clear
                            .frame(height: 1)
                            .id("caption-bottom-anchor")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: liveScrollSignature) { _ in
                    proxy.scrollTo("caption-bottom-anchor", anchor: .bottom)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}
