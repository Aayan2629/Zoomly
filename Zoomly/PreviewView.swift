// PreviewView.swift
// ---------------------------------------------------------------------------
// Plays a recording with auto zoom applied live.
//
// How the zoom is drawn: the video sits in a layer, and 60 times a second we ask
// ZoomEngine "what should the camera do now?" and scale + move that layer.
// The video file itself is never changed (exporting a zoomed copy is Stage 2).
// ---------------------------------------------------------------------------

import AVFoundation
import AppKit
import SwiftUI

/// Owns the player and keeps everything in sync with playback time.
@MainActor
final class PlaybackModel: ObservableObject {
    let player: AVPlayer
    let recording: Recording
    let segments: [ZoomSegment]

    @Published var isPlaying = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var videoSize = CGSize(width: 16, height: 10)
    @Published var autoZoom = true { didSet { pushCamera() } }

    /// Set by the video view: receives the camera for every frame.
    var onCamera: ((CameraState) -> Void)?

    private var frameObserver: Any?
    private var endObserver: NSObjectProtocol?

    init(recording: Recording) {
        self.recording = recording
        self.segments = ZoomEngine.segments(for: recording.clicks)
        self.player = AVPlayer(url: recording.videoURL)

        // 60 times a second while playing (and after every seek): update the zoom.
        let interval = CMTime(value: 1, timescale: 60)
        frameObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                let t = time.seconds.isFinite ? time.seconds : 0
                if abs(t - self.currentTime) > 0.05 { self.currentTime = t } // UI text: no need for 60 updates/s
                self.pushCamera(at: t)
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: player.currentItem, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.isPlaying = false }
        }
        Task { await loadInfo() }
    }

    deinit {
        if let frameObserver { player.removeTimeObserver(frameObserver) }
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

    func camera(at t: Double) -> CameraState {
        autoZoom ? ZoomEngine.camera(at: t, segments: segments) : .identity
    }

    func pushCamera(at t: Double? = nil) {
        onCamera?(camera(at: t ?? currentTime))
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

    func seek(to t: Double) {
        currentTime = t
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        pushCamera(at: t)
    }
}

// MARK: - The preview screen

struct PreviewView: View {
    @StateObject private var model: PlaybackModel
    @StateObject private var exporter = Exporter()
    var onClose: () -> Void

    init(recording: Recording, onClose: @escaping () -> Void) {
        _model = StateObject(wrappedValue: PlaybackModel(recording: recording))
        self.onClose = onClose
    }

    var body: some View {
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

            ZoomVideoView(model: model)
                .aspectRatio(model.videoSize, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .shadow(radius: 12, y: 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            controls
        }
        .padding(20)
    }

    // MARK: Export (Stage 2)

    @ViewBuilder
    private var exportControls: some View {
        switch exporter.state {
        case .idle:
            Button {
                model.player.pause()
                model.isPlaying = false
                Task { await exporter.export(model.recording, autoZoom: model.autoZoom) }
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
}

// MARK: - The video layer that gets zoomed

struct ZoomVideoView: NSViewRepresentable {
    @ObservedObject var model: PlaybackModel

    func makeNSView(context: Context) -> ZoomPlayerHostView {
        let view = ZoomPlayerHostView(player: model.player)
        model.onCamera = { [weak view] camera in view?.apply(camera) }
        model.pushCamera()
        return view
    }

    func updateNSView(_ nsView: ZoomPlayerHostView, context: Context) {}
}

final class ZoomPlayerHostView: NSView {
    private let playerLayer = AVPlayerLayer()
    private var camera = CameraState.identity

    init(player: AVPlayer) {
        super.init(frame: .zero)
        // A "layer-hosting" view: we own the layer tree. Its y axis points UP.
        let root = CALayer()
        root.backgroundColor = NSColor.black.cgColor
        root.masksToBounds = true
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
        playerLayer.setAffineTransform(.identity) // frame must be set with no transform on
        playerLayer.frame = bounds
        CATransaction.commit()
        apply(camera)
    }

    func apply(_ camera: CameraState) {
        self.camera = camera
        let s = camera.scale
        let (dx, dy) = ZoomEngine.offset(for: camera, width: bounds.width, height: bounds.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true) // we animate ourselves, frame by frame
        // Scale around the centre, then slide. dy is "+ = down"; this layer's y points up.
        playerLayer.setAffineTransform(CGAffineTransform(translationX: dx, y: -dy).scaledBy(x: s, y: s))
        CATransaction.commit()
    }
}
