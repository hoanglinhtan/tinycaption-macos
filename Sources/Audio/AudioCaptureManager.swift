import Foundation
import AVFoundation
import ScreenCaptureKit
import CoreMedia
import CoreGraphics
import Combine

final class AudioCaptureManager: NSObject, ObservableObject {
    @Published private(set) var meetingAudioActive: Bool = false
    @Published private(set) var micAudioActive: Bool = false
    @Published private(set) var meetingLevel: Float = 0.0
    @Published private(set) var micLevel: Float = 0.0
    @Published private(set) var warningMessage: String? = nil
    @Published private(set) var isRunningDemo: Bool = false

    private let settings: AppSettings
    private let asrEngine: BilingualASREngine
    private var cancellables = Set<AnyCancellable>()

    // ScreenCaptureKit state (System / Meeting audio)
    private var scStream: SCStream? = nil
    private var isStartingSystemAudio: Bool = false
    private let scAudioQueue = DispatchQueue(label: "com.tinycaption.audio.sck", qos: .userInteractive)

    // AVAudioEngine state (Microphone audio)
    private var avEngine: AVAudioEngine? = nil
    private var micConverter: AVAudioConverter? = nil
    private let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    private var hasStartedCapture = false

    init(settings: AppSettings, asrEngine: BilingualASREngine) {
        self.settings = settings
        self.asrEngine = asrEngine
        super.init()
        bindSettings()
    }

    private func bindSettings() {
        Publishers.CombineLatest3(
            settings.$isListening,
            settings.$captureMeetingAudio,
            settings.$captureMicAudio
        )
        .dropFirst()
        .debounce(for: .milliseconds(120), scheduler: RunLoop.main)
        .sink { [weak self] listening, wantMeeting, wantMic in
            guard let self = self, self.hasStartedCapture else { return }
            self.syncCaptureState(listening: listening, wantMeeting: wantMeeting, wantMic: wantMic)
        }
        .store(in: &cancellables)
    }

    func startInitialCapture() {
        hasStartedCapture = true
        syncCaptureState(
            listening: settings.isListening,
            wantMeeting: settings.captureMeetingAudio,
            wantMic: settings.captureMicAudio
        )
    }

    func stopAll() {
        stopSystemAudio()
        stopMicAudio()
        asrEngine.flushAllStreams()
    }

    private func syncCaptureState(listening: Bool, wantMeeting: Bool, wantMic: Bool) {
        warningMessage = nil
        if listening && wantMeeting {
            if !meetingAudioActive { startSystemAudio() }
        } else {
            if meetingAudioActive || scStream != nil { stopSystemAudio() }
            asrEngine.flushSource(.meeting)
        }

        if listening && wantMic {
            if !micAudioActive { startMicAudio() }
        } else {
            if micAudioActive || avEngine != nil { stopMicAudio() }
            asrEngine.flushSource(.mic)
        }

        if !listening {
            asrEngine.flushAllStreams()
        }
    }

    // MARK: - System Audio (ScreenCaptureKit)

    func requestScreenAudioPermissionAndRetry() {
        _ = CGRequestScreenCaptureAccess()
        startSystemAudio(allowPrompt: true)
    }

