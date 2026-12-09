// ZoomEngineTests.swift
// Run in Xcode with Cmd+U. These check the promises auto zoom makes.

import XCTest
@testable import Zoomly

final class ZoomEngineTests: XCTestCase {
    let s = ZoomSettings()

    func testNoClicksMeansNoZoom() {
        let segs = ZoomEngine.segments(for: [])
        XCTAssertTrue(segs.isEmpty)
        XCTAssertEqual(ZoomEngine.camera(at: 3, segments: segs), .identity)
    }

    func testZoomStartsOnTheClickNotBefore() {
        let click = Click(time: 5, x: 0.2, y: 0.3)
        let segs = ZoomEngine.segments(for: [click])
        XCTAssertEqual(segs.count, 1)
        // Not zoomed a moment before the head start…
        XCTAssertEqual(ZoomEngine.camera(at: 5 - s.leadIn - 0.01, segments: segs).scale, 1)
        // …already moving on the click itself…
        let onClick = ZoomEngine.camera(at: 5, segments: segs).scale
        XCTAssertGreaterThan(onClick, 1)
        XCTAssertLessThan(onClick, s.scale)
        // …and fully in once the zoom-in time has passed.
        XCTAssertEqual(ZoomEngine.camera(at: 5 - s.leadIn + s.zoomIn, segments: segs).scale, s.scale, accuracy: 1e-9)
    }

    func testAimsAtTheClick() {
        let segs = ZoomEngine.segments(for: [Click(time: 2, x: 0.8, y: 0.25)])
        let cam = ZoomEngine.camera(at: 2.5, segments: segs)
        XCTAssertEqual(cam.centerX, 0.8, accuracy: 1e-9)
        XCTAssertEqual(cam.centerY, 0.25, accuracy: 1e-9)
    }

    func testHoldsThenZoomsOut() {
        let segs = ZoomEngine.segments(for: [Click(time: 1, x: 0.5, y: 0.5)])
        XCTAssertEqual(ZoomEngine.camera(at: 1 + s.hold - 0.01, segments: segs).scale, s.scale, accuracy: 1e-9)
        XCTAssertLessThan(ZoomEngine.camera(at: 1 + s.hold + s.zoomOut / 2, segments: segs).scale, s.scale)
        XCTAssertEqual(ZoomEngine.camera(at: 1 + s.hold + s.zoomOut + 0.01, segments: segs), .identity)
    }

    func testNearbyClicksShareOneZoomAndThePanGlides() {
        let a = Click(time: 1, x: 0.2, y: 0.2)
        let b = Click(time: 1.5, x: 0.7, y: 0.6)
        let segs = ZoomEngine.segments(for: [b, a]) // order shouldn't matter
        XCTAssertEqual(segs.count, 1)
        XCTAssertEqual(segs[0].clicks, [a, b])
        // Halfway through the glide, the camera is between the two clicks and still fully in.
        let mid = ZoomEngine.camera(at: 1.5 + s.panTime / 2, segments: segs)
        XCTAssertEqual(mid.scale, s.scale, accuracy: 1e-9)
        XCTAssertGreaterThan(mid.centerX, 0.2)
        XCTAssertLessThan(mid.centerX, 0.7)
        // After the glide it's on the new click.
        let after = ZoomEngine.camera(at: 1.5 + s.panTime + 0.01, segments: segs)
        XCTAssertEqual(after.centerX, 0.7, accuracy: 1e-9)
    }

    func testFarApartClicksGetTheirOwnZooms() {
        let segs = ZoomEngine.segments(for: [Click(time: 1, x: 0.5, y: 0.5), Click(time: 10, x: 0.5, y: 0.5)])
        XCTAssertEqual(segs.count, 2)
        XCTAssertLessThanOrEqual(segs[0].end, segs[1].start)
        XCTAssertEqual(segs[1].start, 10 - s.leadIn, accuracy: 1e-9)
    }

    func testClickAtTheVeryStartDoesNotGoNegative() {
        let segs = ZoomEngine.segments(for: [Click(time: 0.01, x: 0.5, y: 0.5)])
        XCTAssertEqual(segs[0].start, 0)
    }

    func testOffsetNeverShowsPastTheEdges() {
        // Click in the far top-left corner: the picture may only slide as far as the zoom allows.
        let cam = CameraState(scale: 2, centerX: 0, centerY: 0)
        let (dx, dy) = ZoomEngine.offset(for: cam, width: 1000, height: 600)
        XCTAssertEqual(dx, 500, accuracy: 1e-9)  // (2 - 1) × 1000 / 2
        XCTAssertEqual(dy, 300, accuracy: 1e-9)  // (2 - 1) × 600 / 2
        // A click in the middle needs no sliding.
        let centre = ZoomEngine.offset(for: CameraState(scale: 2, centerX: 0.5, centerY: 0.5), width: 1000, height: 600)
        XCTAssertEqual(centre.0, 0, accuracy: 1e-9)
        XCTAssertEqual(centre.1, 0, accuracy: 1e-9)
    }
}
