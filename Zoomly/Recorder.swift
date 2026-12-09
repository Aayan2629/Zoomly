// Recorder.swift
// ---------------------------------------------------------------------------
// Records the main display to an .mp4 using Apple's ScreenCaptureKit, while the
// ClickTracker notes every click. When you stop, it saves two files side by side:
//
//   ~/Movies/Zoomly/Zoomly 2026-12-09 at 14.05.33.mp4          the video
//   ~/Movies/Zoomly/Zoomly 2026-12-09 at 14.05.33.clicks.json  the clicks
//
// macOS 15+ can write the video file for us (SCRecordingOutput), so there is no
// frame-by-frame encoding code to maintain.
// ---------------------------------------------------------------------------

import AppKit
import Foundation
import QuartzCore
import ScreenCaptureKit

/// A finished recording: where the video is, and the clicks that go with it.
struct Recording: Identifiable, Equatable {
    var id: URL { videoURL }
    var videoURL: URL
    var clicks: [Click]

    var clicksURL: URL { videoURL.deletingPathExtension().appendingPathExtension("clicks.json") }

    /// Loads a recording saved earlier (the clicks file is optional).
    static func load(videoURL: URL) -> Recording {
        let clicksURL = videoURL.deletingPathExtension().appendingPathExtension("clicks.json")
        let clicks = (try? JSONDecoder().decode([Click].self, from: Data(contentsOf: clicksURL))) ?? []
        return Recording(videoURL: videoURL, clicks: clicks)
    }
}

@MainActor
final class Recorder: NSObject, ObservableObject {
    enum State: Equatable {
        case idle
        case starting
        case recording(since: Date)
        case stopping
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var lastRecording: Recording?

    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var outputURL: URL?
    private let clickTracker = ClickTracker()
    private var videoStartClock: Double?   // CACurrentMediaTime() when the file really started
    private var finishContinuation: CheckedContinuation<Void, Never>?

    // MARK: Permissions

    /// True once Screen Recording is allowed. Never shows a prompt.
    nonisolated static var hasScreenPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// Adds Zoomly to Screen Recording in System Settings and asks the person to allow it.
    nonisolated static func requestScreenPermission() { _ = CGRequestScreenCaptureAccess() }

    nonisolated static func openScreenSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Record

    func start() async {
        guard state == .idle || isFailed else { return }
        state = .starting
        do {
            // 1. Which screen? The main display (the one with the menu bar).
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() })
                    ?? content.displays.first else {
                throw RecorderError.noDisplay
            }

            // Leave Zoomly's own windows out of the video.
            let myApp = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
            let filter = SCContentFilter(display: display, excludingApplications: myApp, exceptingWindows: [])

            // 2. Quality: full Retina resolution, 60 fps, with the cursor drawn in.
            let config = SCStreamConfiguration()
            let pixelScale = Double(filter.pointPixelScale)
            config.width = Int(Double(display.width) * pixelScale)
            config.height = Int(Double(display.height) * pixelScale)
            config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
            config.showsCursor = true
            config.queueDepth = 6

            // 3. Where to save.
            let url = try Self.newRecordingURL()
            let recordingConfig = SCRecordingOutputConfiguration()
            recordingConfig.outputURL = url
            recordingConfig.outputFileType = .mp4
            recordingConfig.videoCodecType = .h264

            let output = SCRecordingOutput(configuration: recordingConfig, delegate: self)
            let stream = SCStream(filter: filter, configuration: config, delegate: self)
            try stream.addRecordingOutput(output)

            // 4. Start listening for clicks first, then start the video.
            //    (Clicks before the video starts are dropped later, so nothing is missed.)
            _ = clickTracker.start()
            videoStartClock = nil
            try await stream.startCapture()

            self.stream = stream
            self.output = output
            self.outputURL = url
            state = .recording(since: Date())
        } catch {
            clickTracker.stop()
            state = .failed(Self.describe(error))
        }
    }

    func stop() async {
        guard case .recording = state, let stream else { return }
        state = .stopping
        clickTracker.stop()

        // Stopping the stream makes SCRecordingOutput finish and close the file.
        // We wait for its "did finish" callback before reading the file.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            finishContinuation = continuation
            Task {
                try? await stream.stopCapture()
                // Safety net: never wait forever if the "finished" callback goes missing.
                try? await Task.sleep(for: .seconds(3))
                self.resumeFinish()
            }
        }

        guard let url = outputURL else { state = .idle; return }
        // If the start callback never came, fall back to "the first click is at its own time".
        let start = videoStartClock ?? clickTracker.rawClicks.first?.time ?? CACurrentMediaTime()
        let recording = Recording(videoURL: url, clicks: clickTracker.clicks(sinceVideoStart: start))
        try? JSONEncoder().encode(recording.clicks).write(to: recording.clicksURL)

        self.stream = nil
        self.output = nil
        self.outputURL = nil
        lastRecording = recording
        state = .idle
    }

    // MARK: Helpers

    private var isFailed: Bool { if case .failed = state { return true } else { return false } }

    private func resumeFinish() {
        finishContinuation?.resume()
        finishContinuation = nil
    }

    /// ~/Movies/Zoomly/Zoomly 2026-12-09 at 14.05.33.mp4
    nonisolated static func newRecordingURL() throws -> URL {
        let folder = recordingsFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return folder.appendingPathComponent("Zoomly \(formatter.string(from: Date())).mp4")
    }

    /// The REAL ~/Movies/Zoomly. Inside the App Sandbox, NSHomeDirectory() points at the
    /// app's private container, so we look up the person's actual home folder instead.
    /// The "assets.movies.read-write" entitlement is what allows writing there.
    nonisolated static var recordingsFolder: URL {
        let home: String
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            home = String(cString: dir)
        } else {
            home = NSHomeDirectory()
        }
        return URL(fileURLWithPath: home).appendingPathComponent("Movies/Zoomly", isDirectory: true)
    }

    nonisolated static func describe(_ error: Error) -> String {
        if !hasScreenPermission {
            return "Zoomly needs Screen Recording permission. Switch it on in System Settings, then try again."
        }
        return error.localizedDescription
    }

    enum RecorderError: LocalizedError {
        case noDisplay
        var errorDescription: String? { "No screen was found to record." }
    }
}

// MARK: - ScreenCaptureKit callbacks (they arrive on a background thread)

extension Recorder: SCRecordingOutputDelegate, SCStreamDelegate {
    nonisolated func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        let now = CACurrentMediaTime() // grab the time first, before hopping threads
        Task { @MainActor in self.videoStartClock = now }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in self.resumeFinish() }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        Task { @MainActor in
            self.resumeFinish()
            self.clickTracker.stop()
            self.state = .failed(Self.describe(error))
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            self.resumeFinish()
            if case .recording = self.state { self.state = .failed(Self.describe(error)) }
        }
    }
}
