// FrameRenderer.swift
// ---------------------------------------------------------------------------
// Draws one finished video frame:
//
//   background  →  soft shadow  →  your (zoomed) screen with rounded corners
//
// The SAME code runs for the live preview and for the export, so what you see
// is exactly what you get. It uses Core Image, which runs on the graphics chip.
//
// Coordinates: Core Image puts (0,0) at the BOTTOM-left of the frame, y points up.
// ---------------------------------------------------------------------------

import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins

enum FrameRenderer {

    // MARK: Layout

    /// Where the screen sits inside the frame. The screen is shrunk evenly (so it keeps its
    /// shape) and centred, leaving `padding` worth of space around it.
    static func screenRect(canvas: CGSize, padding: Double) -> CGRect {
        let k = max(0.5, 1 - 2 * min(max(padding, 0), 0.25)) // never smaller than half size
        let w = canvas.width * k
        let h = canvas.height * k
        return CGRect(x: (canvas.width - w) / 2, y: (canvas.height - h) / 2, width: w, height: h)
    }

    // MARK: Background

    /// Builds the background picture once per video (it never changes between frames).
    static func backdropImage(_ backdrop: Backdrop, canvas: CGSize) -> CIImage? {
        let rect = CGRect(origin: .zero, size: canvas)
        switch backdrop {
        case .none:
            return nil

        case .color(let c):
            return CIImage(color: c.ciColor()).cropped(to: rect)

        case .gradient(let id):
            guard let p = Presets.named(id) else { return CIImage(color: .black).cropped(to: rect) }
            // Diagonal blend from top-left to bottom-right…
            let base = CIFilter.smoothLinearGradient()
            base.point0 = CGPoint(x: 0, y: canvas.height)
            base.point1 = CGPoint(x: canvas.width, y: 0)
            base.color0 = p.start.ciColor()
            base.color1 = p.end.ciColor()
            // …plus a soft glow in the upper left, so it doesn't look flat.
            let glow = CIFilter.radialGradient()
            glow.center = CGPoint(x: canvas.width * 0.22, y: canvas.height * 0.85)
            glow.radius0 = 0
            glow.radius1 = Float(canvas.width * 0.65)
            glow.color0 = p.glow.ciColor(alpha: 0.5)
            glow.color1 = p.glow.ciColor(alpha: 0)
            guard let b = base.outputImage, let g = glow.outputImage else { return nil }
            return g.composited(over: b).cropped(to: rect)

        case .image(let name):
            guard let picture = CIImage(contentsOf: BackdropImages.url(for: name)) else {
                return CIImage(color: .black).cropped(to: rect)
            }
            // "Fill": scale up until it covers the whole frame, centred, then trim the overflow.
            let e = picture.extent
            let scale = max(canvas.width / e.width, canvas.height / e.height)
            let moved = picture
                .transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let x = (canvas.width - e.width * scale) / 2
            let y = (canvas.height - e.height * scale) / 2
            return moved.transformed(by: CGAffineTransform(translationX: x, y: y)).cropped(to: rect)
        }
    }

    // MARK: One frame

    /// - frame: the raw video frame
    /// - camera: the auto zoom for this moment
    /// - backdrop: from `backdropImage` (nil = no frame, just the zoomed screen)
    static func compose(frame: CIImage, camera: CameraState, style: FrameStyle, backdrop: CIImage?) -> CIImage {
        let extent = frame.extent
        let canvas = extent.size

        // 1. Zoom the screen (Stage 2).
        var screen = frame
        if camera.scale > 1.0001 {
            screen = frame
                .transformed(by: ZoomEngine.frameTransform(for: camera, width: canvas.width, height: canvas.height))
                .cropped(to: extent)
        }
        guard let backdrop else { return screen }

        // 2. Shrink the screen into its spot inside the frame.
        let rect = screenRect(canvas: canvas, padding: style.padding)
        let k = rect.width / canvas.width
        let placed = screen
            .transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
            .transformed(by: CGAffineTransform(scaleX: k, y: k))
            .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))

        // 3. Round its corners: keep only the pixels inside a rounded rectangle.
        let radius = Float(style.cornerRadius * canvas.width)
        let shape = CIFilter.roundedRectangleGenerator()
        shape.extent = rect
        shape.radius = radius
        shape.color = .white
        let mask = CIFilter.blendWithMask()
        mask.inputImage = placed
        mask.backgroundImage = CIImage.empty()
        mask.maskImage = shape.outputImage
        let rounded = mask.outputImage ?? placed

        // 4. Shadow: a blurred dark copy of the shape, nudged down a little.
        var result = backdrop
        if style.shadow > 0.01 {
            let shadowShape = CIFilter.roundedRectangleGenerator()
            shadowShape.extent = rect.offsetBy(dx: 0, dy: -canvas.height * 0.012 * style.shadow)
            shadowShape.radius = radius
            shadowShape.color = CIColor(red: 0, green: 0, blue: 0, alpha: 0.65 * style.shadow)
            if let shadow = shadowShape.outputImage?.applyingGaussianBlur(sigma: canvas.width * 0.02 * style.shadow) {
                result = shadow.composited(over: result)
            }
        }

        // 5. Stack it all up and trim to the frame size.
        return rounded.composited(over: result).cropped(to: CGRect(origin: .zero, size: canvas))
    }

    // MARK: The recipe AVFoundation follows (used by both preview and export)

    /// Builds the per-frame recipe for a recording: zoom (if on) and frame style.
    static func videoComposition(for recording: Recording, autoZoom: Bool, style: FrameStyle) async throws -> AVVideoComposition {
        let asset = AVURLAsset(url: recording.videoURL)
        let segments = autoZoom ? ZoomEngine.segments(for: recording.clicks) : []

        // The background only depends on the video size, so make it once, up front.
        var canvas = CGSize(width: 1920, height: 1080)
        if let track = try await asset.loadTracks(withMediaType: .video).first {
            let size = try await track.load(.naturalSize)
            if size.width > 0, size.height > 0 { canvas = size }
        }
        let backdrop = style.isPlain ? nil : backdropImage(style.backdrop, canvas: canvas)

        return try await AVVideoComposition.videoComposition(with: asset) { request in
            let t = request.compositionTime.seconds
            let camera = ZoomEngine.camera(at: t.isFinite ? t : 0, segments: segments)
            if camera.scale <= 1.0001 && backdrop == nil {
                request.finish(with: request.sourceImage, context: nil) // nothing to do: pass it through
                return
            }
            let output = compose(frame: request.sourceImage, camera: camera, style: style, backdrop: backdrop)
            request.finish(with: output, context: nil)
        }
    }
}
