// ZoomEngine.swift
// ---------------------------------------------------------------------------
// The brain of auto zoom. Given the list of clicks from a recording, it answers
// one question for any moment in the video:
//
//     "How zoomed in should the camera be right now, and where should it point?"
//
// It is pure maths: no UI, no video. That makes it easy to test (see ZoomlyTests).
// Think of it like a C function `zoom_at(clicks, t)` that returns a struct.
//
// The rule Zoomly follows: the zoom STARTS ON THE CLICK. A tiny head start
// (leadIn, 0.06 s) means the camera is already moving on the frame you click.
// ---------------------------------------------------------------------------

import CoreGraphics
import Foundation

/// One mouse click, saved during recording.
/// `time` is seconds from the start of the video.
/// `x` and `y` are 0...1 across the screen, measured from the TOP-LEFT corner
/// (so 0.5, 0.5 is the middle of the screen).
struct Click: Codable, Equatable {
    var time: Double
    var x: Double
    var y: Double
}

/// The knobs for how auto zoom feels. All times are in seconds.
struct ZoomSettings: Equatable {
    var scale: Double = 1.8       // how far in: 1.8 = 180%
    var leadIn: Double = 0.06     // head start before the click (keeps it feeling instant)
    var zoomIn: Double = 0.6      // how long the zoom-in takes
    var hold: Double = 0.8        // stay zoomed in this long after the LAST click of a group
    var zoomOut: Double = 0.65    // how long the zoom-out takes
    var mergeGap: Double = 1.2    // clicks closer than this share one zoom (no in-out-in jitter)
    var panTime: Double = 0.45    // how long the camera takes to glide to a new click while zoomed
}

/// What the camera should do at one instant.
struct CameraState: Equatable {
    var scale: Double   // 1 = not zoomed
    var centerX: Double // 0...1, what point of the screen sits in the middle of the frame
    var centerY: Double

    static let identity = CameraState(scale: 1, centerX: 0.5, centerY: 0.5)
}

/// One continuous zoom: in → hold → out, covering a group of nearby clicks.
struct ZoomSegment: Equatable {
    var clicks: [Click]
    var start: Double     // camera starts moving in
    var inEnd: Double     // fully zoomed in
    var outStart: Double  // starts zooming out
    var end: Double       // back to normal
}

enum ZoomEngine {

    // MARK: Building the zoom plan (done once per recording)

    /// Groups clicks into zoom segments. Clicks are sorted first, so the order you
    /// pass them in does not matter.
    static func segments(for clicks: [Click], settings s: ZoomSettings = .init()) -> [ZoomSegment] {
        let sorted = clicks.sorted { $0.time < $1.time }
        var result: [ZoomSegment] = []

        for click in sorted {
            if var last = result.last,
               click.time - last.clicks.last!.time <= s.mergeGap || click.time - s.leadIn < last.end {
                // Close to the previous group (or its zoom-out hasn't finished yet):
                // join that group and push its ending later. Like realloc-ing a growing array in C.
                last.clicks.append(click)
                last.outStart = max(click.time + s.hold, last.inEnd)
                last.end = last.outStart + s.zoomOut
                result[result.count - 1] = last
            } else {
                // Far enough away: start a brand new zoom that begins right at this click.
                let start = max(0, click.time - s.leadIn)
                let inEnd = start + s.zoomIn
                let outStart = max(click.time + s.hold, inEnd)
                result.append(ZoomSegment(
                    clicks: [click],
                    start: start,
                    inEnd: inEnd,
                    outStart: outStart,
                    end: outStart + s.zoomOut
                ))
            }
        }
        return result
    }

    // MARK: Asking "what does the camera do at time t?" (done every frame)

    static func camera(at t: Double, segments: [ZoomSegment], settings s: ZoomSettings = .init()) -> CameraState {
        // Find the zoom segment that covers this moment, if any.
        guard let seg = segments.first(where: { t >= $0.start && t < $0.end }) else {
            return .identity
        }

        // 1. How far in are we? 0 = normal, 1 = fully zoomed.
        let amount: Double
        if t < seg.inEnd {
            amount = easeOutCubic((t - seg.start) / s.zoomIn)            // fast start, soft landing
        } else if t >= seg.outStart {
            amount = 1 - easeInOutCubic((t - seg.outStart) / s.zoomOut)  // gentle both ends
        } else {
            amount = 1
        }
        let scale = 1 + (s.scale - 1) * amount

        // 2. Where should it point? At the latest click so far, gliding from the previous one.
        let (cx, cy) = focus(at: t, clicks: seg.clicks, panTime: s.panTime)

        return CameraState(scale: scale, centerX: cx, centerY: cy)
    }

    /// The point the camera aims at: the most recent click, with a smooth glide
    /// (over `panTime`) from the click before it.
    static func focus(at t: Double, clicks: [Click], panTime: Double) -> (Double, Double) {
        // Index of the last click that has already happened (or the first one, during the lead-in).
        var i = 0
        while i + 1 < clicks.count && clicks[i + 1].time <= t { i += 1 }
        let current = clicks[i]
        guard i > 0 else { return (current.x, current.y) }

        let previous = clicks[i - 1]
        let k = easeInOutCubic((t - current.time) / panTime)
        return (lerp(previous.x, current.x, k), lerp(previous.y, current.y, k))
    }

    // MARK: Turning a camera state into a picture transform

    /// How far to move the zoomed picture (in points) so the focus point sits in the
    /// middle, without ever showing empty space past the edges of the screen.
    /// Returns (dx, dy) with +y meaning DOWN, like the screen's own coordinates.
    static func offset(for cam: CameraState, width w: Double, height h: Double) -> (Double, Double) {
        let s = cam.scale
        // After scaling around the centre, the focus point sits s × (distance from centre) away.
        // Move it back to the centre…
        var dx = -(cam.centerX - 0.5) * w * s
        var dy = -(cam.centerY - 0.5) * h * s
        // …but no further than the extra margin the zoom created on each side.
        let maxX = (s - 1) * w / 2
        let maxY = (s - 1) * h / 2
        dx = min(max(dx, -maxX), maxX)
        dy = min(max(dy, -maxY), maxY)
        return (dx, dy)
    }

    /// The same zoom as `offset`, as one transform for exporting video frames.
    /// Video frames use pixel coordinates with the origin at the BOTTOM-left (y points up),
    /// so the vertical slide is flipped. Steps: move the centre to (0,0) → scale → move back
    /// and slide. (`a.concatenating(b)` means "do a, then b".)
    static func frameTransform(for cam: CameraState, width w: Double, height h: Double) -> CGAffineTransform {
        let (dx, dy) = offset(for: cam, width: w, height: h)
        return CGAffineTransform(translationX: -w / 2, y: -h / 2)
            .concatenating(CGAffineTransform(scaleX: cam.scale, y: cam.scale))
            .concatenating(CGAffineTransform(translationX: w / 2 + dx, y: h / 2 - dy))
    }

    // MARK: Easing helpers (shapes of motion)

    static func clamp01(_ x: Double) -> Double { min(max(x, 0), 1) }
    static func lerp(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }
    static func easeOutCubic(_ x: Double) -> Double { let p = clamp01(x); return 1 - pow(1 - p, 3) }
    static func easeInOutCubic(_ x: Double) -> Double {
        let p = clamp01(x)
        return p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2
    }
}
