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
import CoreImage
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

    /// Exports `recording` next to the original as "<name> zoomed.mp4".
    /// With `autoZoom` off it exports the plain recording (handy for comparing).
    func export(_ recording: Recording, autoZoom: Bool) async {
        guard !isExporting else { return }
        wasCancelled = false
        state = .exporting(progress: 0)

        let asset = AVURLAsset(url: recording.videoURL)
        let outputURL = Self.outputURL(for: recording.videoURL)
        try? FileManager.default.removeItem(at: outputURL) // replace an older export

        do {
            // The zoom plan is plain data, so it's safe to hand to the background frame worker.
            let segments = autoZoom ? ZoomEngine.segments(for: recording.clicks) : []

            // Called once per video frame, on a background thread.
            let composition = try await AVVideoComposition.videoComposition(
                with: asset,
                applyingCIFiltersWithHandler: { request in
                    let frame = request.sourceImage
                    let extent = frame.extent
                    let t = request.compositionTime.seconds
                    let camera = ZoomEngine.camera(at: t.isFinite ? t : 0, segments: segments)

                    if camera.scale <= 1.0001 {
                        request.finish(with: frame, context: nil) // not zoomed: pass the frame through
                        return
                    }
                    let transform = ZoomEngine.frameTransform(
                        for: camera, width: extent.width, height: extent.height
                    )
                    let zoomed = frame
                        .transformed(by: transform)
                        .cropped(to: extent) // back to the original size
                    request.finish(with: zoomed, context: nil)
                }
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
