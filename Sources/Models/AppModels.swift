import Foundation
import AppKit
import Combine

enum AudioSourceKind: String, CaseIterable, Codable, Identifiable {
    case meeting = "meeting"
    case mic = "mic"

    var id: String { rawValue }

    var badgeTitle: String {
        switch self {
        case .meeting: return "Họp"
        case .mic: return "Tôi"
        }
    }

    var fullTitle: String {
        switch self {
        case .meeting: return "Âm thanh cuộc họp (System)"
        case .mic: return "Microphone của tôi"
        }
    }
}

enum LanguageMode: String, CaseIterable, Codable, Identifiable {
    case autoEnglishPrimary = "auto_en"
    case englishOnly = "en"
    case vietnameseOnly = "vi"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .autoEnglishPrimary: return "AUTO (EN★)"
        case .englishOnly: return "EN"
        case .vietnameseOnly: return "VI"
        }
    }

    var menuTitle: String {
        switch self {
        case .autoEnglishPrimary: return "Tự động Anh / Việt (Ưu tiên Tiếng Anh)"
        case .englishOnly: return "Chỉ Tiếng Anh (English)"
        case .vietnameseOnly: return "Chỉ Tiếng Việt (+ từ chèn Tiếng Anh)"
        }
    }
}

enum CaptionPositionPreset: String, CaseIterable, Codable, Identifiable {
    case topCenter = "top_center"
    case bottomCenter = "bottom_center"
    case topLeft = "top_left"
    case topRight = "top_right"
    case bottomLeft = "bottom_left"
    case bottomRight = "bottom_right"
    case custom = "custom"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .topCenter: return "⬆ Trên giữa (Gần Camera)"
        case .bottomCenter: return "⬇ Dưới giữa (Phụ đề chuẩn)"
        case .topLeft: return "↖ Góc trên trái"
        case .topRight: return "↗ Góc trên phải"
        case .bottomLeft: return "↙ Góc dưới trái"
        case .bottomRight: return "↘ Góc dưới phải"
        case .custom: return "✥ Vị trí tự kéo"
        }
    }

    static var selectablePresets: [CaptionPositionPreset] {
        [.topCenter, .bottomCenter, .topLeft, .topRight, .bottomLeft, .bottomRight]
    }
}

struct TranscriptEntry: Identifiable, Codable, Equatable {
    let id: UUID
    let timestamp: Date
    let source: AudioSourceKind
    let language: String
    var text: String

    init(id: UUID = UUID(), timestamp: Date = Date(), source: AudioSourceKind, language: String, text: String) {
        self.id = id
        self.timestamp = timestamp
        self.source = source
        self.language = language
        self.text = text
    }

    var timeString: String {
        Self.timeFormatter.string(from: timestamp)
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()
}

struct LiveLineItem: Identifiable, Equatable {
    let id: String
    let source: AudioSourceKind
    let language: String
    let committedText: String
    let partialOpen: String
    let partialTail: String
    let isLive: Bool
    let updatedAt: Date
}

final class AppSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var isListening: Bool = true
    @Published var captureMeetingAudio: Bool {
        didSet { defaults.set(captureMeetingAudio, forKey: "captureMeetingAudio") }
    }
    @Published var captureMicAudio: Bool {
        didSet { defaults.set(captureMicAudio, forKey: "captureMicAudio") }
    }
    @Published var languageMode: LanguageMode {
        didSet { defaults.set(languageMode.rawValue, forKey: "languageMode") }
    }
    @Published var positionPreset: CaptionPositionPreset {
        didSet { defaults.set(positionPreset.rawValue, forKey: "positionPreset") }
    }
    @Published var customX: Double {
        didSet { defaults.set(customX, forKey: "customX") }
    }
    @Published var customY: Double {
        didSet { defaults.set(customY, forKey: "customY") }
    }
    @Published var overlayWidth: Double {
        didSet { defaults.set(overlayWidth, forKey: "overlayWidth") }
    }
    @Published var overlayHeight: Double {
        didSet { defaults.set(overlayHeight, forKey: "overlayHeight") }
    }
    @Published var fontSize: Double {
        didSet { defaults.set(fontSize, forKey: "fontSize") }
    }
    @Published var backgroundOpacity: Double {
        didSet { defaults.set(backgroundOpacity, forKey: "backgroundOpacity") }
    }
    @Published var maxVisibleLines: Int {
        didSet { defaults.set(maxVisibleLines, forKey: "maxVisibleLines") }
    }
    @Published var clickThrough: Bool {
        didSet { defaults.set(clickThrough, forKey: "clickThrough") }
    }
    @Published var autoSaveTranscript: Bool {
        didSet { defaults.set(autoSaveTranscript, forKey: "autoSaveTranscript") }
    }
    @Published var contextKeywords: String {
        didSet { defaults.set(contextKeywords, forKey: "contextKeywords") }
    }

    init() {
        let d = UserDefaults.standard
        self.captureMeetingAudio = d.object(forKey: "captureMeetingAudio") as? Bool ?? true
        self.captureMicAudio = d.object(forKey: "captureMicAudio") as? Bool ?? true
        self.languageMode = LanguageMode(rawValue: d.string(forKey: "languageMode") ?? "") ?? .autoEnglishPrimary
        self.positionPreset = CaptionPositionPreset(rawValue: d.string(forKey: "positionPreset") ?? "") ?? .bottomCenter
        self.customX = d.object(forKey: "customX") as? Double ?? 200
        self.customY = d.object(forKey: "customY") as? Double ?? 100
        self.overlayWidth = min(max(d.object(forKey: "overlayWidth") as? Double ?? 840, 460), 1500)
        var savedHeight = min(max(d.object(forKey: "overlayHeight") as? Double ?? 175, 110), 480)
        if !d.bool(forKey: "layoutFixV2Applied") {
            d.set(true, forKey: "layoutFixV2Applied")
            if savedHeight > 240 {
                savedHeight = 175
                d.set(175.0, forKey: "overlayHeight")
            }
        }
        self.overlayHeight = savedHeight
        self.fontSize = min(max(d.object(forKey: "fontSize") as? Double ?? 20, 13), 36)
        self.backgroundOpacity = min(max(d.object(forKey: "backgroundOpacity") as? Double ?? 0.84, 0.25), 0.98)
        let lines = d.object(forKey: "maxVisibleLines") as? Int ?? 3
        self.maxVisibleLines = min(max(lines, 1), 6)
        self.clickThrough = false // Always boot unlocked so user can interact immediately
        self.autoSaveTranscript = d.object(forKey: "autoSaveTranscript") as? Bool ?? true
        self.contextKeywords = d.string(forKey: "contextKeywords") ?? ""
    }
}
