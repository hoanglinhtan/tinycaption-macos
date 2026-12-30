import Foundation
import Combine

private struct ASRWordJSON: Decodable {
    let text: String
    let start: Double?
    let end: Double?
    let join: Bool?
}

private struct ASREventJSON: Decodable {
    let type: String
    let words: [ASRWordJSON]?
    let open: [ASRWordJSON]?
    let tail: [ASRWordJSON]?
    let at: Double?
    let p: Double?
}

private func renderWords(_ words: [ASRWordJSON]) -> String {
    var result = ""
    for (idx, w) in words.enumerated() {
        if w.text == "\n" || w.text == "\n\n" {
            if !result.isEmpty { result += " " }
            continue
        }
        if idx > 0 && !(w.join ?? false) && !result.isEmpty && !result.hasSuffix(" ") {
            result += " "
        }
        result += w.text
    }
    return result.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Manages one audio source's streaming recognition state and English-primary bilingual switching.
private final class SourceStreamState {
    let source: AudioSourceKind
    var session: OpaquePointer? = nil
    var activeLang: String = "en" // "en" or "vi"
    var openText: String = ""
    var tailText: String = ""
    var lastCommittedSnippet: String = ""
    var lastActivityTime: Date = .distantPast

    /// Rolling audio window (up to 6s = 96,000 samples) across short clause commits for accurate language ID.
    var lidRollingPCM: [Float] = []
    /// Current uncommitted utterance samples (16 kHz mono float, max 25 seconds) for hot-replay when switching.
    var utterancePCM: [Float] = []
    /// Most recent short committed utterance (< 2.5s) in case LID switches right after a brief greeting clause.
    var recentCommittedPCM: [Float] = []
    var recentCommittedEntryID: UUID? = nil
    var recentCommittedAt: Date = .distantPast

    var samplesSinceLastLIDCheck: Int = 0
    var silenceSamplesCount: Int = 0
    var lidLockedForCurrentUtterance: Bool = false

    init(source: AudioSourceKind) {
        self.source = source
    }

    deinit {
        if let s = session {
            tinyasr_session_free(s)
        }
    }
}

final class BilingualASREngine: ObservableObject {
    @Published private(set) var isReady: Bool = false
    @Published private(set) var statusMessage: String = "Đang tải mô hình nhận dạng giọng nói offline…"
    @Published private(set) var transcriptEntries: [TranscriptEntry] = []
    @Published private(set) var meetingLiveLine: LiveLineItem? = nil
    @Published private(set) var micLiveLine: LiveLineItem? = nil
    @Published private(set) var autoSavedFilePath: String? = nil

    private let settings: AppSettings
    private let queue = DispatchQueue(label: "com.tinycaption.asr.engine", qos: .userInteractive)
    private var cancellables = Set<AnyCancellable>()

    private var enModels: OpaquePointer? = nil
    private var viModels: OpaquePointer? = nil
    private var lidModel: OpaquePointer? = nil

    private let meetingStream = SourceStreamState(source: .meeting)
    private let micStream = SourceStreamState(source: .mic)
    private let sessionStartDate = Date()
    private let jsonDecoder = JSONDecoder()

    init(settings: AppSettings) {
        self.settings = settings
        observeSettings()
        loadModelsAsync()
    }

    deinit {
        if let s = meetingStream.session { tinyasr_session_free(s); meetingStream.session = nil }
        if let s = micStream.session { tinyasr_session_free(s); micStream.session = nil }
        if let m = enModels { tinyasr_free(m) }
        if let m = viModels { tinyasr_free(m) }
        if let l = lidModel { tinylid_free(l) }
    }

    private func observeSettings() {
        settings.$languageMode
            .dropFirst()
            .sink { [weak self] newMode in
                self?.queue.async {
                    self?.applyLanguageModeChange(newMode)
                }
            }
            .store(in: &cancellables)

        settings.$contextKeywords
            .dropFirst()
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] keywords in
                self?.queue.async {
                    self?.applyContextKeywords(keywords)
                }
            }
            .store(in: &cancellables)
    }

    private static func locateModelsDirectory() -> URL? {
        if let bundleRes = Bundle.main.resourceURL {
            let candidate = bundleRes.appendingPathComponent("models", isDirectory: true)
            if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("en-ru-uk.tzf").path) {
                return candidate
            }
        }
        let execURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let candidates = [
            execURL.deletingLastPathComponent().appendingPathComponent("../Resources/models"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/models"),
            URL(fileURLWithPath: "/Users/silver/.gemini/antigravity/scratch/tinycaption-macos/Resources/models")
        ]
        for c in candidates {
            let standardized = c.standardizedFileURL
            if FileManager.default.fileExists(atPath: standardized.appendingPathComponent("en-ru-uk.tzf").path) {
                return standardized
            }
        }
        return nil
    }

    private static func physicalCoresCount() -> UInt32 {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.physicalcpu", &count, &size, nil, 0) == 0 && count > 0 {
            return UInt32(min(max(count, 1), 6))
        }
        return 4
    }

    private func loadModelsAsync() {
        queue.async { [weak self] in
            guard let self = self else { return }
            guard let modelsDir = Self.locateModelsDirectory() else {
                DispatchQueue.main.async {
                    self.statusMessage = "Lỗi: Không tìm thấy thư mục Resources/models"
                }
                return
            }

            let enPath = modelsDir.appendingPathComponent("en-ru-uk.tzf").path
            let viPath = modelsDir.appendingPathComponent("vi.tzf").path
            let vadPath = modelsDir.appendingPathComponent("silero_vad.onnx").path
            let parPath = modelsDir.appendingPathComponent("tinypar.tpar").path
            let lidURL = modelsDir.appendingPathComponent("tinylid.bin")

            let cores = Self.physicalCoresCount()
            var errBuf = [CChar](repeating: 0, count: 512)

            guard let enM = tinyasr_load_file(enPath, vadPath, &errBuf, errBuf.count) else {
                let msg = String(cString: errBuf)
                DispatchQueue.main.async { self.statusMessage = "Lỗi tải model EN: \(msg)" }
                return
            }
            tinycaption_enable_gcd_asr(enM, cores)
            if FileManager.default.fileExists(atPath: parPath) {
                _ = tinyasr_set_para_file(enM, parPath, &errBuf, errBuf.count)
            }
            self.enModels = enM

            guard let viM = tinyasr_load_file(viPath, vadPath, &errBuf, errBuf.count) else {
                let msg = String(cString: errBuf)
                DispatchQueue.main.async { self.statusMessage = "Lỗi tải model VI: \(msg)" }
                return
            }
            tinycaption_enable_gcd_asr(viM, cores)
            if FileManager.default.fileExists(atPath: parPath) {
                _ = tinyasr_set_para_file(viM, parPath, &errBuf, errBuf.count)
            }
            self.viModels = viM

            if let lidData = try? Data(contentsOf: lidURL),
               let vadData = try? Data(contentsOf: URL(fileURLWithPath: vadPath)) {
                let lidPtr: OpaquePointer? = lidData.withUnsafeBytes { rawBuf in
                    guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return nil }
                    return tinylid_load(base, lidData.count)
                }
                if let lidPtr = lidPtr {
                    _ = vadData.withUnsafeBytes { rawVad in
                        if let vadBase = rawVad.bindMemory(to: UInt8.self).baseAddress {
                            return tinylid_set_vad(lidPtr, vadBase, vadData.count)
                        }
                        return -1
                    }
                    tinylid_set_threads(lidPtr, min(cores, 4))
                    self.lidModel = lidPtr
                }
            }

            let initialLang = self.targetLanguageForNewSession(preferredAutoLang: "en")
            self.recreateSession(for: self.meetingStream, lang: initialLang)
            self.recreateSession(for: self.micStream, lang: initialLang)

            DispatchQueue.main.async {
                self.isReady = true
                self.statusMessage = "Sẵn sàng Offline (EN ★ + VI · \(cores) nhân SIMD)"
            }
        }
    }

    private func targetLanguageForNewSession(preferredAutoLang: String) -> String {
        switch settings.languageMode {
        case .englishOnly: return "en"
        case .vietnameseOnly: return "vi"
        case .autoEnglishPrimary: return preferredAutoLang
        }
    }

    private func recreateSession(for stream: SourceStreamState, lang: String) {
        if let existing = stream.session {
            tinyasr_session_free(existing)
            stream.session = nil
        }
        let modelPtr = (lang == "vi") ? viModels : enModels
        guard let m = modelPtr else { return }

        var errBuf = [CChar](repeating: 0, count: 256)
        // beam = 0 uses tinyasr's default beam=4 full-context second pass for highest accuracy
        if let s = tinyasr_session_new(m, lang, nil, 0, 0, &errBuf, errBuf.count) {
            stream.session = s
            stream.activeLang = lang
            let kw = settings.contextKeywords.trimmingCharacters(in: .whitespacesAndNewlines)
            if !kw.isEmpty {
                tinyasr_session_set_context(s, kw, kw, nil, 1.6)
            }
        }
    }

    private func applyLanguageModeChange(_ mode: LanguageMode) {
        guard isReady else { return }
        for stream in [meetingStream, micStream] {
            flushAndCommitPending(stream: stream)
            let newLang: String
            switch mode {
            case .englishOnly: newLang = "en"
            case .vietnameseOnly: newLang = "vi"
            case .autoEnglishPrimary: newLang = "en"
            }
            stream.utterancePCM.removeAll(keepingCapacity: true)
            stream.samplesSinceLastLIDCheck = 0
            stream.lidLockedForCurrentUtterance = false
            recreateSession(for: stream, lang: newLang)
            publishLiveState(for: stream)
        }
    }

    private func applyContextKeywords(_ keywords: String) {
        let kw = keywords.trimmingCharacters(in: .whitespacesAndNewlines)
        for stream in [meetingStream, micStream] {
            guard let s = stream.session else { continue }
            if kw.isEmpty {
                tinyasr_session_set_context(s, nil, nil, nil, 0)
            } else {
                tinyasr_session_set_context(s, kw, kw, nil, 1.6)
            }
        }
    }

    /// Push mono 16 kHz Float32 PCM samples in [-1, 1] for a given source.
    func pushAudio(_ samples: [Float], source: AudioSourceKind) {
        guard !samples.isEmpty else { return }
        queue.async { [weak self] in
            guard let self = self, self.isReady else { return }
            let stream = (source == .meeting) ? self.meetingStream : self.micStream
            self.processSamples(samples, stream: stream)
        }
    }

    func flushSource(_ source: AudioSourceKind) {
        queue.async { [weak self] in
            guard let self = self, self.isReady else { return }
            let stream = (source == .meeting) ? self.meetingStream : self.micStream
            self.flushAndCommitPending(stream: stream)
            stream.utterancePCM.removeAll(keepingCapacity: true)
            stream.lidRollingPCM.removeAll(keepingCapacity: true)
            stream.recentCommittedPCM.removeAll(keepingCapacity: true)
            stream.recentCommittedEntryID = nil
            self.recreateSession(for: stream, lang: self.targetLanguageForNewSession(preferredAutoLang: "en"))
            self.publishLiveState(for: stream)
        }
    }

    func flushAllStreams() {
        queue.async { [weak self] in
            guard let self = self, self.isReady else { return }
            for stream in [self.meetingStream, self.micStream] {
                self.flushAndCommitPending(stream: stream)
                self.recreateSession(for: stream, lang: self.targetLanguageForNewSession(preferredAutoLang: "en"))
                self.publishLiveState(for: stream)
            }
        }
    }

    func clearTranscript() {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.meetingStream.openText = ""
            self.meetingStream.tailText = ""
            self.meetingStream.lastCommittedSnippet = ""
            self.meetingStream.utterancePCM.removeAll(keepingCapacity: true)

            self.micStream.openText = ""
            self.micStream.tailText = ""
            self.micStream.lastCommittedSnippet = ""
            self.micStream.utterancePCM.removeAll(keepingCapacity: true)

            DispatchQueue.main.async {
                self.transcriptEntries.removeAll()
                self.meetingLiveLine = nil
                self.micLiveLine = nil
            }
        }
    }

    private func processSamples(_ samples: [Float], stream: SourceStreamState) {
        if stream.session == nil {
            recreateSession(for: stream, lang: targetLanguageForNewSession(preferredAutoLang: "en"))
        }
        guard let session = stream.session else { return }

        // Compute simple RMS to track prolonged silence for resetting auto-language back to primary English
        var sumSq: Float = 0
        for x in samples { sumSq += x * x }
        let rms = sqrt(sumSq / Float(samples.count))
        if rms < 0.006 {
            stream.silenceSamplesCount += samples.count
        } else {
            stream.silenceSamplesCount = 0
        }

        // In AUTO (EN★) mode, after > 3.5s of silence with no open partial text, revert back to English primary
        if settings.languageMode == .autoEnglishPrimary,
           stream.silenceSamplesCount > 56_000,
           stream.openText.isEmpty && stream.tailText.isEmpty {
            stream.utterancePCM.removeAll(keepingCapacity: true)
            stream.lidRollingPCM.removeAll(keepingCapacity: true)
            stream.recentCommittedPCM.removeAll(keepingCapacity: true)
            stream.recentCommittedEntryID = nil
            stream.samplesSinceLastLIDCheck = 0
            stream.lidLockedForCurrentUtterance = false
            if stream.activeLang != "en" {
                recreateSession(for: stream, lang: "en")
            }
        }

        // Buffer audio for language ID & hot-replay
        if settings.languageMode == .autoEnglishPrimary {
            if !stream.utterancePCM.isEmpty || !stream.lidRollingPCM.isEmpty || rms >= 0.004 {
                stream.utterancePCM.append(contentsOf: samples)
                if stream.utterancePCM.count > 400_000 {
                    stream.utterancePCM.removeFirst(stream.utterancePCM.count - 400_000)
                }
                stream.lidRollingPCM.append(contentsOf: samples)
                if stream.lidRollingPCM.count > 96_000 {
                    stream.lidRollingPCM.removeFirst(stream.lidRollingPCM.count - 96_000)
                }
                stream.samplesSinceLastLIDCheck += samples.count
            }
        }

        // Push audio chunk to active tinyasr session
        let jsonPtr: UnsafePointer<CChar>? = samples.withUnsafeBufferPointer { buf in
            tinyasr_session_push(session, buf.baseAddress, buf.count)
        }
        let committedID = handleEventsJSON(jsonPtr, stream: stream)

        if let cid = committedID {
            // Save short greeting clause (< 2.6s) so if the speaker continues and LID flips language 0.8s later,
            // we retroactively re-decode that greeting clause in the right language too!
            if stream.utterancePCM.count <= 42_000 {
                stream.recentCommittedPCM = stream.utterancePCM
                stream.recentCommittedEntryID = cid
                stream.recentCommittedAt = Date()
            } else {
                stream.recentCommittedPCM.removeAll(keepingCapacity: true)
                stream.recentCommittedEntryID = nil
            }
            stream.utterancePCM.removeAll(keepingCapacity: true)
            stream.lidLockedForCurrentUtterance = false
        }

        if settings.languageMode == .autoEnglishPrimary {
            maybeAutoSwitchLanguage(stream: stream)
        }

        publishLiveState(for: stream)
    }

    /// Checks tinylid on the rolling speech window and hot-swaps EN <-> VI with audio replay if needed.
    private func maybeAutoSwitchLanguage(stream: SourceStreamState) {
        guard let lid = lidModel, !stream.lidLockedForCurrentUtterance else { return }
        // Wait until at least 1.5s of rolling audio buffered, and check every ~0.9s
        guard stream.lidRollingPCM.count >= 24_000, stream.samplesSinceLastLIDCheck >= 14_400 else { return }
        stream.samplesSinceLastLIDCheck = 0

        var langOut = [CChar](repeating: 0, count: 32)
        var prob: Float = 0
        // Note: tinylid_detect internally filters with Silero VAD (`Model::speech`) before running Whisper LID
        let rc: Int32 = stream.lidRollingPCM.withUnsafeBufferPointer { buf in
            tinylid_detect(lid, buf.baseAddress, buf.count, "en,vi", &langOut, langOut.count, &prob)
        }
        guard rc == 1 else { return }
        let detected = String(cString: langOut).lowercased()

        // Hysteresis biased toward English (meetings are primarily English), avoiding rapid ping-pong on short 1s fragments:
        // - Switch EN -> VI when tinylid is confident it's Vietnamese (prob >= 0.64)
        // - Switch VI -> EN when at least 2.0s of rolling speech is confidently English (prob >= 0.62);
        //   note that >3.5s of silence also resets VI -> EN automatically.
        let shouldSwitchToVI = (stream.activeLang == "en" && detected == "vi" && prob >= 0.64)
        let shouldSwitchToEN = (stream.activeLang == "vi" && detected == "en" && prob >= 0.62 && stream.lidRollingPCM.count >= 32_000)

        if shouldSwitchToVI || shouldSwitchToEN {
            let targetLang = shouldSwitchToVI ? "vi" : "en"
            recreateSession(for: stream, lang: targetLang)
            stream.openText = ""
            stream.tailText = ""

            // Check if a short greeting clause committed < 2.2s ago in the wrong language; if so, remove & replay it too!
            var replaySamples: [Float] = []
            if let recentID = stream.recentCommittedEntryID,
               Date().timeIntervalSince(stream.recentCommittedAt) < 2.2,
               !stream.recentCommittedPCM.isEmpty {
                replaySamples.append(contentsOf: stream.recentCommittedPCM)
                DispatchQueue.main.async { [weak self] in
                    self?.transcriptEntries.removeAll { $0.id == recentID }
                }
            }
            stream.recentCommittedPCM.removeAll(keepingCapacity: true)
            stream.recentCommittedEntryID = nil
            replaySamples.append(contentsOf: stream.utterancePCM)

            // Keep full replayed speech in both utterancePCM and lidRollingPCM, and cooldown LID checks for ~2s
            stream.utterancePCM = replaySamples
            stream.lidRollingPCM = replaySamples
            stream.samplesSinceLastLIDCheck = -16_000

            if let newSession = stream.session, !replaySamples.isEmpty {
                let chunkSize = 3200
                var offset = 0
                while offset < replaySamples.count {
                    let end = min(offset + chunkSize, replaySamples.count)
                    replaySamples.withUnsafeBufferPointer { fullBuf in
                        if let base = fullBuf.baseAddress {
                            let ptr = tinyasr_session_push(newSession, base.advanced(by: offset), end - offset)
                            _ = handleEventsJSON(ptr, stream: stream)
                        }
                    }
                    offset = end
                }
            }
            if prob >= 0.80 {
                stream.lidLockedForCurrentUtterance = true
            }
        } else if (detected == stream.activeLang && prob >= 0.85 && stream.utterancePCM.count >= 36_000) {
            stream.lidLockedForCurrentUtterance = true
        }
    }

    private func flushAndCommitPending(stream: SourceStreamState) {
        guard let s = stream.session else { return }
        let ptr = tinyasr_session_finish(s)
        _ = handleEventsJSON(ptr, stream: stream)
        stream.openText = ""
        stream.tailText = ""
    }

    /// Parses events JSON from tinyasr_session_push / finish. Returns the last committed entry UUID if a commit occurred.
    @discardableResult
    private func handleEventsJSON(_ cStr: UnsafePointer<CChar>?, stream: SourceStreamState) -> UUID? {
        guard let cStr = cStr else { return nil }
        let jsonStr = String(cString: cStr)
        guard jsonStr.count > 2, let data = jsonStr.data(using: .utf8),
              let events = try? jsonDecoder.decode([ASREventJSON].self, from: data),
              !events.isEmpty else {
            return nil
        }

        var lastCommittedID: UUID? = nil
        for ev in events {
            switch ev.type {
            case "commit":
                if let ws = ev.words {
                    let text = renderWords(ws)
                    if !text.isEmpty {
                        stream.lastCommittedSnippet = text
                        stream.openText = ""
                        stream.tailText = ""
                        stream.lastActivityTime = Date()
                        lastCommittedID = appendCommittedEntry(source: stream.source, lang: stream.activeLang, text: text)
                    }
                }
            case "partial":
                let openStr = renderWords(ev.open ?? [])
                let tailStr = renderWords(ev.tail ?? [])
                if openStr != stream.openText || tailStr != stream.tailText {
                    stream.openText = openStr
                    stream.tailText = tailStr
                    if !openStr.isEmpty || !tailStr.isEmpty {
                        stream.lastActivityTime = Date()
                    }
                }
            default:
                break
            }
        }
        return lastCommittedID
    }

    @discardableResult
    private func appendCommittedEntry(source: AudioSourceKind, lang: String, text: String) -> UUID {
        let entry = TranscriptEntry(source: source, language: lang, text: text)
        let entryID = entry.id
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if let lastIdx = self.transcriptEntries.indices.last {
                let last = self.transcriptEntries[lastIdx]
                let gap = entry.timestamp.timeIntervalSince(last.timestamp)
                let endsSentence = last.text.hasSuffix(".") || last.text.hasSuffix("?") || last.text.hasSuffix("!")
                if last.source == source && last.language == lang && gap < 2.2 && !endsSentence && last.text.count < 140 {
                    self.transcriptEntries[lastIdx].text = last.text + " " + text
                    self.autoSaveIfEnabled()
                    return
                }
            }
            self.transcriptEntries.append(entry)
            self.autoSaveIfEnabled()
        }
        return entryID
    }

    private func publishLiveState(for stream: SourceStreamState) {
        let hasLivePartial = !stream.openText.isEmpty || !stream.tailText.isEmpty
        let item: LiveLineItem?
        if hasLivePartial {
            item = LiveLineItem(
                id: "live-\(stream.source.rawValue)",
                source: stream.source,
                language: stream.activeLang,
                committedText: "",
                partialOpen: stream.openText,
                partialTail: stream.tailText,
                isLive: true,
                updatedAt: stream.lastActivityTime
            )
        } else {
            item = nil
        }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if stream.source == .meeting {
                if self.meetingLiveLine != item { self.meetingLiveLine = item }
            } else {
                if self.micLiveLine != item { self.micLiveLine = item }
            }
        }
    }

    // MARK: - Export & Auto-Save

    func formattedMarkdownTranscript() -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var lines: [String] = [
            "# Biên bản cuộc họp (TinyCaption Offline)",
            "- Thời gian bắt đầu: \(df.string(from: sessionStartDate))",
            "- Chế độ ngôn ngữ: \(settings.languageMode.menuTitle)",
            ""
        ]
        for entry in transcriptEntries {
            let langTag = entry.language.uppercased()
            lines.append("- **[\(entry.timeString)] [\(entry.source.badgeTitle) · \(langTag)]** \(entry.text)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    func formattedPlainTextTranscript() -> String {
        transcriptEntries.map { entry in
            "[\(entry.timeString)] [\(entry.source.badgeTitle) | \(entry.language.uppercased())] \(entry.text)"
        }.joined(separator: "\n")
    }

    private func autoSaveIfEnabled() {
        guard settings.autoSaveTranscript, !transcriptEntries.isEmpty else { return }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents")
        let folder = docs.appendingPathComponent("TinyCaption", isDirectory: true)
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd_HH-mm"
        let fileURL = folder.appendingPathComponent("Meeting_\(df.string(from: sessionStartDate)).md")
        let md = formattedMarkdownTranscript()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try md.write(to: fileURL, atomically: true, encoding: .utf8)
                DispatchQueue.main.async {
                    self?.autoSavedFilePath = fileURL.path
                }
            } catch {
                // Non-fatal if Documents folder restricted
            }
        }
    }
}
