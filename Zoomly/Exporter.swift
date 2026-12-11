// Exporter.swift
// ---------------------------------------------------------------------------
// Saves a recording as a new MP4 with the auto zoom baked in, ready to share.
//
// How it works: AVFoundation reads the original video frame by frame. For each
// frame we ask ZoomEngine "what's the camera at this time?", scale and slide the
// frame to match, crop it back to the original size, and the encoder writes it out.
// The original recording is never changed.
// ---------------------------------------------------------------------------

import AVFoundation
import Foundation

@MainActor
final class Exporter: ObservableObject {
    enum State: Equatable {
        case idle
        case exporting(progress: Double)   // 0...1
        case done(URL)
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    private var session: AVAssetExportSession?
    private var progressTask: Task<Void, Never>?
    private var wasCancelled = false

    var isExporting: Bool {
        if case .exporting = state { return true }
        return false
    }

    /// Exports `recording` next to the original as "<name> zoomed.mp4", with the
    /// auto zoom (if on) and the frame style baked in.
    func export(_ recording: Recording, autoZoom: Bool, style: FrameStyle) async {
        guard !isExporting else { return }
        wasCancelled = false
        state = .exporting(progress: 0)

        let asset = AVURLAsset(url: recording.videoURL)
        let outputURL = Self.outputURL(for: recording.videoURL)
        try? FileManager.default.removeItem(at: outputURL) // replace an older export

        do {
            // Same recipe the preview uses: zoom + background, padding, corners and shadow.
            let composition = try await FrameRenderer.videoComposition(
                for: recording, autoZoom: autoZoom, style: style
            )

            guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
                throw ExportError.cannotExport
            }
            session.videoComposition = composition
            self.session = session

            // Report progress while the export runs.
            progressTask = Task { [weak self] in
                for await update in session.states(updateInterval: 0.1) {
                    if case .exporting(let progress) = update {
                        self?.state = .exporting(progress: progress.fractionCompleted)
                    }
                }
            }

            try await session.export(to: outputURL, as: .mp4)
            finish(.done(outputURL))
        } catch {
            // A cancelled export also lands here; that's not a failure, just go back.
            if wasCancelled || error is CancellationError {
                try? FileManager.default.removeItem(at: outputURL) // no half-written file left behind
                finish(.idle)
            } else {
                finish(.failed("Export didn't work: \(error.localizedDescription)"))
            }
        }
    }

    func cancel() {
        wasCancelled = true
        session?.cancelExport()
    }

    func reset() { state = .idle }

    private func finish(_ newState: State) {
        progressTask?.cancel()
        progressTask = nil
        session = nil
        state = newState
    }

    /// "Zoomly 2026-12-09 at 14.05.33.mp4" → "Zoomly 2026-12-09 at 14.05.33 zoomed.mp4"
    nonisolated static func outputURL(for videoURL: URL) -> URL {
        let name = videoURL.deletingPathExtension().lastPathComponent
        return videoURL.deletingLastPathComponent().appendingPathComponent("\(name) zoomed.mp4")
    }

    enum ExportError: LocalizedError {
        case cannotExport
        var errorDescription: String? { "This video can't be exported." }
    }
}
