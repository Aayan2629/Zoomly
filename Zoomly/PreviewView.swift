// PreviewView.swift
// ---------------------------------------------------------------------------
// The editor screen: Style sidebar on the left, the video in the middle,
// playback controls underneath, Export at the top right.
//
// The video plays through the same FrameRenderer recipe the export uses
// (zoom + background + padding + corners + shadow), so the preview is exact.
// ---------------------------------------------------------------------------

import AVFoundation
import AppKit
import SwiftUI

/// Owns the player and keeps the picture in sync with your settings.
@MainActor
final class PlaybackModel: ObservableObject {
    let player: AVPlayer
    let recording: Recording

    @Published var isPlaying = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var videoSize = CGSize(width: 16, height: 10)
    @Published var autoZoom = true { didSet { rebuild() } }
    @Published var style = FrameStyle.load() {
        didSet {
            style.save()       // remembered for your next recording
            rebuild()
        }
    }

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var rebuildTask: Task<Void, Never>?

    init(recording: Recording) {
        self.recording = recording
        self.player = AVPlayer(url: recording.videoURL)

        // Update the time display about 10 times a second while playing.
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 10), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                let t = time.seconds
                self?.currentTime = t.isFinite ? t : 0
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: player.currentItem, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.isPlaying = false }
        }
        Task { await loadInfo() }
        rebuild()
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    private func loadInfo() async {
        let asset = AVURLAsset(url: recording.videoURL)
        if let d = try? await asset.load(.duration) { duration = d.seconds }
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let size = try? await track.load(.naturalSize), size.width > 0 {
            videoSize = size
        }
    }

    /// Rebuilds the per-frame recipe after a setting changes. Waits 80 ms first, so dragging
    /// a slider doesn't rebuild dozens of times a second (only the last value counts).
    func rebuild() {
        rebuildTask?.cancel()
        let (zoom, style) = (autoZoom, self.style)
        rebuildTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled, let self else { return }
            guard let composition = try? await FrameRenderer.videoComposition(
                for: self.recording, autoZoom: zoom, style: style
            ), !Task.isCancelled else { return }
            self.player.currentItem?.videoComposition = composition
            // While paused, nudge the player so the still frame redraws with the new look.
            if !self.isPlaying { self.seek(to: self.currentTime) }
        }
    }

    func togglePlay() {
        if isPlaying {
            player.pause()
        } else {
            if duration > 0, currentTime >= duration - 0.05 { seek(to: 0) }
            player.play()
        }
        isPlaying.toggle()
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func seek(to t: Double) {
        currentTime = t
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }
}

// MARK: - The editor screen

struct PreviewView: View {
    @StateObject private var model: PlaybackModel
    @StateObject private var exporter = Exporter()
    var onClose: () -> Void

    init(recording: Recording, onClose: @escaping () -> Void) {
        _model = StateObject(wrappedValue: PlaybackModel(recording: recording))
        self.onClose = onClose
    }

    var body: some View {
        HStack(spacing: 0) {
            StylePanel(style: $model.style)
                .frame(width: 260)

            Divider()

            VStack(spacing: 14) {
                HStack {
                    Button { onClose() } label: { Label("New recording", systemImage: "chevron.left") }
                    Spacer()
                    Text(model.recording.videoURL.deletingPathExtension().lastPathComponent)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    exportControls
                }

                PlayerView(player: model.player)
                    .aspectRatio(model.videoSize, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                controls
            }
            .padding(20)
        }
    }

    // MARK: Playback controls

    private var controls: some View {
        HStack(spacing: 14) {
            Button { model.togglePlay() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 22)
            }
            .keyboardShortcut(.space, modifiers: [])

            Text(HomeView.clock(model.currentTime)).monospacedDigit()

            Slider(
                value: Binding(get: { model.currentTime }, set: { model.seek(to: $0) }),
                in: 0...max(model.duration, 0.1)
            )

            Text(HomeView.clock(model.duration)).monospacedDigit().foregroundStyle(.secondary)

            Toggle("Auto zoom", isOn: $model.autoZoom)
                .toggleStyle(.switch)

            Text("\(model.recording.clicks.count) clicks")
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    // MARK: Export

    @ViewBuilder
    private var exportControls: some View {
        switch exporter.state {
        case .idle:
            Button {
                model.pause()
                Task { await exporter.export(model.recording, autoZoom: model.autoZoom, style: model.style) }
            } label: { Label("Export MP4", systemImage: "square.and.arrow.up") }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("e")

        case .exporting(let progress):
            HStack(spacing: 10) {
                ProgressView(value: progress)
                    .frame(width: 140)
                Text("\(Int(progress * 100))%")
                    .monospacedDigit()
                    .frame(width: 40, alignment: .trailing)
                Button("Cancel") { exporter.cancel() }
            }

        case .done(let url):
            HStack(spacing: 10) {
                Label("Exported", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } label: { Label("Show in Finder", systemImage: "folder") }
                .buttonStyle(.borderedProminent)
                Button("Export again") { exporter.reset() }
            }

        case .failed(let message):
            HStack(spacing: 10) {
                Text(message)
                    .foregroundStyle(.red)
                    .lineLimit(2)
                    .frame(maxWidth: 260, alignment: .trailing)
                Button("Try again") { exporter.reset() }
            }
        }
    }
}

// MARK: - The video surface

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> PlayerHostView { PlayerHostView(player: player) }
    func updateNSView(_ nsView: PlayerHostView, context: Context) {}
}

final class PlayerHostView: NSView {
    private let playerLayer = AVPlayerLayer()

    init(player: AVPlayer) {
        super.init(frame: .zero)
        let root = CALayer()
        root.backgroundColor = NSColor.black.cgColor
        layer = root
        wantsLayer = true
        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspect
        root.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }
}
