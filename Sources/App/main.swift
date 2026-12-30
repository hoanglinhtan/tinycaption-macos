import AppKit
import Foundation

// Headless bilingual verification mode (`--headless-verify`) to validate native C/Swift linking
// and AUTO (EN★) -> VI -> EN switching before launching the GUI app.
if CommandLine.arguments.contains("--headless-verify") {
    let settings = AppSettings()
    settings.languageMode = .autoEnglishPrimary
    settings.autoSaveTranscript = false
    let engine = BilingualASREngine(settings: settings)
    let audio = AudioCaptureManager(settings: settings, asrEngine: engine)

    let deadline = Date().addingTimeInterval(15)
    while !engine.isReady && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }
    guard engine.isReady else {
        fputs("ERROR: Engine failed to initialize: \(engine.statusMessage)\n", stderr)
        exit(1)
    }
    print("[VERIFY] Engine initialized: \(engine.statusMessage)")
    audio.runBilingualDemoTest()

    // Wait while demo runs
    RunLoop.current.run(until: Date().addingTimeInterval(0.4))
    let demoDeadline = Date().addingTimeInterval(35)
    while audio.isRunningDemo && Date() < demoDeadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    engine.flushAllStreams()
    RunLoop.current.run(until: Date().addingTimeInterval(0.5))

    print("[VERIFY] Transcript count: \(engine.transcriptEntries.count)")
    for entry in engine.transcriptEntries {
        print("  [\(entry.source.badgeTitle) | \(entry.language.uppercased())] \(entry.text)")
    }
    exit(engine.transcriptEntries.isEmpty ? 2 : 0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