    private func startSystemAudio(allowPrompt: Bool = false) {
        guard scStream == nil, !isStartingSystemAudio else { return }

        // Silent preflight check so we never spam macOS TCC dialogs on launch if permission isn't active yet
        if !allowPrompt && !CGPreflightScreenCaptureAccess() {
            meetingAudioActive = false
            warningMessage = "Chưa có quyền Screen Recording cho phiên bản hiện tại. Bấm \"Cấp quyền\" (hoặc tắt rồi bật lại công tắc TinyCaption trong Privacy & Security → Screen Recording, sau đó mở lại app)."
            return
        }

        isStartingSystemAudio = true
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { [weak self] content, error in
            guard let self = self else { return }
            if let error = error {
                DispatchQueue.main.async {
                    self.isStartingSystemAudio = false
                    self.meetingAudioActive = false
                    self.warningMessage = "Cần bật quyền Screen Recording cho TinyCaption trong System Settings → Privacy & Security (nếu đã bật từ bản cũ, hãy tắt đi bật lại 1 lần rồi mở lại app). (\(error.localizedDescription))"
                }
                return
            }
            guard let display = content?.displays.first else {
                DispatchQueue.main.async {
                    self.isStartingSystemAudio = false
                    self.meetingAudioActive = false
                    self.warningMessage = "Không tìm thấy màn hình để bắt âm thanh hệ thống."
                }
                return
            }

            let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
            let cfg = SCStreamConfiguration()
            // Minimal 2x2 @ 1fps dummy video config required by macOS 13 ScreenCaptureKit so CPU usage stays ~0%
            cfg.width = 2
            cfg.height = 2
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            cfg.showsCursor = false
            cfg.capturesAudio = true
            cfg.sampleRate = 16_000
            cfg.channelCount = 1
            cfg.excludesCurrentProcessAudio = true

            let stream = SCStream(filter: filter, configuration: cfg, delegate: self)
            do {
                try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: self.scAudioQueue)
                // Add dummy screen output handler so macOS 13 doesn't log dropped-frame warnings
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.scAudioQueue)
            } catch {
                DispatchQueue.main.async {
                    self.isStartingSystemAudio = false
                    self.warningMessage = "Lỗi khởi tạo luồng âm thanh hệ thống: \(error.localizedDescription)"
                }
                return
            }

            self.scStream = stream
            stream.startCapture { [weak self] startErr in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.isStartingSystemAudio = false
                    if let startErr = startErr {
                        self.scStream = nil
                        self.meetingAudioActive = false
                        self.warningMessage = "Chưa có quyền bắt âm thanh hệ thống (Screen Recording): \(startErr.localizedDescription)"
                    } else {
                        self.meetingAudioActive = true
                        self.warningMessage = nil
                    }
                }
            }
        }
    }

    private func stopSystemAudio() {
        isStartingSystemAudio = false
        guard let stream = scStream else {
            meetingAudioActive = false
            meetingLevel = 0
            return
        }
        scStream = nil
        meetingAudioActive = false
        meetingLevel = 0
        stream.stopCapture { _ in }
    }

    // MARK: - Microphone Audio (AVAudioEngine)

    private func startMicAudio() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            configureAndStartAVEngine()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted {
                        self?.configureAndStartAVEngine()
                    } else {
                        self?.micAudioActive = false
                        self?.warningMessage = "Chưa cấp quyền Microphone cho TinyCaption."
                    }
                }
            }
        case .denied, .restricted:
            micAudioActive = false
            warningMessage = "Quyền Microphone đang bị tắt trong System Settings → Privacy & Security → Microphone."
        @unknown default:
            break
        }
    }

    private func configureAndStartAVEngine() {
        stopMicAudio()
        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let hwFormat = inputNode.outputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0 && hwFormat.channelCount > 0 else {
            warningMessage = "Không tìm thấy thiết bị Microphone đầu vào."
            return
        }
        guard let converter = AVAudioConverter(from: hwFormat, to: targetFormat) else {
            warningMessage = "Không thể chuyển đổi định dạng âm thanh Microphone."
            return
        }
        self.micConverter = converter

        inputNode.installTap(onBus: 0, bufferSize: 2048, format: hwFormat) { [weak self] buffer, _ in
            self?.handleMicPCMBuffer(buffer, converter: converter)
        }

        do {
            try engine.start()
            self.avEngine = engine
            self.micAudioActive = true
        } catch {
            inputNode.removeTap(onBus: 0)
            self.micAudioActive = false
            self.warningMessage = "Không thể khởi động Microphone: \(error.localizedDescription)"
        }
    }

    private func stopMicAudio() {
        if let engine = avEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        avEngine = nil
        micConverter = nil
        micAudioActive = false
        micLevel = 0
    }

    private func handleMicPCMBuffer(_ buffer: AVAudioPCMBuffer, converter: AVAudioConverter) {
        guard !isRunningDemo else { return }
        let ratio = 16_000.0 / buffer.format.sampleRate
        let outCapacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio) + 32)
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else { return }

        var provided = false
        var convError: NSError? = nil
        let status = converter.convert(to: outBuffer, error: &convError) { _, outStatus in
            if provided {
                outStatus.pointee = .noDataNow
                return nil
            }
            provided = true
            outStatus.pointee = .haveData
            return buffer
        }

        guard status != .error, outBuffer.frameLength > 0,
              let chan = outBuffer.floatChannelData?[0] else { return }

        let count = Int(outBuffer.frameLength)
        let samples = Array(UnsafeBufferPointer(start: chan, count: count))
        updateLevel(samples: samples, isMeeting: false)
        asrEngine.pushAudio(samples, source: .mic)
    }

    // MARK: - CMSampleBuffer Extraction (ScreenCaptureKit)

    private func extractMono16kSamples(from sampleBuffer: CMSampleBuffer) -> [Float]? {
        guard CMSampleBufferDataIsReady(sampleBuffer) else { return nil }
        let numSamples = CMSampleBufferGetNumSamples(sampleBuffer)
        guard numSamples > 0,
              let fmtDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(fmtDesc) else {
            return nil
        }
        let asbd = asbdPtr.pointee
        let channels = max(Int(asbd.mChannelsPerFrame), 1)
        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        let bitsPerChannel = Int(asbd.mBitsPerChannel)

        var blockBuffer: CMBlockBuffer? = nil
        let ablSize = MemoryLayout<AudioBufferList>.size + max(0, channels - 1) * MemoryLayout<AudioBuffer>.size
        let rawABL = UnsafeMutableRawPointer.allocate(byteCount: ablSize, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawABL.deallocate() }
        let ablPtr = rawABL.bindMemory(to: AudioBufferList.self, capacity: 1)

        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: ablPtr,
            bufferListSize: ablSize,
            blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return nil }

        let buffers = UnsafeMutableAudioBufferListPointer(ablPtr)
        guard !buffers.isEmpty, let firstData = buffers[0].mData else { return nil }

        var mono = [Float](repeating: 0, count: numSamples)

        if isFloat && bitsPerChannel == 32 {
            if isNonInterleaved || channels == 1 {
                let usedChannels = min(channels, buffers.count)
                for ch in 0..<usedChannels {
                    guard let ptr = buffers[ch].mData?.assumingMemoryBound(to: Float.self) else { continue }
                    for i in 0..<numSamples {
                        mono[i] += ptr[i]
                    }
                }
                if usedChannels > 1 {
                    let scale = 1.0 / Float(usedChannels)
                    for i in 0..<numSamples { mono[i] *= scale }
                }
            } else {
                let ptr = firstData.assumingMemoryBound(to: Float.self)
                let scale = 1.0 / Float(channels)
                for i in 0..<numSamples {
                    var sum: Float = 0
                    let base = i * channels
                    for ch in 0..<channels { sum += ptr[base + ch] }
                    mono[i] = sum * scale
                }
            }
        } else if !isFloat && bitsPerChannel == 16 {
            let norm: Float = 1.0 / 32768.0
            if isNonInterleaved || channels == 1 {
                let ptr = firstData.assumingMemoryBound(to: Int16.self)
                for i in 0..<numSamples { mono[i] = Float(ptr[i]) * norm }
            } else {
                let ptr = firstData.assumingMemoryBound(to: Int16.self)
                let scale = norm / Float(channels)
                for i in 0..<numSamples {
                    var sum: Float = 0
                    let base = i * channels
                    for ch in 0..<channels { sum += Float(ptr[base + ch]) }
                    mono[i] = sum * scale
                }
            }
        } else {
            return nil
        }

        // Resample linearly if OS delivered a rate other than 16 kHz (e.g., 48 kHz)
        let sr = asbd.mSampleRate
        if abs(sr - 16_000.0) < 1.0 || sr <= 0 {
            return mono
        }
        let ratio = sr / 16_000.0
        let outCount = max(1, Int(Double(numSamples) / ratio))
        var resampled = [Float](repeating: 0, count: outCount)
        for i in 0..<outCount {
            let pos = Double(i) * ratio
            let idx = min(Int(pos), numSamples - 1)
            let nextIdx = min(idx + 1, numSamples - 1)
            let frac = Float(pos - Double(idx))
            resampled[i] = mono[idx] * (1.0 - frac) + mono[nextIdx] * frac
        }
        return resampled
    }

    private func updateLevel(samples: [Float], isMeeting: Bool) {
        guard !samples.isEmpty else { return }
        var sumSq: Float = 0
        for s in samples { sumSq += s * s }
        let rms = sqrt(sumSq / Float(samples.count))
        let normalized = min(max(rms * 8.5, 0.0), 1.0)
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if isMeeting {
                self.meetingLevel = self.meetingLevel * 0.55 + normalized * 0.45
            } else {
                self.micLevel = self.micLevel * 0.55 + normalized * 0.45
            }
        }
    }

    // MARK: - Offline Bilingual Self-Test (Simulates Meeting EN + Mic VI)

    func runBilingualDemoTest() {
        guard !isRunningDemo, asrEngine.isReady else { return }
        isRunningDemo = true

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer {
                DispatchQueue.main.async {
                    self?.isRunningDemo = false
                    self?.meetingLevel = 0
                    self?.micLevel = 0
                }
            }
            guard let self = self else { return }

            let clips: [(voice: String, text: String, source: AudioSourceKind)] = [
                ("Samantha", "Good afternoon everyone. Let's review the release timeline and deployment checklist for this week.", .meeting),
                ("Linh", "Cảm ơn mọi người. Phần giao diện phụ đề trực tiếp trên máy Mac đã hoàn thành và chạy hoàn toàn ngoại tuyến.", .mic),
                ("Samantha", "That sounds awesome. Let's ship the release build right after this meeting.", .meeting)
            ]

            for clip in clips {
                if let samples = Self.synthesize16kMonoPCM(voice: clip.voice, text: clip.text) {
                    let chunk = 1600 // 100ms chunks at 16 kHz for realistic live streaming visual effect
                    var idx = 0
                    while idx < samples.count {
                        let end = min(idx + chunk, samples.count)
                        let slice = Array(samples[idx..<end])
                        self.updateLevel(samples: slice, isMeeting: clip.source == .meeting)
                        self.asrEngine.pushAudio(slice, source: clip.source)
                        idx = end
                        Thread.sleep(forTimeInterval: 0.045)
                    }
                    // Trailing silence (1.7s) so VAD + End-Of-Turn commits cleanly
                    let silence = [Float](repeating: 0, count: 1600)
                    for _ in 0..<17 {
                        self.asrEngine.pushAudio(silence, source: clip.source)
                        Thread.sleep(forTimeInterval: 0.03)
                    }
                }
            }
        }
    }

    private static func synthesize16kMonoPCM(voice: String, text: String) -> [Float]? {
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let id = UUID().uuidString
        let aiffURL = tmpDir.appendingPathComponent("tc_\(id).aiff")
        let wavURL = tmpDir.appendingPathComponent("tc_\(id).wav")
        defer {
            try? FileManager.default.removeItem(at: aiffURL)
            try? FileManager.default.removeItem(at: wavURL)
        }

        let sayProc = Process()
        sayProc.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "en_US.UTF-8"
        env["LANG"] = "en_US.UTF-8"
        sayProc.environment = env
        sayProc.arguments = ["-v", voice, text, "-o", aiffURL.path]
        if (try? sayProc.run()) == nil { return nil }
        sayProc.waitUntilExit()
        guard sayProc.terminationStatus == 0 else { return nil }

        let convProc = Process()
        convProc.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        convProc.arguments = ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", aiffURL.path, wavURL.path]
        if (try? convProc.run()) == nil { return nil }
        convProc.waitUntilExit()
        guard convProc.terminationStatus == 0 else { return nil }

        guard let audioFile = try? AVAudioFile(forReading: wavURL),
              let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let pcmBuf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(audioFile.length) + 256) else {
            return nil
        }
        do {
            try audioFile.read(into: pcmBuf)
        } catch {
            return nil
        }
        guard pcmBuf.frameLength > 0, let chan = pcmBuf.floatChannelData?[0] else { return nil }
        return Array(UnsafeBufferPointer(start: chan, count: Int(pcmBuf.frameLength)))
    }
}

extension AudioCaptureManager: SCStreamDelegate, SCStreamOutput {
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            self?.scStream = nil
            self?.meetingAudioActive = false
            self?.meetingLevel = 0
            self?.warningMessage = "Luồng âm thanh hệ thống đã dừng: \(error.localizedDescription)"
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {
        guard outputType == .audio, !isRunningDemo else { return }
        guard let samples = extractMono16kSamples(from: sampleBuffer), !samples.isEmpty else { return }
        updateLevel(samples: samples, isMeeting: true)
        asrEngine.pushAudio(samples, source: .meeting)
    }
}
